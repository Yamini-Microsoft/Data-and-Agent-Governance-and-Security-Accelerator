# Filename: 31-Foundry-ConfigureContentSafety.ps1
param([Parameter(Mandatory=$true)][string]$SpecPath)
$ErrorActionPreference='Stop'
$spec = Get-Content $SpecPath -Raw | ConvertFrom-Json

# Check if foundry.contentSafety exists
$hasFoundry = $spec.PSObject.Properties.Name -contains 'foundry'
if(!$hasFoundry -or !$spec.foundry -or !$spec.foundry.contentSafety){ Write-Host "No foundry.contentSafety configured. Skipping Content Safety configuration." -ForegroundColor Yellow; exit 0 }

$ensureContextPath = Join-Path $PSScriptRoot "..\..\common\Ensure-AzContext.ps1"
. $ensureContextPath
Import-Module Az.Accounts, Az.KeyVault, Az.Resources -ErrorAction Stop
Ensure-AzContext -TenantId $spec.tenantId -SubscriptionId $spec.subscriptionId
$cs = $spec.foundry.contentSafety

# Safely check for endpoint property (StrictMode compatible)
$hasEndpoint = $cs.PSObject.Properties.Name -contains 'endpoint'
if(-not $hasEndpoint -or [string]::IsNullOrWhiteSpace($cs.endpoint)){ Write-Host "foundry.contentSafety.endpoint not provided" -ForegroundColor Yellow; exit 0 }

$base = $cs.endpoint.TrimEnd('/')
$headers = @{}
# Safely check if apiKeySecretRef property exists (StrictMode compatible)
$hasApiKeySecretRef = $cs.PSObject.Properties.Name -contains 'apiKeySecretRef'
$hasKey = $hasApiKeySecretRef -and $cs.apiKeySecretRef -and $cs.apiKeySecretRef.keyVaultResourceId -and $cs.apiKeySecretRef.secretName
if($hasKey){
  $kvRes = Get-AzResource -ResourceId $cs.apiKeySecretRef.keyVaultResourceId -ErrorAction SilentlyContinue
  if(-not $kvRes){ Write-Warning "Key Vault not found, skipping Content Safety key fetch: $($cs.apiKeySecretRef.keyVaultResourceId)"; exit 0 }
  $kvName = ($kvRes.ResourceId -split "/")[-1]
  $apiKey = (Get-AzKeyVaultSecret -VaultName $kvName -Name $cs.apiKeySecretRef.secretName -ErrorAction Stop).SecretValueText
  $headers["Ocp-Apim-Subscription-Key"] = $apiKey
  Write-Host "Using Content Safety API key from Key Vault '$kvName'" -ForegroundColor Cyan
}
else{
  try{
    $token = (Get-AzAccessToken -ResourceUrl "https://cognitiveservices.azure.com" -TenantId $spec.tenantId).Token
    $headers["Authorization"] = "Bearer $token"
    Write-Host "Using Entra ID access token for Content Safety (disableLocalAuth=true scenario)" -ForegroundColor Cyan
  }catch{
    throw "Unable to obtain Content Safety access token. Provide Key Vault secret or ensure identity has permissions. $_"
  }
}
# Safely check if textBlocklists property exists (StrictMode compatible)
$hasTextBlocklists = $cs.PSObject.Properties.Name -contains 'textBlocklists'
if($hasTextBlocklists -and $cs.textBlocklists){
  foreach($bl in $cs.textBlocklists){
    $uri = "$base/contentsafety/text/blocklists/$($bl.name)?api-version=2024-02-15-preview"
    try{ Invoke-RestMethod -Method PUT -Uri $uri -Headers $headers -ContentType "application/json" -Body (@{}|ConvertTo-Json) | Out-Null; Write-Host "Ensured blocklist: $($bl.name)" -ForegroundColor Green }catch{ Write-Host "Blocklist ensure may exist: $($_.Exception.Message)" -ForegroundColor DarkGray }
    $hasItems = $bl.PSObject.Properties.Name -contains 'items'
    if($hasItems -and $bl.items -and $bl.items.Count -gt 0){
      $itemsUri = "$base/contentsafety/text/blocklists/$($bl.name)/:blockItems?api-version=2024-02-15-preview"
      $body = @{ blockItems=@() }; foreach($itm in $bl.items){ $body.blockItems += @{ description=$itm; text=$itm } }
      Invoke-RestMethod -Method POST -Uri $itemsUri -Headers $headers -ContentType "application/json" -Body ($body|ConvertTo-Json -Depth 10) | Out-Null
      Write-Host "Added $($bl.items.Count) items to '$($bl.name)'" -ForegroundColor Green
    }
  }
}
# Safely check if harmSeverityThreshold property exists
$hasHarmThreshold = $cs.PSObject.Properties.Name -contains 'harmSeverityThreshold'
if($hasHarmThreshold -and $cs.harmSeverityThreshold){ Write-Host "harmSeverityThreshold=$($cs.harmSeverityThreshold). Enforce in request filter." }
Write-Host "Content Safety configuration complete" -ForegroundColor Green