# Creates/updates the Azure AI Foundry workspace (ML Workspace) and project.
#
# The Foundry workspace organizes AI resources and projects. The orchestrator
# is registered as an agent within a project in this workspace.
#
# Orchestrator workspace is always in dev environment (shared resource).
# Uses existing Key Vault and Storage Account (created by KeyVault.ps1 and StorageAccount.ps1).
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
$storageAccount = $names.StorageAccount
$appInsights = $names.AppInsights
$logAnalytics = $names.LogAnalytics

Write-Host "Azure AI Foundry Workspace Setup"
Write-Host "=================================="
Write-Host "Resource Group: $rg"
Write-Host "AI Foundry Resource: $aiFoundryName"
Write-Host "ML Workspace: $workspace"
Write-Host "Key Vault (reusing): $keyVault"
Write-Host "Storage Account (reusing): $storageAccount"
Write-Host "Log Analytics (reusing): $logAnalytics"
Write-Host "Application Insights (reusing): $appInsights"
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

# Verify existing Storage Account exists (created by StorageAccount.ps1)
$existingSa = Get-AzResourceOrNull "az storage account show --name $storageAccount --resource-group $rg"
if ($null -eq $existingSa) {
    throw "Storage Account '$storageAccount' not found. Run the StorageAccount.ps1 infrastructure step first."
}

# Verify existing Log Analytics workspace exists (created by AppInsights.ps1)
$existingLogs = Get-AzResourceOrNull "az monitor log-analytics workspace show --workspace-name $logAnalytics --resource-group $rg"
if ($null -eq $existingLogs) {
    throw "Log Analytics workspace '$logAnalytics' not found. Run the AppInsights.ps1 infrastructure step first."
}

# Verify existing Application Insights exists (created by AppInsights.ps1)
# Use generic resource show instead of app-insights command to avoid extension issues
$existingAppInsights = Get-AzResourceOrNull "az resource show --name $appInsights --resource-group $rg --resource-type Microsoft.Insights/components"
if ($null -eq $existingAppInsights) {
    throw "Application Insights '$appInsights' not found. Run the AppInsights.ps1 infrastructure step first."
}

# Get the Key Vault resource ID
$kvResourceId = az keyvault show --name $keyVault --resource-group $rg --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($kvResourceId)) {
    throw "Failed to retrieve Key Vault '$keyVault' resource ID."
}

# Get the Storage Account resource ID
$saResourceId = az storage account show --name $storageAccount --resource-group $rg --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($saResourceId)) {
    throw "Failed to retrieve Storage Account '$storageAccount' resource ID."
}

# Get the Log Analytics workspace resource ID
$logsResourceId = az monitor log-analytics workspace show --workspace-name $logAnalytics --resource-group $rg --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($logsResourceId)) {
    throw "Failed to retrieve Log Analytics workspace '$logAnalytics' resource ID."
}

# Get the Application Insights resource ID
$appInsightsResourceId = az resource show --name $appInsights --resource-group $rg --resource-type Microsoft.Insights/components --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($appInsightsResourceId)) {
    throw "Failed to retrieve Application Insights '$appInsights' resource ID."
}

