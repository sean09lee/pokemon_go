$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$global:Calls = [System.Collections.Generic.List[object]]::new()
$global:Resources = @{ Account = $false; Project = $false; Model = $false; Connection = $false; Agent = $false; FailVersion = $false; FailInvocation = $false }
$global:RequestBodies = [System.Collections.Generic.List[object]]::new()

function az {
    $arguments = @($args)
    $command = $arguments -join ' '
    $global:Calls.Add($arguments)
    $global:LASTEXITCODE = 0
    switch -Regex ($command) {
        '^account show --query id' { return '00000000-0000-0000-0000-000000000000' }
        '^account show -o json' { return '{"user":{"type":"servicePrincipal"}}' }
        '^account get-access-token ' {
            $bytes = [Text.Encoding]::UTF8.GetBytes('{"oid":"11111111-1111-1111-1111-111111111111"}')
            return "header.$([Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+','-').Replace('/','_')).signature"
        }
        '^cognitiveservices account list ' { if ($global:Resources.Account) { return '[{"name":"dev-agents-teambuilder24bc"}]' } return '[]' }
        '^cognitiveservices account create ' { $global:Resources.Account = $true; return }
        '^cognitiveservices account show ' { return '{"id":"/subscriptions/test/resourceGroups/dev/providers/Microsoft.CognitiveServices/accounts/dev-agents-teambuilder24bc"}' }
        '^rest --method get --url https://management.azure.com' { return '{"id":"/account","kind":"AIServices","location":"westus3","properties":{"allowProjectManagement":true}}' }
        '^cognitiveservices account project list ' { if ($global:Resources.Project) { return '[{"name":"teambuilder-project-dev"}]' } return '[]' }
        '^cognitiveservices account project create ' { $global:Resources.Project = $true; return }
        '^cognitiveservices account project show ' { return '{"id":"/project","identity":{"principalId":"22222222-2222-2222-2222-222222222222"},"properties":{"provisioningState":"Succeeded"}}' }
        '^cognitiveservices account deployment list ' { if ($global:Resources.Model) { return '[{"name":"orchestrator-model","properties":{"model":{"name":"gpt-5-mini","version":"2025-08-07"}},"sku":{"name":"GlobalStandard"}}]' } return '[]' }
        '^cognitiveservices account deployment create ' { $global:Resources.Model = $true; return }
        '^acr show ' { return '{"id":"/registry","loginServer":"test.azurecr.io","roleAssignmentMode":"LegacyRegistryPermissions"}' }
        '^acr config authentication-as-arm show ' { return 'enabled' }
        '^role assignment list ' { return '/existing/role' }
        '^keyvault show ' {
            if ($arguments[[array]::IndexOf($arguments, '--name') + 1] -ne 'shared-kv-team24bc' -or $arguments[[array]::IndexOf($arguments, '--resource-group') + 1] -ne 'shared-rg-teambuilder24bc') { throw 'Agent did not resolve the shared vault.' }
            return '{"id":"/vault","properties":{"vaultUri":"https://test.vault.azure.net/"}}'
        }
        '^cognitiveservices account project connection list ' { if ($global:Resources.Connection) { return '[{"name":"container-registry","properties":{"target":"https://test.azurecr.io"}}]' } return '[]' }
        '^cognitiveservices account project connection create ' {
            $path = $arguments[[Array]::IndexOf($arguments, '--file') + 1]
            $connection = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
            if ($connection.type -ne 'container_registry' -or $connection.credentials.type -ne 'aad' -or $connection.target -ne 'https://test.azurecr.io') { throw 'Incorrect registry connection file.' }
            $global:Resources.Connection = $true; return
        }
        '^rest --method (GET|POST|PATCH) ' {
            $url = $arguments[[Array]::IndexOf($arguments, '--url') + 1]
            $method = $arguments[[Array]::IndexOf($arguments, '--method') + 1]
            $bodyIndex = [Array]::IndexOf($arguments, '--body')
            if ($bodyIndex -ge 0) {
                $bodyPath = $arguments[$bodyIndex + 1].Substring(1)
                $body = Get-Content -LiteralPath $bodyPath -Raw | ConvertFrom-Json
                $global:RequestBodies.Add(@{ Method = $method; Url = $url; Body = $body })
            }
            if ($method -eq 'GET' -and $url -match '/agents\?') {
                if ($global:Resources.Agent) { return '{"data":[{"name":"teambuilder-orchestrator"}],"has_more":false}' }
                return '{"data":[],"has_more":false}'
            }
            if ($method -eq 'GET' -and $url -match '/agents/teambuilder-orchestrator\?') { return '{"instance_identity":{"principal_id":"33333333-3333-3333-3333-333333333333"},"agent_endpoint":{"version_selector":{"version_selection_rules":[{"type":"FixedRatio","agent_version":"1","traffic_percentage":100}]}},"versions":{"latest":{"version":"1"}}}' }
            if ($method -eq 'GET' -and $url -match '/versions/1\?') { return '{"status":"active"}' }
            if ($method -eq 'GET' -and $url -match '/versions/2\?') { if ($global:Resources.FailVersion) { return '{"status":"failed","error":{"message":"image error"}}' } return '{"status":"active"}' }
            if ($method -eq 'POST' -and $url -match '/agents\?') { $global:Resources.Agent = $true; return '{"versions":{"latest":{"version":"1"}}}' }
            if ($method -eq 'POST' -and $url -match '/versions\?') { return '{"version":"2"}' }
            if ($method -eq 'POST' -and $url -match '/endpoint/sessions\?') { return '{"agent_session_id":"session-1"}' }
            if ($method -eq 'GET' -and $url -match '/endpoint/sessions/session-1\?') { return '{"status":"active"}' }
            if ($method -eq 'POST' -and $url -match '/endpoint/protocols/invocations\?') { if ($global:Resources.FailInvocation) { return '{"success":false}' } return '{"success":true,"message":"ready"}' }
            if ($method -eq 'POST' -and $url -match '/endpoint/sessions/session-1:stop\?') { return }
            if ($method -eq 'PATCH') { return '{}' }
            throw "Unexpected Foundry request: $method $url"
        }
        default { throw "Unexpected Azure command: $command" }
    }
}

