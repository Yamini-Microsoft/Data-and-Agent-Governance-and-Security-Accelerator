# Filename: 25-Tag-ResourcesFromSpec.ps1
param([Parameter(Mandatory=$true)][string]$SpecPath)
$spec = Get-Content $SpecPath -Raw | ConvertFrom-Json
$ensureContextPath = Join-Path $PSScriptRoot "..\..\common\Ensure-AzContext.ps1"
. $ensureContextPath
Import-Module Az.Accounts, Az.Resources -ErrorAction Stop
Ensure-AzContext -TenantId $spec.tenantId -SubscriptionId $spec.subscriptionId

# Check if foundry.resources exists
$hasFoundry = $spec.PSObject.Properties.Name -contains 'foundry'
if ($hasFoundry -and $spec.foundry -and $spec.foundry.resources) {
  foreach($r in $spec.foundry.resources){
    if(-not $r.resourceId){ Write-Host "Skipping entry with no resourceId" -ForegroundColor Yellow; continue }

    # Skip nested/project resources - Azure tags don't work well on these
    if($r.resourceId -match '/projects/'){ 
      Write-Host "Skipping tag update for project-level resource: $($r.name)" -ForegroundColor Yellow
      continue 
    }

    $desiredTags = @{}
    if($r.tags){
      if($r.tags -is [Collections.IDictionary]){ $desiredTags += $r.tags }
      else{ foreach($prop in $r.tags.PSObject.Properties){ $desiredTags[$prop.Name] = $prop.Value } }
    }
    if($desiredTags.Count -eq 0){ Write-Host "No spec tags defined for $($r.name); skipping" -ForegroundColor DarkGray; continue }
    $res = Get-AzResource -ResourceId $r.resourceId -ErrorAction SilentlyContinue
    if(-not $res){ Write-Warning "Resource not found, skipping tag update: $($r.resourceId)"; continue }
    
    $merged = @{}
    if($res.Tags -is [Collections.IDictionary]){ 
      foreach($key in $res.Tags.Keys){ $merged[$key] = $res.Tags[$key] }
    }
    # Overwrite with desired tags (spec tags take precedence)
    foreach($key in $desiredTags.Keys){ $merged[$key] = $desiredTags[$key] }
    
    try {
      Set-AzResource -ResourceId $res.ResourceId -Tag $merged -Force | Out-Null
      Write-Host "Tagged $($res.Name)" -ForegroundColor Green
    } catch {
      Write-Warning "Failed to tag $($res.Name): $($_.Exception.Message)"
    }
  }
} else {
  Write-Warning "Spec does not contain 'foundry.resources'. No resources tagged."
}
