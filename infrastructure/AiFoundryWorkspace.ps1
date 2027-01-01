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

function Remove-SoftDeletedMlWorkspace {
    $subscriptionId = az account show --query id -o tsv
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($subscriptionId)) {
        throw 'Failed to retrieve the current subscription ID for workspace purge.'
    }
    $managementEndpoint = az cloud show --query endpoints.resourceManager -o tsv
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($managementEndpoint)) {
        throw 'Failed to retrieve the Azure Resource Manager endpoint for workspace purge.'
    }
    $managementUri = [uri]$managementEndpoint
    $token = az account get-access-token --resource $managementEndpoint --query accessToken -o tsv
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($token)) {
        throw 'Failed to obtain an Azure Resource Manager token for workspace purge.'
    }

    $resourcePath = "/subscriptions/$($subscriptionId.Trim())/resourceGroups/$rg/providers/Microsoft.MachineLearningServices/workspaces/$workspace"
    $purgeUri = "$($managementEndpoint.TrimEnd('/'))${resourcePath}?api-version=2024-04-01&forceToPurge=true"
    $headers = @{ Authorization = "Bearer $token" }
    Write-Warning "Permanently deleting soft-deleted ML Workspace '$workspace' and its retained workspace data."
    $response = Invoke-WebRequest -Method Delete -Uri $purgeUri -Headers $headers -SkipHttpErrorCheck
    Write-Host "Workspace purge request returned HTTP $($response.StatusCode)."
    if ($response.StatusCode -eq 204) {
        throw "Azure returned HTTP 204 (workspace resource not found); purge of soft-deleted ML Workspace '$workspace' could not be confirmed."
    }
    if ($response.StatusCode -notin @(200, 202)) {
        throw "Failed to purge ML Workspace '$workspace' (HTTP $($response.StatusCode)): $($response.Content)"
    }
    if ($response.StatusCode -ne 202) { return }

    $asyncUrl = $response.Headers['Azure-AsyncOperation'] | Select-Object -First 1
    $locationUrl = $response.Headers['Location'] | Select-Object -First 1
    $statusUrl = if ($asyncUrl) { $asyncUrl } else { $locationUrl }
    if ([string]::IsNullOrWhiteSpace($statusUrl)) {
        throw 'Workspace purge was accepted without an operation status URL; cannot safely retry creation.'
    }
    $statusUri = [uri]$statusUrl
    if ($statusUri.Scheme -ne 'https' -or $statusUri.Authority -ne $managementUri.Authority) {
        throw 'Workspace purge returned an unexpected operation status URL.'
    }

    $deadline = (Get-Date).AddMinutes(15)
    while ((Get-Date) -lt $deadline) {
        $retryAfter = 0
        if (-not [int]::TryParse(($response.Headers['Retry-After'] | Select-Object -First 1), [ref]$retryAfter) -or $retryAfter -lt 1) {
            $retryAfter = 5
        }
        Start-Sleep -Seconds ([Math]::Min($retryAfter, 60))
        $response = Invoke-WebRequest -Method Get -Uri $statusUri.AbsoluteUri -Headers $headers -SkipHttpErrorCheck
        if ($response.StatusCode -notin @(200, 202, 204)) {
            throw "Failed to check workspace purge status (HTTP $($response.StatusCode)): $($response.Content)"
        }
        if ($asyncUrl) {
            if ([string]::IsNullOrWhiteSpace($response.Content)) { throw 'Workspace purge status response was empty.' }
            $status = ($response.Content | ConvertFrom-Json).status
            if ($status -eq 'Succeeded') { return }
            if ($status -in @('Failed', 'Canceled')) { throw "Workspace purge $status`: $($response.Content)" }
            if ([string]::IsNullOrWhiteSpace($status)) { throw 'Workspace purge status response did not contain a status.' }
        } elseif ($response.StatusCode -in @(200, 204)) {
            return
        }
    }
    throw "Timed out waiting for workspace '$workspace' purge; check the Azure operation before retrying."
}

function New-MlWorkspace {
    $output = az ml workspace create `
        --name $workspace `
        --resource-group $rg `
        --location $location `
        --key-vault $kvResourceId `
        --storage-account $saResourceId `
        --application-insights $appInsightsResourceId `
        --tags $script:TagArguments `
        --output none 2>&1
    $exitCode = $LASTEXITCODE
    if ($output) { $output | ForEach-Object { Write-Host $_ } }
    return @{ ExitCode = $exitCode; Output = ($output | Out-String) }
}

# Get or create the ML Workspace
Write-Host "Checking ML Workspace '$workspace'..."
$existingWorkspace = Get-AzResourceOrNull "az ml workspace show --name $workspace --resource-group $rg"

# Verify existing Key Vault exists (created by KeyVault.ps1)
$existingKv = Get-AzResourceOrNull "az keyvault show --name $keyVault --resource-group $($names.PlanResourceGroup)"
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
$kvResourceId = az keyvault show --name $keyVault --resource-group $names.PlanResourceGroup --query id -o tsv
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

    $creation = New-MlWorkspace
    if ($creation.ExitCode -ne 0 -and $creation.Output -match 'Soft-deleted workspace exists') {
        Remove-SoftDeletedMlWorkspace
        $creation = New-MlWorkspace
        if ($creation.ExitCode -ne 0 -and $creation.Output -match 'Soft-deleted workspace exists') {
            throw "ML Workspace '$workspace' is still blocked by a soft-deleted workspace after the purge request."
        }
    }
    if ($creation.ExitCode -ne 0) {
        throw "Failed to create ML Workspace '$workspace'. See Azure CLI output above."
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
        Write-Warning "Configuration mismatch detected. Permanently deleting ML Workspace '$workspace' and its workspace data for recreation."
        az ml workspace delete --name $workspace --resource-group $rg --permanently-delete --yes | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to permanently delete ML Workspace '$workspace'."
        }

        Write-Host "Recreating ML Workspace '$workspace' with correct configuration..."
        $creation = New-MlWorkspace
        if ($creation.ExitCode -ne 0) {
            throw "Failed to recreate ML Workspace '$workspace'. See Azure CLI output above."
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

$keyVaultScope = az keyvault show --name $keyVault --resource-group $names.PlanResourceGroup --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($keyVaultScope)) {
    throw "Failed to retrieve Key Vault '$keyVault' resource ID."
}

# Grant the workspace's managed identity Key Vault Secrets Officer role
Ensure-RoleAssignment -Scope $keyVaultScope -RoleName 'Key Vault Secrets Officer' -AssigneeObjectId $workspacePrincipalId -PrincipalType 'ServicePrincipal' -AssigneeDisplayName "ML Workspace '$workspace'"

Write-Host "Azure AI Foundry Workspace is ready."