try {
    $projectScript = Join-Path $root 'infrastructure\FoundryHostedProject.ps1'
    $agentScript = Join-Path $root 'infrastructure\FoundryHostedAgent.ps1'
    & $projectScript -Environment dev
    if (-not ($global:Resources.Account -and $global:Resources.Project -and $global:Resources.Model -and $global:Resources.Connection)) { throw 'Project provisioning did not create its dependencies.' }
    $global:Calls.Clear()
    & $projectScript -Environment dev
    if (@($global:Calls | Where-Object { ($_ -join ' ') -match '^cognitiveservices account (create|project create|deployment create|project connection create) ' }).Count -ne 0) { throw 'Project rerun recreated existing resources.' }

    $image = 'test.azurecr.io/orchestrator@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
    & $agentScript -Environment dev -ImageUri $image
    $create = $global:RequestBodies | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/agents\?' } | Select-Object -Last 1
    if ($create.Body.definition.container_configuration.image -ne $image -or $create.Body.definition.protocol_versions[0].protocol -ne 'invocations' -or $create.Body.definition.environment_variables.Foundry__ModelDeployment -ne 'orchestrator-model') { throw 'Agent definition does not match the hosted container contract.' }
    $variables = $create.Body.definition.environment_variables
    if ($variables.KeyVault__Uri -ne 'https://test.vault.azure.net/' -or $variables.KeyVault__SecretPrefix -cne 'dev-' -or $variables.GitHub__Owner -ne 'sean09lee' -or $variables.GitHub__Repository -ne 'pokemon_go') { throw 'Agent definition is missing the orchestrator settings.' }
    foreach ($secret in @('dev-Sql-ConnectionString', 'dev-GitHub-OrchestratorToken')) {
        if (-not ($global:Calls | Where-Object { ($_ -join ' ') -match "^role assignment list .*33333333.*/vault/secrets/$secret|^role assignment list .*/vault/secrets/$secret.*33333333" })) { throw "Agent identity access to '$secret' was not ensured." }
    }
    $global:RequestBodies.Clear()
    & $agentScript -Environment dev -ImageUri $image
    $patches = @($global:RequestBodies | Where-Object { $_.Method -eq 'PATCH' })
    if ($patches.Count -ne 2 -or $patches[0].Body.agent_endpoint.version_selector.version_selection_rules[0].agent_version -ne '1' -or $patches[1].Body.agent_endpoint.version_selector.version_selection_rules[0].agent_version -ne '2') { throw 'Candidate deployment did not pin the old version and promote the active version.' }

    $global:RequestBodies.Clear()
    $global:Resources.FailVersion = $true
    $failed = $false
    try { & $agentScript -Environment dev -ImageUri $image } catch { if ($_.Exception.Message -notmatch 'image error') { throw }; $failed = $true }
    if (-not $failed -or @($global:RequestBodies | Where-Object { $_.Method -eq 'PATCH' }).Count -ne 1) { throw 'Failed version was promoted or failure was hidden.' }

    $global:RequestBodies.Clear()
    $global:Calls.Clear()
    $global:Resources.FailVersion = $false
    $global:Resources.FailInvocation = $true
    $failed = $false
    try { & $agentScript -Environment dev -ImageUri $image } catch { if ($_.Exception.Message -notmatch 'successful model response') { throw }; $failed = $true }
    if (-not $failed -or @($global:RequestBodies | Where-Object { $_.Method -eq 'PATCH' }).Count -ne 1 -or -not ($global:Calls | Where-Object { ($_ -join ' ') -match 'session-1:stop' })) { throw 'Failed runtime validation was promoted or the session was not stopped.' }
    $global:Resources.FailInvocation = $false
    foreach ($environment in @('test', 'prod')) {
        $global:Calls.Clear()
        $global:RequestBodies.Clear()
        & $agentScript -Environment $environment -ImageUri $image
        $version = $global:RequestBodies | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/versions\?' } | Select-Object -Last 1
        if ($version.Body.definition.environment_variables.KeyVault__SecretPrefix -cne "$environment-") { throw "Missing '$environment' agent secret prefix." }
        $secretScopes = @($global:Calls | Where-Object { $_[0] -eq 'role' -and $_[1] -eq 'assignment' -and $_[2] -eq 'list' -and ($_ -join ' ') -match '33333333-3333-3333-3333-333333333333' })
        if ($secretScopes.Count -ne 2) { throw "Incorrect agent role scope count for '$environment'." }
        foreach ($secret in @('Sql-ConnectionString', 'GitHub-OrchestratorToken')) {
            if (-not ($secretScopes | Where-Object { $_ -contains "/vault/secrets/$environment-$secret" -and $_ -contains 'Key Vault Secrets User' })) { throw "Missing '$environment-$secret' scope." }
        }
    }
    Write-Host 'Foundry hosted project and deployment mock tests passed.'
}
finally {
    Remove-Item Function:az
    Remove-Variable Calls, Resources, RequestBodies -Scope Global
}
