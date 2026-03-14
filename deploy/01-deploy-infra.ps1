<#
.SYNOPSIS
    Deploys base infrastructure: Resource Group, VNet, NFS Storage Account, and (optional) client VM.

.DESCRIPTION
    Reads parameters from deploy/parameters.json and creates all required resources.
    Run from the repository root.

.PARAMETER DeployVM
    If specified, also deploys a Linux VM to mount the NFS share (testing only).
#>
param(
    [switch]$DeployVM
)

$ErrorActionPreference = 'Stop'

# ---------- Read parameters ----------
$params = Get-Content -Path "$PSScriptRoot\parameters.json" | ConvertFrom-Json

$rg          = $params.resourceGroupName
$location    = $params.location
$saPrefix    = $params.storageAccountPrefix
$shareName   = $params.fileShareName
$shareQuota  = $params.fileShareQuotaGiB
$vnet        = $params.vnetName
$vnetPrefix  = $params.vnetAddressPrefix
$subnet      = $params.subnetName
$subnetPfx   = $params.subnetAddressPrefix

# Generate unique Storage Account name
$suffix = Get-Random -Minimum 100000 -Maximum 999999
$sa = "$saPrefix$suffix"

Write-Host "=== Deploying infrastructure ===" -ForegroundColor Cyan
Write-Host "Resource Group : $rg"
Write-Host "Location       : $location"
Write-Host "Storage Account: $sa"

# ---------- Resource Group ----------
Write-Host "`n[1/5] Creating Resource Group..." -ForegroundColor Yellow
az group create --name $rg --location $location --output none

# ---------- VNet + Subnet ----------
Write-Host "[2/5] Creating VNet and Subnet with Service Endpoint..." -ForegroundColor Yellow
az network vnet create `
    --resource-group $rg `
    --name $vnet `
    --address-prefix $vnetPrefix `
    --subnet-name $subnet `
    --subnet-prefixes $subnetPfx `
    --output none

az network vnet subnet update `
    --resource-group $rg `
    --vnet-name $vnet `
    --name $subnet `
    --service-endpoints Microsoft.Storage `
    --output none

# ---------- Storage Account (Premium NFS) ----------
Write-Host "[3/5] Creating Storage Account (Premium FileStorage)..." -ForegroundColor Yellow
az storage account create `
    --resource-group $rg `
    --name $sa `
    --location $location `
    --sku Premium_LRS `
    --kind FileStorage `
    --https-only false `
    --default-action Deny `
    --output none

# Add network rule for the subnet
az storage account network-rule add `
    --resource-group $rg `
    --account-name $sa `
    --vnet-name $vnet `
    --subnet $subnet `
    --output none

# ---------- NFS File Share ----------
Write-Host "[4/5] Creating NFS File Share..." -ForegroundColor Yellow
az storage share-rm create `
    --resource-group $rg `
    --storage-account $sa `
    --name $shareName `
    --quota $shareQuota `
    --enabled-protocols NFS `
    --root-squash NoRootSquash `
    --output none

# ---------- Client VM (optional) ----------
if ($DeployVM) {
    $vmName  = $params.vmName
    $vmSize  = $params.vmSize
    $vmImage = $params.vmImage
    $admin   = $params.adminUsername

    Write-Host "[5/5] Creating Linux client VM..." -ForegroundColor Yellow
    az vm create `
        --resource-group $rg `
        --name $vmName `
        --image $vmImage `
        --size $vmSize `
        --vnet-name $vnet `
        --subnet $subnet `
        --admin-username $admin `
        --generate-ssh-keys `
        --nsg-rule NONE `
        --output none

    # Mount NFS
    $vmIp = az vm show --resource-group $rg --name $vmName `
        --show-details --query privateIps -o tsv

    Write-Host "VM created with private IP: $vmIp"
    Write-Host "Mounting NFS on the VM..."

    $mountScript = @"
sudo mkdir -p /mnt/nfs/$shareName
sudo mount -t nfs ${sa}.file.core.windows.net:/${sa}/$shareName /mnt/nfs/$shareName -o vers=4,minorversion=1,sec=sys,nconnect=4
echo '${sa}.file.core.windows.net:/${sa}/$shareName /mnt/nfs/$shareName nfs vers=4,minorversion=1,sec=sys,nconnect=4 0 0' | sudo tee -a /etc/fstab
df -h /mnt/nfs/$shareName
"@

    $mountScript | Out-File -FilePath "$env:TEMP\mount-nfs.sh" -Encoding utf8NoBOM
    az vm run-command invoke `
        --resource-group $rg `
        --name $vmName `
        --command-id RunShellScript `
        --scripts "@$env:TEMP\mount-nfs.sh" `
        --output none
    Write-Host "NFS mounted at /mnt/nfs/$shareName"
} else {
    Write-Host "[5/5] Skipping VM (use -DeployVM to create one)" -ForegroundColor DarkGray
}

# ---------- Summary ----------
Write-Host "`n=== Deployment completed ===" -ForegroundColor Green
Write-Host "Storage Account Name: $sa"
Write-Host "NFS File Share      : $shareName"
Write-Host ""
Write-Host "IMPORTANT: Note the Storage Account name for step 02." -ForegroundColor Magenta

# Save name to state file for the next step
@{ storageAccountName = $sa } | ConvertTo-Json | Out-File "$PSScriptRoot\.state.json" -Encoding utf8NoBOM
Write-Host "(Saved to deploy/.state.json)"
