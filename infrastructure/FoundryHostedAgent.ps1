# Deploys the orchestrator image as a versioned Foundry hosted agent.
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('dev', 'test', 'prod')]
    [string]$Environment,
    [Parameter(Mandatory)]
    [string]$ImageUri,
    [ValidatePattern('^[A-Za-z0-9-]+$')]
    [string]$GitHubOwner = 'sean09lee',
    [ValidatePattern('^[A-Za-z0-9_.-]+$')]
    [string]$GitHubRepository = 'pokemon_go'
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"

$names = Get-InfraNames -Environment $Environment
$projectJson = az cognitiveservices account project show --name $names.HostedFoundry --resource-group $names.ResourceGroup --project-name $names.HostedProject -o json
if ($LASTEXITCODE -ne 0) { throw 'Foundry project not found. Run the infrastructure pipeline first.' }
$project = $projectJson | ConvertFrom-Json
if ([string]::IsNullOrWhiteSpace($project.id)) { throw 'Foundry project did not return a resource ID.' }

# The signed-in principal needs data-plane access in addition to ARM contributor access.
$accountJson = az account show -o json
if ($LASTEXITCODE -ne 0) { throw 'Failed to determine the deployment identity.' }
$account = $accountJson | ConvertFrom-Json
$token = az account get-access-token --resource https://management.azure.com --query accessToken -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($token)) { throw 'Failed to obtain the deployment identity token.' }
try {
    $payload = $token.Split('.')[1].Replace('-', '+').Replace('_', '/')
    $payload = $payload.PadRight($payload.Length + (4 - $payload.Length % 4) % 4, '=')
    $principalId = ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)) | ConvertFrom-Json).oid
}
finally { $token = $null; $payload = $null }
if ([string]::IsNullOrWhiteSpace($principalId)) { throw 'The deployment identity token has no object ID.' }
$principalType = if ($account.user.type -eq 'servicePrincipal') { 'ServicePrincipal' } elseif ($account.user.type -eq 'user') { 'User' } else { throw "Unsupported deployment identity type '$($account.user.type)'." }
Ensure-RoleAssignment -Scope $project.id -RoleName 'Foundry Project Manager' -AssigneeObjectId $principalId -PrincipalType $principalType -AssigneeDisplayName 'deployment identity'

$baseUrl = "https://$($names.HostedFoundry).services.ai.azure.com/api/projects/$($names.HostedProject)"
$agentName = 'teambuilder-orchestrator'
$resource = 'https://ai.azure.com'

function Invoke-FoundryRequest {
    param([string]$Method, [string]$Url, [object]$Body, [switch]$MergePatch, [switch]$AllowEmpty)
    $file = $null
    try {
        $arguments = @('rest', '--method', $Method, '--url', $Url, '--resource', $resource, '--output', 'json', '--only-show-errors')
        if ($null -ne $Body) {
            $file = New-TemporaryFile
            $Body | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $file -Encoding utf8
            $arguments += @('--body', "@$file")
        }
        if ($MergePatch) { $arguments += @('--headers', 'Content-Type=application/merge-patch+json') }
        $deadline = [DateTime]::UtcNow.AddMinutes(5)
        do {
            $output = az @arguments 2>&1
            if ($LASTEXITCODE -eq 0) { break }
            $details = $output | Out-String
            if ($Method -ne 'GET' -or $details -notmatch 'Forbidden|403' -or [DateTime]::UtcNow -ge $deadline) {
                throw "Foundry request failed: $Method $Url`n$details"
            }
            Write-Host 'Waiting for Foundry role assignment propagation...'
            Start-Sleep -Seconds 10
        } while ($true)
        if ([string]::IsNullOrWhiteSpace(($output | Out-String))) {
            if ($AllowEmpty) { return }
            throw "Foundry request returned no JSON: $Method $Url"
        }
        return ($output | ConvertFrom-Json)
    }
    finally { if ($file) { Remove-Item -LiteralPath $file -Force } }
}

$agentsUrl = "$baseUrl/agents?api-version=v1"
$list = Invoke-FoundryRequest -Method GET -Url $agentsUrl
if ($null -eq $list.data) { throw 'Foundry returned an unexpected agent list response.' }
$agent = @($list.data) | Where-Object { $_.name -eq $agentName }
while (-not $agent -and $list.has_more) {
    if ([string]::IsNullOrWhiteSpace($list.last_id)) { throw 'Foundry agent listing has no continuation ID.' }
    $after = [Uri]::EscapeDataString($list.last_id)
    $list = Invoke-FoundryRequest -Method GET -Url "$agentsUrl&after=$after"
    if ($null -eq $list.data) { throw 'Foundry returned an unexpected agent list response.' }
    $agent = @($list.data) | Where-Object { $_.name -eq $agentName }
}

function Set-AgentVersion {
    param([string]$Version)
    $body = @{ agent_endpoint = @{ version_selector = @{ version_selection_rules = @(@{ type = 'FixedRatio'; agent_version = $Version; traffic_percentage = 100 }) }; protocol_configuration = @{ invocations = @{} } } }
    $null = Invoke-FoundryRequest -Method PATCH -Url "$baseUrl/agents/$($agentName)?api-version=v1" -Body $body -MergePatch
}

$vaultJson = az keyvault show --name $names.KeyVault --resource-group $names.PlanResourceGroup -o json
if ($LASTEXITCODE -ne 0) { throw 'Key Vault not found. Run the infrastructure pipeline first.' }
$vault = $vaultJson | ConvertFrom-Json

