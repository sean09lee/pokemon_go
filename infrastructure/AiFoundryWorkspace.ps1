# Creates/updates the Azure AI Foundry workspace (ML Workspace) and project.
#
# The Foundry workspace organizes AI resources and projects. The orchestrator
# is registered as an agent within a project in this workspace.
#
# Orchestrator workspace is always in dev environment (shared resource).
# Uses existing Key Vault and Storage Account (created by KeyVault.ps1 and AppConfiguration.ps1).
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_common.ps1"

# Orchestrator workspace always goes to dev (shared resource)
$environment = 'dev'
$names = Get-InfraNames -Environment $environment
$rg = $names.ResourceGroup
$aiFoundryName = $names.AiFoundry
$workspace = $names.AiProject
$location = $names.Location
$keyVault = $names.KeyVault
$appConfig = $names.AppConfig
$appInsights = $names.AppInsights

Write-Host "Azure AI Foundry Workspace Setup"
Write-Host "=================================="
Write-Host "Resource Group: $rg"
Write-Host "AI Foundry Resource: $aiFoundryName"
Write-Host "ML Workspace: $workspace"
Write-Host "Key Vault (reusing): $keyVault"
Write-Host "App Insights (reusing): $appInsights"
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

Ensure-ProviderRegistered -Namespace 'Microsoft.MachineLearningServices'

# Get or create the ML Workspace
Write-Host "Checking ML Workspace '$workspace'..."
$existingWorkspace = Get-AzResourceOrNull "az ml workspace show --name $workspace --resource-group $rg"

# Verify existing Key Vault exists (created by KeyVault.ps1)
$existingKv = Get-AzResourceOrNull "az keyvault show --name $keyVault --resource-group $rg"
if ($null -eq $existingKv) {
    throw "Key Vault '$keyVault' not found. Run the KeyVault.ps1 infrastructure step first."
}

# Verify existing App Insights exists (created by AppInsights.ps1)
$existingAppInsights = Get-AzResourceOrNull "az resource show --name $appInsights --resource-group $rg --resource-type Microsoft.Insights/components"
if ($null -eq $existingAppInsights) {
    throw "Application Insights '$appInsights' not found. Run the AppInsights.ps1 infrastructure step first."
}

# Get the Key Vault resource ID
$kvResourceId = az keyvault show --name $keyVault --resource-group $rg --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($kvResourceId)) {
    throw "Failed to retrieve Key Vault '$keyVault' resource ID."
}

# Get the App Insights resource ID
$aiResourceId = az resource show --name $appInsights --resource-group $rg --resource-type Microsoft.Insights/components --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($aiResourceId)) {
    throw "Failed to retrieve Application Insights '$appInsights' resource ID."
}

if ($null -eq $existingWorkspace) {
    Write-Host "ML Workspace '$workspace' does not exist. Creating..."

    # Get the AI Foundry resource first (it must exist)
    $aiFoundry = Get-AzResourceOrNull "az cognitiveservices account show --name $aiFoundryName --resource-group $rg"
    if ($null -eq $aiFoundry) {
        throw "Azure AI Foundry resource '$aiFoundryName' not found. Run the AiFoundry.ps1 infrastructure step first."
    }

    # Create the workspace using existing Key Vault and App Insights
    az ml workspace create `
        --name $workspace `
        --resource-group $rg `
        --location $location `
        --key-vault $kvResourceId `
        --application-insights $aiResourceId `
        --tags $script:TagArguments `
        --output none

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to create ML Workspace '$workspace'."
    }

    Write-Host "Created ML Workspace '$workspace' using existing Key Vault '$keyVault' and App Insights '$appInsights'."
} else {
    Write-Host "ML Workspace '$workspace' already exists. Verifying configuration..."

    # Get current workspace properties
    $currentKvId = $existingWorkspace.keyVaultId
    $currentAiId = $existingWorkspace.applicationInsightsId

    $needsUpdate = $false

    if ($currentKvId -ne $kvResourceId) {
        Write-Host "Key Vault mismatch: Expected $kvResourceId, Got $currentKvId"
        $needsUpdate = $true
    }

    if ($currentAiId -ne $aiResourceId) {
        Write-Host "App Insights mismatch: Expected $aiResourceId, Got $currentAiId"
        $needsUpdate = $true
    }

    if ($needsUpdate) {
        Write-Host "Updating ML Workspace '$workspace' with correct configuration..."
        az ml workspace update `
            --name $workspace `
            --resource-group $rg `
            --key-vault $kvResourceId `
            --application-insights $aiResourceId `
            --output none

        if ($LASTEXITCODE -ne 0) {
            throw "Failed to update ML Workspace '$workspace'."
        }

        Write-Host "Updated ML Workspace '$workspace'."
    } else {
        Write-Host "ML Workspace '$workspace' configuration is correct."
    }
}

# Get the workspace ID
$workspaceId = az ml workspace show --name $workspace --resource-group $rg --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($workspaceId)) {
    throw "Failed to retrieve ML Workspace '$workspace' ID."
}

Write-Host "ML Workspace ID: $workspaceId"
Write-Host ""


Write-Host "Azure AI Foundry Workspace is ready."

