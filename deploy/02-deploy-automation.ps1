<#
.SYNOPSIS
    Deploys the Automation Account, publishes the Runbook, creates the Schedule, and links them.

.DESCRIPTION
    Reads parameters from deploy/parameters.json and the Storage Account name
    from the previous step (deploy/.state.json or manual parameter).
    Run from the repository root.

.PARAMETER StorageAccountName
    Storage Account name. If not specified, reads from deploy/.state.json.
#>
param(
    [string]$StorageAccountName
)

$ErrorActionPreference = 'Stop'

# ---------- Read parameters ----------
$params = Get-Content -Path "$PSScriptRoot\parameters.json" | ConvertFrom-Json

$rg       = $params.resourceGroupName
$location = $params.location
$aaName   = $params.automationAccountName
$rbName   = $params.runbookName
$share    = $params.fileShareName
$retention = $params.retentionDays
$schedName = $params.scheduleName
$schedTime = $params.scheduleTimeUtc

if (-not $StorageAccountName) {
    $stateFile = "$PSScriptRoot\.state.json"
    if (Test-Path $stateFile) {
        $state = Get-Content $stateFile | ConvertFrom-Json
        $StorageAccountName = $state.storageAccountName
    } else {
        throw "Specify -StorageAccountName or run 01-deploy-infra.ps1 first"
    }
}

Write-Host "=== Deploying Automation ===" -ForegroundColor Cyan
Write-Host "Automation Account : $aaName"
Write-Host "Storage Account    : $StorageAccountName"

# ---------- Azure CLI Extension ----------
Write-Host "`n[1/6] Checking Automation extension..." -ForegroundColor Yellow
az extension add --name automation --yes 2>$null

# ---------- Automation Account ----------
Write-Host "[2/6] Creating Automation Account..." -ForegroundColor Yellow
az automation account create `
    --name $aaName `
    --resource-group $rg `
    --location $location `
    --output none

# ---------- Managed Identity ----------
Write-Host "[3/6] Enabling Managed Identity..." -ForegroundColor Yellow
az resource update `
    --ids "/subscriptions/$(az account show --query id -o tsv)/resourceGroups/$rg/providers/Microsoft.Automation/automationAccounts/$aaName" `
    --set identity.type=SystemAssigned `
    --output none

$principalId = az resource show `
    --ids "/subscriptions/$(az account show --query id -o tsv)/resourceGroups/$rg/providers/Microsoft.Automation/automationAccounts/$aaName" `
    --query identity.principalId -o tsv

Write-Host "Managed Identity PrincipalId: $principalId"

# Assign Storage Account Contributor role
$saId = az storage account show --name $StorageAccountName --resource-group $rg --query id -o tsv

az role assignment create `
    --assignee-object-id $principalId `
    --assignee-principal-type ServicePrincipal `
    --role "Storage Account Contributor" `
    --scope $saId `
    --output none

Write-Host "Role 'Storage Account Contributor' assigned."

# ---------- Runbook ----------
Write-Host "[4/6] Publishing Runbook..." -ForegroundColor Yellow
$runbookPath = Join-Path $PSScriptRoot "..\runbook\Backup-NfsSnapshot.ps1"

az automation runbook create `
    --automation-account-name $aaName `
    --resource-group $rg `
    --name $rbName `
    --type PowerShell `
    --output none

az automation runbook replace-content `
    --automation-account-name $aaName `
    --resource-group $rg `
    --name $rbName `
    --content "@$runbookPath" `
    --output none

az automation runbook publish `
    --automation-account-name $aaName `
    --resource-group $rg `
    --name $rbName `
    --output none

Write-Host "Runbook '$rbName' published."

# ---------- Schedule ----------
Write-Host "[5/6] Creating daily Schedule..." -ForegroundColor Yellow
az automation schedule create `
    --automation-account-name $aaName `
    --resource-group $rg `
    --name $schedName `
    --frequency Day `
    --interval 1 `
    --start-time $schedTime `
    --time-zone UTC `
    --output none

# ---------- Link Schedule to Runbook (REST API) ----------
Write-Host "[6/6] Linking Schedule to Runbook..." -ForegroundColor Yellow
$subId = az account show --query id -o tsv
$jobScheduleId = [guid]::NewGuid().ToString()

$linkBody = @{
    properties = @{
        schedule = @{ name = $schedName }
        runbook  = @{ name = $rbName }
        parameters = @{
            StorageAccountName = $StorageAccountName
            ResourceGroupName  = $rg
            FileShareName      = $share
            RetentionDays      = "$retention"
        }
    }
} | ConvertTo-Json -Depth 4

$linkUri = "https://management.azure.com/subscriptions/$subId/resourceGroups/$rg" +
           "/providers/Microsoft.Automation/automationAccounts/$aaName" +
           "/jobSchedules/${jobScheduleId}?api-version=2023-11-01"

$token = az account get-access-token --query accessToken -o tsv
$headers = @{
    Authorization  = "Bearer $token"
    'Content-Type' = 'application/json'
}

Invoke-RestMethod -Uri $linkUri -Method PUT -Headers $headers -Body $linkBody | Out-Null

Write-Host "`n=== Automation deployed ===" -ForegroundColor Green
Write-Host "Runbook  : $rbName"
Write-Host "Schedule : $schedName"
Write-Host "Job parameters:"
Write-Host "  StorageAccountName = $StorageAccountName"
Write-Host "  ResourceGroupName  = $rg"
Write-Host "  FileShareName      = $share"
Write-Host "  RetentionDays      = $retention"
