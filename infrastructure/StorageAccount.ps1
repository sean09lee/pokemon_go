# Creates/updates the Storage Account for ML Workspace.
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('dev', 'test', 'prod')]
    [string]$Environment
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_common.ps1"

$names = Get-InfraNames -Environment $Environment
$rg = $names.ResourceGroup
$storageAccount = $names.StorageAccount
$location = $names.Location

Write-Host "Storage Account Setup"
Write-Host "====================="
Write-Host "Resource Group: $rg"
Write-Host "Storage Account: $storageAccount"
Write-Host "Location: $location"
Write-Host ""

# Ensure providers are registered
function Ensure-ProviderRegistered {
    param(
        [Parameter(Mandatory)]
        [string]$Namespace
    )

    $state = (az provider show --namespace $Namespace --query registrationState -o tsv 2>$null)
    if ($LASTEXITCODE -eq 0 -and $state -eq 'Registered') {
        Write-Host "Resource provider '$Namespace' is already registered."
        return
    }

    Write-Host "Registering resource provider '$Namespace'..."
    az provider register --namespace $Namespace --wait | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to register resource provider '$Namespace'."
    }

    Write-Host "Resource provider '$Namespace' is registered."
}

Ensure-ProviderRegistered -Namespace 'Microsoft.Storage'

# Get or create the Storage Account
Write-Host "Checking Storage Account '$storageAccount'..."
$existing = Get-AzResourceOrNull "az storage account show --name $storageAccount --resource-group $rg"

if ($null -eq $existing) {
    Write-Host "Storage Account '$storageAccount' does not exist. Creating..."
    az storage account create `
        --name $storageAccount `
        --resource-group $rg `
        --location $location `
        --sku 'Standard_LRS' `
        --kind 'StorageV2' `
        --access-tier 'Hot' `
        --tags $script:TagArguments `
        --output none

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to create Storage Account '$storageAccount'."
    }

    Write-Host "Created Storage Account '$storageAccount'."
} else {
    Write-Host "Storage Account '$storageAccount' already exists."
}

Write-Host "Storage Account is ready."
