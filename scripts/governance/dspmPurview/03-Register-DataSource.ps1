# Filename: 03-Register-DataSource.ps1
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
function PvInvoke([string]$m,[string]$p,[object]$b) {
  $u = "https://$($spec.purviewAccount).purview.azure.com$p"
  $h = @{ Authorization="Bearer $(Get-PvToken)"; "Content-Type"="application/json" }
  $j = if($b){$b|ConvertTo-Json -Depth 20}else{$null}
  Invoke-RestMethod -Method $m -Uri $u -Headers $h -Body $j
}
foreach($ds in $spec.dataSources){
  $path = "/scan/datasources/$($ds.name)?api-version=2022-07-01-preview"
  
  # Extract resource group name from resourceId
  $rgName = if ($ds.resourceId -match '/resourceGroups/([^/]+)') { $matches[1] } else { $spec.resourceGroup }
  $subId = if ($ds.resourceId -match '/subscriptions/([^/]+)') { $matches[1] } else { $spec.subscriptionId }
  
  # Build properties based on data source type
  $properties = @{ 
    subscriptionId=$subId
    resourceGroup=$rgName
    resourceId=$ds.resourceId
    collection=@{ type='CollectionReference'; referenceName=$spec.purviewAccount } 
  }
  
  # Add endpoint for Azure Storage
  if ($ds.type -eq 'AzureStorage') {
    $storageAccountName = if ($ds.resourceId -match '/storageAccounts/([^/]+)') { $matches[1] } else { $null }
    if ($storageAccountName) {
      $properties.endpoint = "https://$storageAccountName.blob.core.windows.net/"
    }
  }
  
  $body = @{ 
    kind=$ds.type
    properties=$properties
  }
  PvInvoke 'PUT' $path $body | Out-Null
  Write-Host "Registered data source $($ds.name) [$($ds.type)]" -ForegroundColor Green
}
