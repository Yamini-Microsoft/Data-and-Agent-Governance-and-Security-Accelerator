# Filename: 21-Export-Audit.ps1
param([Parameter(Mandatory=$true)][string]$SpecPath)
$spec = Get-Content $SpecPath -Raw | ConvertFrom-Json
# Check if m365 tag is enabled
if(-not $spec.tags -or $spec.tags -notcontains "m365"){
	Write-Host "m365 tag not enabled. Skipping Office 365 audit export." -ForegroundColor Yellow
	exit 0
}
if(-not $spec.activityExport){ Write-Host "No activityExport block in spec. Skipping audit export." -ForegroundColor Yellow; exit 0 }
Import-Module Az.Accounts -ErrorAction Stop
$outputPath = $spec.activityExport.outputPath
if([string]::IsNullOrWhiteSpace($outputPath)){ Write-Host "activityExport.outputPath missing. Skipping audit export." -ForegroundColor Yellow; exit 0 }
$null = New-Item -ItemType Directory -Path $outputPath -Force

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
$content = Invoke-RestMethod -Method GET -Uri "$base/content?contentType=Audit.General" -Headers $h
$ts = (Get-Date).ToString('yyyyMMdd-HHmmss')
$jsonPath = Join-Path $outputPath "audit-$ts.json"
$csvPath  = Join-Path $outputPath "audit-$ts.csv"
$recs=@(); foreach($c in $content){ $page = Invoke-RestMethod -Method GET -Uri $c.contentUri -Headers $h -ErrorAction SilentlyContinue; if($page){ $recs += $page } }
$recs | ConvertTo-Json -Depth 8 | Out-File $jsonPath -Encoding UTF8
$recs | Select-Object CreationTime,RecordType,UserId,Operation,Workload,ResultStatus,ObjectId,ClientIP | Export-Csv -NoTypeInformation -Path $csvPath
Write-Host "Exported: $jsonPath; $csvPath" -ForegroundColor Green