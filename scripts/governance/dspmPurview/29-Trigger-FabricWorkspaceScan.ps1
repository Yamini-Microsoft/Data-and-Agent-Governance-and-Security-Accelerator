# Filename: 29-Trigger-FabricWorkspaceScan.ps1
param([Parameter(Mandatory=$true)][string]$SpecPath,[Parameter(Mandatory=$true)][string]$WorkspaceName,[Parameter(Mandatory=$true)][string]$ScanName)
$spec = Get-Content $SpecPath -Raw | ConvertFrom-Json
$ensureContextPath = Join-Path $PSScriptRoot "..\..\common\Ensure-AzContext.ps1"
. $ensureContextPath
Import-Module Az.Accounts -ErrorAction Stop
$purviewSubId = if ($spec.purviewSubscriptionId) { $spec.purviewSubscriptionId } else { $spec.subscriptionId }
Ensure-AzContext -TenantId $spec.tenantId -SubscriptionId $purviewSubId
function Get-PvToken { $tokenJson = az account get-access-token --resource "https://purview.azure.net" --subscription $purviewSubId --output json 2>$null; if ($tokenJson) { $token = $tokenJson | ConvertFrom-Json; return $token.accessToken } else { throw "Failed to get Purview token" } }
function PvInvoke([string]$m,[string]$p,[object]$b){ $u="https://$($spec.purviewAccount).purview.azure.com$p"; $h=@{Authorization="Bearer $(Get-PvToken)";"Content-Type"="application/json"}; $j=if($b){$b|ConvertTo-Json -Depth 20}else{$null}; Invoke-RestMethod -Method $m -Uri $u -Headers $h -Body $j }
$p="/scan/datasources/$WorkspaceName/scans/$ScanName?api-version=2022-07-01-preview"
$b=@{ properties=@{ scanRulesetType="System"; scanRulesetName="FabricWorkspace"; incrementalScanStartTime=(Get-Date).ToUniversalTime().ToString('o'); collection=@{ type='CollectionReference'; referenceName=$spec.purviewAccount } } }
PvInvoke 'PUT' $p $b | Out-Null
PvInvoke 'POST' "/scan/datasources/$WorkspaceName/scans/$ScanName/run?api-version=2022-07-01-preview" $null | Out-Null
Write-Host "Triggered workspace scan $ScanName" -ForegroundColor Green