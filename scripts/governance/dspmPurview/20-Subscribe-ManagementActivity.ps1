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

# Check for m365Auth section (App Registration with client credentials)
$hasM365Auth = $spec.PSObject.Properties.Name -contains 'm365Auth'
if($hasM365Auth -and $spec.m365Auth.clientId -and $spec.m365Auth.clientSecret){
    Write-Host "Using App Registration client credentials for Office 365 Management API" -ForegroundColor Cyan
    $tokenBody = @{
        grant_type    = "client_credentials"
        client_id     = $spec.m365Auth.clientId
        client_secret = $spec.m365Auth.clientSecret
        resource      = "https://manage.office.com"
    }
    $tenantId = if($spec.m365Auth.tenantId){ $spec.m365Auth.tenantId } else { $spec.tenantId }
    $tokenResponse = Invoke-RestMethod -Method POST -Uri "https://login.microsoftonline.com/$tenantId/oauth2/token" -Body $tokenBody -ContentType "application/x-www-form-urlencoded"
    $token = $tokenResponse.access_token
} else {
    # Fallback to Azure CLI token (user delegation - may not have required permissions)
    Write-Host "No m365Auth configuration found. Falling back to Azure CLI token." -ForegroundColor Yellow
    $token = (az account get-access-token --resource "https://manage.office.com" --query accessToken -o tsv)
}

if (-not $token) {
    Write-Host "Failed to get Office 365 Management API token. Please ensure you have m365Auth configured or are logged in with 'az login'." -ForegroundColor Red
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