if ($null -eq $existingWorkspace) {
    Write-Host "ML Workspace '$workspace' does not exist. Creating..."

    # Get the AI Foundry resource first (it must exist)
    $aiFoundry = Get-AzResourceOrNull "az cognitiveservices account show --name $aiFoundryName --resource-group $rg"
    if ($null -eq $aiFoundry) {
        throw "Azure AI Foundry resource '$aiFoundryName' not found. Run the AiFoundry.ps1 infrastructure step first."
    }

    # Purge any soft-deleted workspace with the same name via REST API
    Write-Host "Checking for soft-deleted workspace and purging if found..."
    $subscriptionId = (az account show --query id -o tsv)
    $restUri = "/subscriptions/$subscriptionId/resourceGroups/$rg/providers/Microsoft.MachineLearningServices/workspaces/$workspace/softDeletedWorkspaces/$workspace"
    az rest --method DELETE --url "https://management.azure.com$restUri" --api-version 2024-01-01-preview 2>$null | Out-Null
    # Ignore errors if workspace doesn't exist in soft-delete state

    # Create the workspace using existing Key Vault, Storage Account, Log Analytics, and App Insights
    az ml workspace create `
        --name $workspace `
        --resource-group $rg `
        --location $location `
        --key-vault $kvResourceId `
        --storage-account $saResourceId `
        --application-insights $appInsightsResourceId `
        --tags $script:TagArguments `
        --output none

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to create ML Workspace '$workspace'."
    }

    Write-Host "Created ML Workspace '$workspace' using existing Key Vault, Storage Account, Log Analytics, and App Insights."
} else {
    Write-Host "ML Workspace '$workspace' already exists. Verifying configuration..."

    # Get current workspace properties
    $currentKvId = $existingWorkspace.keyVaultId
    $currentSaId = $existingWorkspace.storageAccountId
    $currentAppInsightsId = $existingWorkspace.applicationInsightsId

    $needsRecreate = $false

    if ($currentKvId -ne $kvResourceId) {
        Write-Host "Key Vault mismatch: Expected $kvResourceId, Got $currentKvId"
        $needsRecreate = $true
    }

    if ($currentSaId -ne $saResourceId) {
        Write-Host "Storage Account mismatch: Expected $saResourceId, Got $currentSaId"
        $needsRecreate = $true
    }

    if ($currentAppInsightsId -ne $appInsightsResourceId) {
        Write-Host "Application Insights mismatch: Expected $appInsightsResourceId, Got $currentAppInsightsId"
        $needsRecreate = $true
    }

    if ($needsRecreate) {
        Write-Host "Configuration mismatch detected. Deleting ML Workspace '$workspace' for recreation with correct parameters..."
        az ml workspace delete --name $workspace --resource-group $rg --yes | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to delete ML Workspace '$workspace'."
        }

        Write-Host "Waiting for workspace deletion to complete..."
        Start-Sleep -Seconds 10

        Write-Host "Purging soft-deleted workspace via REST API..."
        $subscriptionId = (az account show --query id -o tsv)
        $restUri = "/subscriptions/$subscriptionId/resourceGroups/$rg/providers/Microsoft.MachineLearningServices/workspaces/$workspace/softDeletedWorkspaces/$workspace"
        az rest --method DELETE --url "https://management.azure.com$restUri" --api-version 2024-01-01-preview 2>$null | Out-Null
        # Ignore errors if workspace doesn't exist in soft-delete state

        Write-Host "Waiting for purge to complete..."
        Start-Sleep -Seconds 5

        Write-Host "Recreating ML Workspace '$workspace' with correct configuration..."
        az ml workspace create `
            --name $workspace `
            --resource-group $rg `
            --location $location `
            --key-vault $kvResourceId `
            --storage-account $saResourceId `
            --application-insights $appInsightsResourceId `
            --tags $script:TagArguments `
            --output none

        if ($LASTEXITCODE -ne 0) {
            throw "Failed to recreate ML Workspace '$workspace'."
        }

        Write-Host "Recreated ML Workspace '$workspace' with correct configuration."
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

# Grant the workspace's managed identity access to the Key Vault
Write-Host "Configuring Key Vault access for ML Workspace managed identity..."

# Retrieve full workspace details to get managed identity
$workspaceDetails = az ml workspace show --name $workspace --resource-group $rg --output json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $null -eq $workspaceDetails) {
    throw "Failed to retrieve ML Workspace '$workspace' details."
}

# The managed identity principal ID may be under different paths depending on ML SDK version
# Try the most common paths
$workspacePrincipalId = $null
if ($null -ne $workspaceDetails.identity.principal_id) {
    $workspacePrincipalId = $workspaceDetails.identity.principal_id
} elseif ($null -ne $workspaceDetails.systemAssignedIdentity.principalId) {
    $workspacePrincipalId = $workspaceDetails.systemAssignedIdentity.principalId
}

if ([string]::IsNullOrWhiteSpace($workspacePrincipalId)) {
    Write-Host "DEBUG: Workspace details: $($workspaceDetails | ConvertTo-Json -Depth 10)"
    throw "Failed to retrieve ML Workspace '$workspace' managed identity principal ID. Workspace may not have a system-assigned identity yet."
}

$keyVaultScope = az keyvault show --name $keyVault --resource-group $rg --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($keyVaultScope)) {
    throw "Failed to retrieve Key Vault '$keyVault' resource ID."
}

# Grant the workspace's managed identity Key Vault Secrets Officer role
Ensure-RoleAssignment -Scope $keyVaultScope -RoleName 'Key Vault Secrets Officer' -AssigneeObjectId $workspacePrincipalId -PrincipalType 'ServicePrincipal' -AssigneeDisplayName "ML Workspace '$workspace'"

Write-Host "Azure AI Foundry Workspace is ready."

