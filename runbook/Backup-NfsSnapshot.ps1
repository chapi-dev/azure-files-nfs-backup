<#
.SYNOPSIS
    Azure Automation Runbook: creates a snapshot of the NFS file share and cleans up old snapshots.

.DESCRIPTION
    Uses ARM management plane (Invoke-AzRestMethod) instead of data plane cmdlets,
    compatible with subscriptions that block shared key access.

.PARAMETER StorageAccountName
    Name of the Storage Account containing the NFS file share.

.PARAMETER ResourceGroupName
    Name of the Storage Account's Resource Group.

.PARAMETER FileShareName
    Name of the NFS file share.

.PARAMETER RetentionDays
    Snapshot retention in days (default 7).
#>
param(
    [Parameter(Mandatory)]
    [string]$StorageAccountName,

    [Parameter(Mandatory)]
    [string]$ResourceGroupName,

    [Parameter(Mandatory)]
    [string]$FileShareName,

    [int]$RetentionDays = 7
)

# ---------- Authenticate with Managed Identity ----------
Write-Output "Connecting with Managed Identity..."
Connect-AzAccount -Identity | Out-Null

$subId = (Get-AzContext).Subscription.Id
Write-Output "Subscription: $subId"

# ---------- Create snapshot (ARM management plane) ----------
$baseUri = "/subscriptions/$subId/resourceGroups/$ResourceGroupName" +
           "/providers/Microsoft.Storage/storageAccounts/$StorageAccountName" +
           "/fileServices/default/shares/${FileShareName}?`$expand=snapshots&api-version=2025-06-01"

Write-Output "Creating snapshot via PUT $baseUri ..."
$response = Invoke-AzRestMethod -Method PUT -Path $baseUri -Payload '{}'

if ($response.StatusCode -in 200, 201) {
    $snap = ($response.Content | ConvertFrom-Json).properties.snapshotTime
    Write-Output "Snapshot created: $snap"
} else {
    Write-Error "Error creating snapshot (HTTP $($response.StatusCode)): $($response.Content)"
    throw "Snapshot creation failed"
}

# ---------- Clean up old snapshots ----------
$cutoff = (Get-Date).AddDays(-$RetentionDays)
Write-Output "Deleting snapshots older than $cutoff ..."

$listUri = "/subscriptions/$subId/resourceGroups/$ResourceGroupName" +
           "/providers/Microsoft.Storage/storageAccounts/$StorageAccountName" +
           "/fileServices/default/shares?`$expand=snapshots&api-version=2025-06-01"

$list = Invoke-AzRestMethod -Method GET -Path $listUri
$shares = ($list.Content | ConvertFrom-Json).value

foreach ($s in $shares) {
    if ($s.properties.snapshotTime -and $s.name -eq $FileShareName) {
        $snapTime = [datetime]$s.properties.snapshotTime
        if ($snapTime -lt $cutoff) {
            $delUri = "/subscriptions/$subId/resourceGroups/$ResourceGroupName" +
                      "/providers/Microsoft.Storage/storageAccounts/$StorageAccountName" +
                      "/fileServices/default/shares/${FileShareName}?`$expand=snapshots" +
                      "&x-ms-snapshot=$($s.properties.snapshotTime)&api-version=2025-06-01"
            Write-Output "Deleting snapshot $($s.properties.snapshotTime) ..."
            Invoke-AzRestMethod -Method DELETE -Path $delUri | Out-Null
        }
    }
}

Write-Output "Process completed."
