# Filename: 05-Assign-AzurePolicies.ps1
param([Parameter(Mandatory=$true)][string]$SpecPath)
$ErrorActionPreference='Stop'
$spec = Get-Content $SpecPath -Raw | ConvertFrom-Json
$ensureContextPath = Join-Path $PSScriptRoot "..\..\common\Ensure-AzContext.ps1"
. $ensureContextPath
Import-Module Az.Accounts, Az.Resources -ErrorAction Stop
Ensure-AzContext -TenantId $spec.tenantId -SubscriptionId $spec.subscriptionId
$hasAzurePolicies = $spec.PSObject.Properties.Name -contains 'azurePolicies'
if(-not $hasAzurePolicies){ Write-Host "No azurePolicies in spec. Skipping policy assignments." -ForegroundColor Yellow; exit 0 }
$policies = $spec.azurePolicies
if(-not $policies -or -not $policies.Count){ Write-Host "azurePolicies array empty. Nothing to assign." -ForegroundColor Yellow; exit 0 }
# Function to resolve policy definition object by displayName or definition ID/name
function Resolve-PolicyDef([string]$display,[string]$idOrName){ 
  if($idOrName){
    # Try to get by ID or name directly
    $def = Get-AzPolicyDefinition -Name $idOrName -ErrorAction SilentlyContinue
    if(-not $def) { $def = Get-AzPolicyDefinition -Id $idOrName -ErrorAction SilentlyContinue }
    if($def) { return $def }
  }
  # Fall back to searching by display name
  Get-AzPolicyDefinition -Builtin | Where-Object {$_.DisplayName -eq $display} | Select-Object -First 1
}
# Check if policy requires managed identity (Modify or DeployIfNotExists effects)
function Test-RequiresManagedIdentity([object]$policyDef){
  $effect = $policyDef.PolicyRule.then.effect
  # Handle parameterized effects like "[parameters('effect')]"
  if($effect -like "*parameters*") {
    # Check if any allowed value or default is Modify or DeployIfNotExists
    $params = $policyDef.Parameter
    if($params -and $params.effect) {
      $defaultVal = $params.effect.defaultValue
      $allowed = $params.effect.allowedValues
      if($defaultVal -in @('Modify','DeployIfNotExists','modify','deployIfNotExists')) { return $true }
      if($allowed -and ($allowed -contains 'Modify' -or $allowed -contains 'DeployIfNotExists')) { return $true }
    }
    return $false
  }
  return $effect -in @('Modify','DeployIfNotExists','modify','deployIfNotExists')
}
foreach($p in $policies){
  if($p.enabled -eq $false){ Write-Host "Policy $($p.name) disabled in spec, skipping" -ForegroundColor DarkGray; continue }
  $scope = if($p.scope -eq 'subscription') { "/subscriptions/$($spec.subscriptionId)" } else { "/subscriptions/$($spec.subscriptionId)/resourceGroups/$($spec.resourceGroup)" }
  # Safely check for definitionId or definitionName properties
  $hasDefId = $p.PSObject.Properties.Name -contains 'definitionId'
  $hasDefName = $p.PSObject.Properties.Name -contains 'definitionName'
  $defIdInput = if($hasDefId -and $p.definitionId) { $p.definitionId } elseif($hasDefName) { $p.definitionName } else { $null }
  $policyDef = Resolve-PolicyDef $p.displayName $defIdInput
  if(-not $policyDef) { Write-Host "Policy definition not found for '$($p.displayName)', skipping" -ForegroundColor Yellow; continue }
  if(Get-AzPolicyAssignment -Scope $scope -ErrorAction SilentlyContinue | Where-Object Name -eq $p.name){ Write-Host "Policy $($p.name) exists" -ForegroundColor DarkGray; continue }
  # Only pass parameters if they exist and are not empty
  $hasParams = $p.PSObject.Properties.Name -contains 'parameters' -and $p.parameters -and ($p.parameters.PSObject.Properties.Count -gt 0)
  $location = if($spec.location) { $spec.location } else { 'eastus2' }
  # Check if policy needs managed identity
  $needsIdentity = Test-RequiresManagedIdentity $policyDef
  if($hasParams -and $needsIdentity) {
    New-AzPolicyAssignment -Name $p.name -DisplayName $p.displayName -PolicyDefinition $policyDef -Scope $scope -PolicyParameterObject $p.parameters -IdentityType 'SystemAssigned' -Location $location | Out-Null
  } elseif($hasParams) {
    New-AzPolicyAssignment -Name $p.name -DisplayName $p.displayName -PolicyDefinition $policyDef -Scope $scope -PolicyParameterObject $p.parameters | Out-Null
  } elseif($needsIdentity) {
    New-AzPolicyAssignment -Name $p.name -DisplayName $p.displayName -PolicyDefinition $policyDef -Scope $scope -IdentityType 'SystemAssigned' -Location $location | Out-Null
  } else {
    New-AzPolicyAssignment -Name $p.name -DisplayName $p.displayName -PolicyDefinition $policyDef -Scope $scope | Out-Null
  }
  Write-Host "Assigned policy $($p.displayName) at $scope" -ForegroundColor Green
}
