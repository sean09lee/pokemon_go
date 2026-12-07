# Creates/updates Linux container hosting without replacing existing Windows resources.
# -Target selects which single web app this invocation provisions, so each app service
# (the per-environment Blazor app, the shared orchestrator app, etc.) can be deployed
# independently/reusably rather than requiring both to be provisioned in one run.
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('dev', 'test', 'prod')]
    [string]$Environment,

    [Parameter(Mandatory)]
    [ValidateSet('WebApp', 'Orchestrator')]
    [string]$Target
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_common.ps1"

$names = Get-InfraNames -Environment $Environment
$rg = $names.ResourceGroup
$planRg = $names.PlanResourceGroup
$plan = $names.Plan
$webApp = $names.WebApp
$orchestratorWebApp = $names.OrchestratorWebApp
$registry = $names.Registry

$targetWebApp = if ($Target -eq 'WebApp') { $webApp } else { $orchestratorWebApp }
$targetResourceGroup = if ($Target -eq 'WebApp') { $rg } else { $planRg }

# Hardcoded desired state
$desiredPlanSku = 'B1'
$desiredMinTls = '1.2'

# --- App Service plan ---
Write-Host "Checking App Service plan '$plan'..."
$existingPlan = Get-AzResourceOrNull "az appservice plan show --name $plan --resource-group $planRg"
$existingTargetApp = Get-AzResourceOrNull "az webapp show --name $targetWebApp --resource-group $targetResourceGroup"
foreach ($resource in @(@{ Name = $plan; Value = $existingPlan }, @{ Name = $targetWebApp; Value = $existingTargetApp })) {
    if ($null -eq $resource.Value) { continue }
    if ($resource.Value.reserved -eq $true -or $resource.Value.kind -match '(^|,)\s*linux\s*(,|$)') { continue }
    if ($resource.Value.reserved -eq $false) {
        throw "Resource '$($resource.Name)' is Windows. Azure cannot convert these resources to Linux. Back up and explicitly migrate the Windows resource before rerunning infrastructure. This script will not delete it. Retain shared services."
    }
    throw "Unable to determine the operating system of '$($resource.Name)' from Azure metadata. A missing reserved property does not mean Windows. Verify the resource configuration before rerunning; no resources have been changed."
}

if ($null -ne $existingPlan -and
    ($existingPlan.location -replace '\s', '') -ine ($names.Location -replace '\s', '')) {
    throw "Shared plan '$plan' must be in '$($names.Location)' so all applications use the same region."
}

$sharedGroup = Get-AzResourceOrNull "az group show --name $planRg"
if ($null -eq $sharedGroup) {
    az group create --name $planRg --location $names.Location --tags $script:TagArguments | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to create shared hosting resource group '$planRg'." }
}

$registryProvider = 'Microsoft.ContainerRegistry'
$registrationState = az provider show --namespace $registryProvider --query registrationState -o tsv 2>$null
if ($LASTEXITCODE -ne 0 -or $registrationState -ne 'Registered') {
    Write-Host "Registering resource provider '$registryProvider'..."
    az provider register --namespace $registryProvider --wait | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to register '$registryProvider'. The service connection needs Microsoft.ContainerRegistry/register/action at subscription scope, or a subscription administrator must run: az provider register --namespace $registryProvider --wait"
    }
}

$existingRegistry = Get-AzResourceOrNull "az acr show --name $registry --resource-group $rg"
if ($null -eq $existingRegistry) {
    az acr create --name $registry --resource-group $rg --location $names.Location --sku Basic --admin-enabled false --role-assignment-mode rbac --tags $script:TagArguments | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to create container registry '$registry'." }
}

if ($null -eq $existingPlan) {
    Write-Host "App Service plan '$plan' does not exist. Creating..."
    $maxAttempts = 5
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        $createOutput = az appservice plan create --name $plan --resource-group $planRg --location $names.Location --sku $desiredPlanSku --is-linux --tags $script:TagArguments 2>&1
        if ($LASTEXITCODE -eq 0) { break }
        if ($attempt -eq $maxAttempts) { throw "Failed to create App Service plan '$plan' after $maxAttempts attempts. Last error: $($createOutput | Out-String)" }

        $isThrottled = ($createOutput | Out-String) -match 'throttled'
        $delay = if ($isThrottled) { 60 * [Math]::Pow(2, $attempt - 1) } else { 30 * $attempt }
        $delay = [Math]::Min($delay, 300)
        $reason = if ($isThrottled) { 'throttled' } else { 'failed' }
        Write-Host "Plan creation $reason (attempt $attempt/$maxAttempts). Retrying in $delay seconds..."
        Start-Sleep -Seconds $delay
    }
    Write-Host "Created App Service plan '$plan'."

}
else {
    Write-Host "App Service plan '$plan' exists. Comparing properties..."
    if ($existingPlan.sku.name -ne $desiredPlanSku) {
        Write-Host "SKU drift detected ('$($existingPlan.sku.name)' vs '$desiredPlanSku'). Updating..."
        az appservice plan update --name $plan --resource-group $planRg --sku $desiredPlanSku | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed to update App Service plan '$plan'." }
        Write-Host "Updated App Service plan '$plan' SKU."
    }
    else {
        Write-Host "No drift detected on App Service plan '$plan'."
    }
}

$planId = az appservice plan show --name $plan --resource-group $planRg --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($planId)) {
    throw "Failed to resolve shared plan '$plan'."
}

