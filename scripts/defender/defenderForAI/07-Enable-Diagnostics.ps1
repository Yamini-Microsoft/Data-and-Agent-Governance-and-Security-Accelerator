# Filename: 07-Enable-Diagnostics.ps1
param([Parameter(Mandatory=$true)][string]$SpecPath)
$ErrorActionPreference='Stop'
$spec = Get-Content $SpecPath -Raw | ConvertFrom-Json
$ensureContextPath = Join-Path $PSScriptRoot "..\..\common\Ensure-AzContext.ps1"
. $ensureContextPath
Import-Module Az.Accounts, Az.Monitor, Az.Resources, Az.OperationalInsights -ErrorAction Stop
Ensure-AzContext -TenantId $spec.tenantId -SubscriptionId $spec.subscriptionId
$law = $spec.defenderForAI.logAnalyticsWorkspaceId
if(!$law){ Write-Host "No Log Analytics workspace configured" -ForegroundColor DarkGray; exit 0 }
$cats = if($spec.defenderForAI.diagnosticCategories){$spec.defenderForAI.diagnosticCategories}else{@("AllLogs","AllMetrics")}
$logCategories = @()
$metricCategories = @()
foreach($cat in $cats){
  if($cat -match "Metric") { $metricCategories += $cat }
  else { $logCategories += $cat }
}
if(-not $logCategories){ $logCategories = @("AllLogs") }
if(-not $metricCategories){ $metricCategories = @("AllMetrics") }

function Resolve-WorkspaceResourceId([string]$workspaceId, $specObj){
  if(-not $workspaceId){ throw "Log Analytics workspace identifier is empty." }
  if($workspaceId -match '^/'){ return $workspaceId }
  $subscriptions = @()
  if($specObj.subscriptionId){ $subscriptions += $specObj.subscriptionId }
  if($specObj.aiSubscriptionId -and ($subscriptions -notcontains $specObj.aiSubscriptionId)){
    $subscriptions += $specObj.aiSubscriptionId
  }
  if(-not $subscriptions){
    $subscriptions = @((Get-AzContext).Subscription.Id)
  }
  $originalContext = Get-AzContext
  foreach($sub in $subscriptions){
    try{
      Select-AzSubscription -SubscriptionId $sub | Out-Null
    } catch {
      continue
    }
    $workspace = Get-AzOperationalInsightsWorkspace -ErrorAction SilentlyContinue | Where-Object {
      $_.CustomerId -eq $workspaceId -or $_.Name -eq $workspaceId -or $_.ResourceId -eq $workspaceId
    }
    if($workspace){
      if($originalContext -and $originalContext.Subscription.Id -ne $sub){
        Select-AzSubscription -SubscriptionId $originalContext.Subscription.Id | Out-Null
      }
      return $workspace.ResourceId
    }
  }
  if($originalContext){ Select-AzSubscription -SubscriptionId $originalContext.Subscription.Id | Out-Null }
  throw "Workspace '$workspaceId' not found. Provide the full resource ID (/subscriptions/.../workspaces/<name>)."
}

function Get-DiagnosticScopeId([string]$resourceId){
  if($resourceId -match "/providers/Microsoft\.CognitiveServices/accounts/[^/]+/projects/[^/]+$"){
    return ($resourceId -replace "/projects/[^/]+$", "")
  }
  return $resourceId
}

$workspaceResourceId = Resolve-WorkspaceResourceId -workspaceId $law -specObj $spec

# Check if foundry.resources exists, otherwise skip
$hasFoundry = $spec.PSObject.Properties.Name -contains 'foundry'
if(-not $hasFoundry -or -not $spec.foundry -or -not $spec.foundry.resources){
  Write-Host "No foundry.resources configured. Skipping diagnostic settings." -ForegroundColor Yellow
  exit 0
}

foreach($r in $spec.foundry.resources){
  # Safely check if diagnostics property exists (StrictMode compatible)
  $hasDiagnostics = $r.PSObject.Properties.Name -contains 'diagnostics'
  if(-not $hasDiagnostics -or -not $r.diagnostics){ continue }
  $res = Get-AzResource -ResourceId $r.resourceId -ErrorAction SilentlyContinue
  if(-not $res){
    Write-Warning "Resource not found, skipping: $($r.resourceId)"
    continue
  }
  $diagResourceId = Get-DiagnosticScopeId -resourceId $r.resourceId
  $scopeName = if($diagResourceId -eq $r.resourceId){ $res.Name } else { (Split-Path -Path $diagResourceId -Leaf) }
  $name = "$scopeName-diag"
  if(Get-AzDiagnosticSetting -ResourceId $diagResourceId -ErrorAction SilentlyContinue | Where-Object Name -eq $name){ Write-Host "Diagnostics exists on $scopeName" -ForegroundColor DarkGray; continue }
  if($diagResourceId -ne $r.resourceId){
    Write-Host "Diagnostics not supported at project scope; using parent $diagResourceId" -ForegroundColor Yellow
  }
  # Get supported diagnostic categories for this resource type
  $supportedCategories = Get-AzDiagnosticSettingCategory -ResourceId $diagResourceId -ErrorAction SilentlyContinue
  $supportedLogCategories = ($supportedCategories | Where-Object CategoryType -eq 'Logs').Name
  $supportedMetricCategories = ($supportedCategories | Where-Object CategoryType -eq 'Metrics').Name

  # Build log settings using only supported categories
  $logSettings = @()
  foreach($log in $logCategories){
    if($log -eq "AllLogs"){
      # Enable all supported log categories
      foreach($supported in $supportedLogCategories){
        $logSettings += New-AzDiagnosticSettingLogSettingsObject -Enabled $true -Category $supported
      }
    } elseif($supportedLogCategories -contains $log){
      $logSettings += New-AzDiagnosticSettingLogSettingsObject -Enabled $true -Category $log
    } else {
      Write-Host "Log category '$log' not supported for $scopeName, skipping" -ForegroundColor Yellow
    }
  }

  # Build metric settings using only supported categories
  $metricSettings = @()
  foreach($metric in $metricCategories){
    if($metric -eq "AllMetrics" -and $supportedMetricCategories -contains "AllMetrics"){
      $metricSettings += New-AzDiagnosticSettingMetricSettingsObject -Enabled $true -Category "AllMetrics"
    } elseif($supportedMetricCategories -contains $metric){
      $metricSettings += New-AzDiagnosticSettingMetricSettingsObject -Enabled $true -Category $metric
    } else {
      Write-Host "Metric category '$metric' not supported for $scopeName, skipping" -ForegroundColor Yellow
    }
  }

  if(-not $logSettings -and -not $metricSettings){
    Write-Warning "No supported diagnostic categories found for $scopeName"
    continue
  }

  try {
    New-AzDiagnosticSetting -Name $name -ResourceId $diagResourceId -WorkspaceId $workspaceResourceId -Log $logSettings -Metric $metricSettings | Out-Null
    Write-Host "Enabled diagnostics for $scopeName" -ForegroundColor Green
  } catch {
    Write-Host "ERROR in $($MyInvocation.MyCommand.Name): $_" -ForegroundColor Red
    throw
  }
}
