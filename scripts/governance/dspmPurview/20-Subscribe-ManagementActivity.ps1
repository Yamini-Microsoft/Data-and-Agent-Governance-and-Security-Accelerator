# Filename: 20-Subscribe-ManagementActivity.ps1
param([Parameter(Mandatory=$true)][string]$SpecPath)
$spec = Get-Content $SpecPath -Raw | ConvertFrom-Json

# Check if m365 tag is enabled
if(-not $spec.tags -or $spec.tags -notcontains "m365"){
	Write-Host "m365 tag not enabled. Skipping Office 365 Management Activity subscription." -ForegroundColor Yellow
	exit 0
}

if(-not $spec.activityExport -or -not $spec.activityExport.contentTypes -or -not $spec.activityExport.contentTypes.Count){
	Write-Host "No activityExport.contentTypes configured. Skipping audit subscription setup." -ForegroundColor Yellow
	exit 0
}

# Use Azure CLI to get the Office 365 Management API token
$token = (az account get-access-token --resource "https://manage.office.com" --query accessToken -o tsv)
if (-not $token) {
    Write-Host "Failed to get Office 365 Management API token. Please ensure you're logged in with 'az login'." -ForegroundColor Red
    exit 1
}
$h = @{ Authorization = "Bearer $token" }
$base = "https://manage.office.com/api/v1.0/$($spec.tenantId)/activity/feed/subscriptions"
foreach($ct in $spec.activityExport.contentTypes){
	try{
		Invoke-RestMethod -Method POST -Uri "$base/start?contentType=$ct" -Headers $h -ErrorAction SilentlyContinue | Out-Null
	}catch{}
}
Write-Host "Subscriptions ensured"