function Ensure-WebApp {
    param(
        [Parameter(Mandatory)]
        [string]$WebApp,

        [Parameter(Mandatory)]
        [string]$ResourceGroup
    )

# --- Web app ---
Write-Host "Checking web app '$WebApp'..."
$existingApp = Get-AzResourceOrNull "az webapp show --name $WebApp --resource-group $ResourceGroup"

if ($null -eq $existingApp) {
    Write-Host "Web app '$WebApp' does not exist. Creating..."

    az webapp create --name $WebApp --resource-group $ResourceGroup --plan $planId --deployment-container-image-name mcr.microsoft.com/dotnet/samples:aspnetapp --https-only true --tags $script:TagArguments | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to create web app '$WebApp'." }
    az webapp config set --name $WebApp --resource-group $ResourceGroup --min-tls-version $desiredMinTls | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to configure web app '$WebApp'." }
    Write-Host "Created web app '$WebApp'."
}
else {
    Write-Host "Web app '$WebApp' exists. Comparing properties..."

    $currentPlanId = $existingApp.appServicePlanId
    if ([string]::IsNullOrWhiteSpace($currentPlanId)) { $currentPlanId = $existingApp.serverFarmId }
    if ($currentPlanId -ine $planId) {
        throw "Web app '$WebApp' is not attached to shared plan '$plan'. Explicitly migrate or recreate this app on the shared plan before rerunning. Retire unused environment-specific plans separately to avoid ongoing charges."
    }

    if ($existingApp.httpsOnly -ne $true) {
        Write-Host "HTTPS-only drift detected. Enabling..."
        az webapp update --name $WebApp --resource-group $ResourceGroup --set httpsOnly=true | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed to enable HTTPS-only on '$WebApp'." }
    }

    $config = az webapp config show --name $WebApp --resource-group $ResourceGroup | ConvertFrom-Json
    $needsConfigUpdate = $false
    if ($config.linuxFxVersion -notlike 'DOCKER|*') {
        throw "Web app '$WebApp' is not configured for a container. Review its hosting configuration before deploying."
    }
    if ($config.minTlsVersion -ne $desiredMinTls) {
        Write-Host "Minimum TLS drift detected ('$($config.minTlsVersion)' vs '$desiredMinTls')."
        $needsConfigUpdate = $true
    }

    if ($needsConfigUpdate) {
        az webapp config set --name $WebApp --resource-group $ResourceGroup --min-tls-version $desiredMinTls | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed to update config on web app '$WebApp'." }
        Write-Host "Updated web app '$WebApp' configuration."
    }
    else {
        Write-Host "No drift detected on web app '$WebApp'."
    }
}

# --- System-assigned managed identity ---
# Grants the web app its own Entra identity so Key Vault/App Configuration RBAC roles
# can be scoped to the app itself rather than relying on connection strings/secrets.
Write-Host "Checking system-assigned managed identity on web app '$WebApp'..."
$identity = az webapp identity show --name $WebApp --resource-group $ResourceGroup | ConvertFrom-Json
if ($null -eq $identity -or [string]::IsNullOrWhiteSpace($identity.principalId)) {
    Write-Host "Assigning system-assigned managed identity to web app '$WebApp'..."
    az webapp identity assign --name $WebApp --resource-group $ResourceGroup | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to assign managed identity to web app '$WebApp'." }
    Write-Host "Assigned system-assigned managed identity to web app '$WebApp'."
}
else {
    Write-Host "Web app '$WebApp' already has a system-assigned managed identity."
}

$principalId = Get-WebAppPrincipalId -WebAppName $WebApp -ResourceGroup $ResourceGroup
if ([string]::IsNullOrWhiteSpace($principalId)) { throw "Managed identity for '$WebApp' is unavailable." }
$registryId = az acr show --name $registry --resource-group $rg --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($registryId)) { throw "Failed to resolve registry '$registry'." }
Ensure-RoleAssignment -Scope $registryId -RoleName 'AcrPull' -AssigneeObjectId $principalId -PrincipalType ServicePrincipal -AssigneeDisplayName $WebApp

az webapp config set --name $WebApp --resource-group $ResourceGroup --always-on true --web-sockets-enabled true | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to configure container hosting on '$WebApp'." }
$appId = az webapp show --name $WebApp --resource-group $ResourceGroup --query id -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($appId)) { throw "Failed to resolve web app '$WebApp'." }
az resource update --ids "$appId/config/web" --set properties.acrUseManagedIdentityCreds=true properties.healthCheckPath=/health/live --output none
if ($LASTEXITCODE -ne 0) { throw "Failed to configure registry authentication for '$WebApp'." }
az webapp config appsettings set --name $WebApp --resource-group $ResourceGroup --settings WEBSITES_PORT=8080 ASPNETCORE_HTTP_PORTS=8080 WEBSITES_ENABLE_APP_SERVICE_STORAGE=false PLAYWRIGHT_BROWSERS_PATH=/ms-playwright --output none
if ($LASTEXITCODE -ne 0) { throw "Failed to configure container settings for '$WebApp'." }
az webapp log config --name $WebApp --resource-group $ResourceGroup --docker-container-logging filesystem --output none
if ($LASTEXITCODE -ne 0) { throw "Failed to enable container logs for '$WebApp'." }
}

Ensure-WebApp -WebApp $targetWebApp -ResourceGroup $targetResourceGroup

