<#
.SYNOPSIS
    Deletes all PoC resources.
#>
$ErrorActionPreference = 'Stop'

$params = Get-Content -Path (Join-Path $PSScriptRoot "..\deploy\parameters.json") | ConvertFrom-Json
$rg = $params.resourceGroupName

Write-Host "=== PoC Cleanup ===" -ForegroundColor Red
Write-Host "The following Resource Group will be deleted: $rg"
Write-Host "This will delete ALL resources in the group." -ForegroundColor Yellow

$confirm = Read-Host "Continue? (y/N)"
if ($confirm -ne 'y') {
    Write-Host "Cancelled."
    return
}

Write-Host "Deleting $rg ..."
az group delete --name $rg --yes --no-wait
Write-Host "Deletion in progress (--no-wait). The RG will disappear in a few minutes."