$definition = @{
    kind = 'hosted'
    container_configuration = @{ image = $ImageUri }
    cpu = '1'
    memory = '2Gi'
    protocol_versions = @(@{ protocol = 'invocations'; version = '2.0.0' })
    environment_variables = @{
        Foundry__ModelDeployment = $names.HostedModel
        KeyVault__Uri = $vault.properties.vaultUri
        KeyVault__SecretPrefix = "$($Environment.ToLowerInvariant())-"
        GitHub__Owner = $GitHubOwner
        GitHub__Repository = $GitHubRepository
    }
}
if ($agent) {
    $agentDetails = Invoke-FoundryRequest -Method GET -Url "$baseUrl/agents/$($agentName)?api-version=v1"
    $rules = @($agentDetails.agent_endpoint.version_selector.version_selection_rules)
    $previousVersion = if ($rules.Count -eq 1 -and $rules[0].type -eq 'FixedRatio' -and $rules[0].traffic_percentage -eq 100) { $rules[0].agent_version } else { $agentDetails.versions.latest.version }
    if (-not [string]::IsNullOrWhiteSpace($previousVersion)) {
        $previousStatus = Invoke-FoundryRequest -Method GET -Url "$baseUrl/agents/$agentName/versions/$($previousVersion)?api-version=v1"
        if ($previousStatus.status -eq 'active') { Set-AgentVersion -Version $previousVersion }
        elseif ($previousStatus.status -ne 'failed') { throw 'The current hosted-agent version is not active or failed; refusing to change endpoint routing.' }
    }
    $created = Invoke-FoundryRequest -Method POST -Url "$baseUrl/agents/$agentName/versions?api-version=v1" -Body @{ definition = $definition }
    $version = $created.version
}
else {
    $created = Invoke-FoundryRequest -Method POST -Url "$baseUrl/agents?api-version=v1" -Body @{ name = $agentName; definition = $definition }
    $version = $created.versions.latest.version
}
if ([string]::IsNullOrWhiteSpace($version)) { throw 'Foundry did not return the created agent version.' }

$deadline = [DateTime]::UtcNow.AddMinutes(25)
do {
    $status = Invoke-FoundryRequest -Method GET -Url "$baseUrl/agents/$agentName/versions/$($version)?api-version=v1"
    if ($status.status -eq 'active') { break }
    if ($status.status -in @('failed', 'deleted', 'deleting')) {
        throw "Foundry agent version '$version' failed: $($status.error | ConvertTo-Json -Compress -Depth 6)"
    }
    Start-Sleep -Seconds 10
} while ([DateTime]::UtcNow -lt $deadline)
if ($status.status -ne 'active') { throw "Timed out waiting for Foundry agent version '$version'." }
if (-not $agent) { Set-AgentVersion -Version $version }

$session = Invoke-FoundryRequest -Method POST -Url "$baseUrl/agents/$agentName/endpoint/sessions?api-version=v1" -Body @{ version_indicator = @{ type = 'version_ref'; agent_version = $version } }
$sessionId = $session.agent_session_id
if ([string]::IsNullOrWhiteSpace($sessionId)) { throw 'Foundry did not return a candidate session ID.' }
try {
    $escapedSession = [Uri]::EscapeDataString($sessionId)
    $sessionUrl = "$baseUrl/agents/$agentName/endpoint/sessions/$($escapedSession)?api-version=v1"
    $sessionDeadline = [DateTime]::UtcNow.AddMinutes(10)
    do {
        $sessionState = Invoke-FoundryRequest -Method GET -Url $sessionUrl
        if ($sessionState.status -eq 'active') { break }
        if ($sessionState.status -eq 'failed') { throw "Candidate session failed: $($sessionState.error | ConvertTo-Json -Compress -Depth 6)" }
        Start-Sleep -Seconds 5
    } while ([DateTime]::UtcNow -lt $sessionDeadline)
    if ($sessionState.status -ne 'active') { throw 'Timed out waiting for the candidate session.' }

    $result = Invoke-FoundryRequest -Method POST -Url "$baseUrl/agents/$agentName/endpoint/protocols/invocations?api-version=v1&agent_session_id=$escapedSession" -Body @{ operation = 'query'; agent = 'pm'; query = 'Respond briefly with a confirmation that you are ready.' }
    if ($result.success -ne $true -or [string]::IsNullOrWhiteSpace($result.message)) { throw 'Candidate invocation did not return a successful model response.' }
}
finally {
    $null = Invoke-FoundryRequest -Method POST -Url "$baseUrl/agents/$agentName/endpoint/sessions/$($escapedSession):stop?api-version=v1" -AllowEmpty
}

Set-AgentVersion -Version $version

# The agent's own identity exists only after creation. Grant it just the two secrets it reads.
$agentDetails = Invoke-FoundryRequest -Method GET -Url "$baseUrl/agents/$($agentName)?api-version=v1"
$agentPrincipalId = $agentDetails.instance_identity.principal_id
if ([string]::IsNullOrWhiteSpace($agentPrincipalId)) { throw 'Foundry did not return the agent identity, so Key Vault access could not be granted.' }
foreach ($secret in @('Sql-ConnectionString', 'GitHub-OrchestratorToken')) {
    $secret = "$($Environment.ToLowerInvariant())-$secret"
    Ensure-RoleAssignment -Scope "$($vault.id)/secrets/$secret" -RoleName 'Key Vault Secrets User' -AssigneeObjectId $agentPrincipalId -PrincipalType ServicePrincipal -AssigneeDisplayName "hosted agent '$agentName'"
}
Write-Host "Foundry hosted agent '$agentName' version '$version' passed its model invocation check and is active at $baseUrl/agents/$agentName/endpoint/protocols/invocations."
