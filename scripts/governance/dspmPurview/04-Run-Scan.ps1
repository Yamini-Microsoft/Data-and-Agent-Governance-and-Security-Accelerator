# Filename: 04-Run-Scan.ps1
param([Parameter(Mandatory=$true)][string]$SpecPath)
$spec = Get-Content $SpecPath -Raw | ConvertFrom-Json
$ensureContextPath = Join-Path $PSScriptRoot "..\..\common\Ensure-AzContext.ps1"
. $ensureContextPath
Import-Module Az.Accounts -ErrorAction Stop
$purviewSubId = if ($spec.purviewSubscriptionId) { $spec.purviewSubscriptionId } else { $spec.subscriptionId }
Ensure-AzContext -TenantId $spec.tenantId -SubscriptionId $purviewSubId
function Get-PvToken { 
  $tokenJson = az account get-access-token --resource "https://purview.azure.net" --subscription $purviewSubId --output json 2>$null
  if ($tokenJson) {
    $token = $tokenJson | ConvertFrom-Json
    return $token.accessToken
  } else {
    throw "Failed to get Purview token. Ensure you have proper permissions and are authenticated."
  }
}
function PvInvoke([string]$m,[string]$p,[object]$b,[switch]$EmptyBody) {
  $u = "https://$($spec.purviewAccount).purview.azure.com$p"
  $h = @{ Authorization="Bearer $(Get-PvToken)"; "Content-Type"="application/json" }
  if ($EmptyBody) {
    $j = "{}"
  } else {
    $j = if($b){$b|ConvertTo-Json -Depth 20}else{$null}
  }
  Invoke-RestMethod -Method $m -Uri $u -Headers $h -Body $j
}
foreach($s in $spec.scans){
  $p = "/scan/datasources/$($s.dataSource)/scans/$($s.name)?api-version=2022-07-01-preview"
  
  # Build scan properties based on kind
  $properties = @{ 
    scanRulesetType=$s.rulesetType
    scanRulesetName=$s.rulesetName
    collection=@{ type='CollectionReference'; referenceName=$spec.purviewAccount }
  }
  
  # Add credential for credential-based scans
  if ($s.kind -like '*Credential*') {
    # For credential scans, need to reference a credential
    # For now, skip credential configuration as it requires pre-created credentials
    Write-Host "Warning: Credential-based scan requires pre-configured credential in Purview" -ForegroundColor Yellow
    continue
  }
  
  $b = @{ 
    kind=$s.kind
    properties=$properties
  }
  
  PvInvoke 'PUT' $p $b | Out-Null
  try {
    PvInvoke 'POST' "/scan/datasources/$($s.dataSource)/scans/$($s.name)/run?api-version=2022-07-01-preview" $null -EmptyBody | Out-Null
    Write-Host "Triggered scan $($s.name) on $($s.dataSource)" -ForegroundColor Green
  } catch {
    if ($_.Exception.Message -like "*ActiveRunExist*" -or $_.Exception.Message -like "*409*") {
      Write-Host "Scan $($s.name) already running on $($s.dataSource)" -ForegroundColor Yellow
    } else {
      throw
    }
  }
}