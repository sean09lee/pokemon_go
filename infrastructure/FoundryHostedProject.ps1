# Provisions the separate Foundry account and project used for hosted orchestrators.
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('dev', 'test', 'prod')]
    [string]$Environment
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"

$names = Get-InfraNames -Environment $Environment
$rg = $names.ResourceGroup
$account = $names.HostedFoundry
$projectName = $names.HostedProject
$location = $names.HostedLocation

$accounts = az cognitiveservices account list --resource-group $rg -o json
if ($LASTEXITCODE -ne 0) { throw "Failed to list Foundry accounts in '$rg'." }
$existing = @($accounts | ConvertFrom-Json) | Where-Object { $_.name -eq $account }
if (-not $existing) {
    az cognitiveservices account create --name $account --resource-group $rg --location $location --kind AIServices --sku S0 --custom-domain $account --assign-identity --allow-project-management true --yes --tags $script:TagArguments --output none
    if ($LASTEXITCODE -ne 0) { throw "Failed to create hosted-agent Foundry account '$account'." }
}

$accountDetails = az cognitiveservices account show --name $account --resource-group $rg -o json
if ($LASTEXITCODE -ne 0) { throw "Failed to retrieve Foundry account '$account'." }
$accountDetails = $accountDetails | ConvertFrom-Json
$accountDetailsJson = az rest --method get --url "https://management.azure.com$($accountDetails.id)?api-version=2025-04-01-preview" -o json
if ($LASTEXITCODE -ne 0) { throw "Failed to inspect project management on '$account'." }
$accountDetails = $accountDetailsJson | ConvertFrom-Json
if ($accountDetails.kind -ne 'AIServices' -or $accountDetails.location -ne $location -or $accountDetails.properties.allowProjectManagement -ne $true) {
    throw "Foundry account '$account' is not a project-enabled AIServices account in '$location'. It will not be replaced automatically."
}

$projects = az cognitiveservices account project list --name $account --resource-group $rg -o json
if ($LASTEXITCODE -ne 0) { throw "Failed to list projects in '$account'. Azure CLI 2.80 or newer is required." }
$project = @($projects | ConvertFrom-Json) | Where-Object { $_.name -eq $projectName }
if (-not $project) {
    az cognitiveservices account project create --name $account --resource-group $rg --project-name $projectName --location $location --assign-identity --output none
    if ($LASTEXITCODE -ne 0) { throw "Failed to create Foundry project '$projectName'." }
}
$project = az cognitiveservices account project show --name $account --resource-group $rg --project-name $projectName -o json
if ($LASTEXITCODE -ne 0) { throw "Failed to retrieve Foundry project '$projectName'." }
$project = $project | ConvertFrom-Json
if ([string]::IsNullOrWhiteSpace($project.id) -or [string]::IsNullOrWhiteSpace($project.identity.principalId) -or $project.properties.provisioningState -ne 'Succeeded') {
    throw "Foundry project '$projectName' is not ready or has no system-assigned identity."
}

$deployments = az cognitiveservices account deployment list --name $account --resource-group $rg -o json
if ($LASTEXITCODE -ne 0) { throw "Failed to list model deployments on '$account'." }
$deployment = @($deployments | ConvertFrom-Json) | Where-Object { $_.name -eq $names.HostedModel }
if (-not $deployment) {
    az cognitiveservices account deployment create --name $account --resource-group $rg --deployment-name $names.HostedModel --model-name gpt-5-mini --model-version 2025-08-07 --model-format OpenAI --sku-name GlobalStandard --sku-capacity 10 --output none
    if ($LASTEXITCODE -ne 0) { throw "Failed to deploy the orchestrator model on '$account'." }
}
elseif ($deployment.properties.model.name -ne 'gpt-5-mini' -or $deployment.properties.model.version -ne '2025-08-07' -or $deployment.sku.name -ne 'GlobalStandard') {
    throw "Existing model deployment '$($names.HostedModel)' does not match the expected model; it will not be replaced automatically."
}

$registryJson = az acr show --name $names.Registry --resource-group $rg -o json
if ($LASTEXITCODE -ne 0) { throw "Failed to retrieve registry '$($names.Registry)'." }
$registry = $registryJson | ConvertFrom-Json
$authPolicy = az acr config authentication-as-arm show --registry $names.Registry --query status -o tsv
if ($LASTEXITCODE -ne 0) { throw "Failed to inspect the registry ARM authentication policy." }
if ($authPolicy -ne 'enabled') {
    az acr config authentication-as-arm update --registry $names.Registry --status enabled --output none
    if ($LASTEXITCODE -ne 0) { throw "Failed to enable registry ARM authentication." }
}
$pullRole = if ($registry.roleAssignmentMode -eq 'AbacRepositoryPermissions') { 'Container Registry Repository Reader' } else { 'AcrPull' }
Ensure-RoleAssignment -Scope $registry.id -RoleName $pullRole -AssigneeObjectId $project.identity.principalId -PrincipalType ServicePrincipal -AssigneeDisplayName "Foundry project '$projectName'"
Ensure-RoleAssignment -Scope $accountDetails.id -RoleName 'Foundry User' -AssigneeObjectId $project.identity.principalId -PrincipalType ServicePrincipal -AssigneeDisplayName "Foundry project '$projectName'"

$connections = az cognitiveservices account project connection list --name $account --resource-group $rg --project-name $projectName -o json
if ($LASTEXITCODE -ne 0) { throw "Failed to list connections for '$projectName'." }
$registryConnection = @($connections | ConvertFrom-Json) | Where-Object { $_.name -eq 'container-registry' }
if ($registryConnection -and $registryConnection.properties.target -ne "https://$($registry.loginServer)") {
    throw "Existing project registry connection points to a different target."
}
if (-not $registryConnection) {
    $connectionFile = New-TemporaryFile
    try {
        @{ type = 'container_registry'; target = "https://$($registry.loginServer)"; credentials = @{ type = 'aad' }; metadata = @{ ResourceId = $registry.id } } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $connectionFile -Encoding utf8
        az cognitiveservices account project connection create --name $account --resource-group $rg --project-name $projectName --connection-name container-registry --file $connectionFile --output none
        if ($LASTEXITCODE -ne 0) { throw "Failed to create the Foundry registry connection." }
    }
    finally { Remove-Item -LiteralPath $connectionFile -Force }
}

Write-Host "Foundry project '$projectName' is ready in '$account' ($location)."
