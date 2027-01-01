$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent

$dockerfile = Get-Content (Join-Path $repoRoot 'Dockerfile') -Raw
$finalStageIndex = $dockerfile.IndexOf('FROM mcr.microsoft.com/dotnet/aspnet:10.0-noble AS final')
$dependencyIndex = $dockerfile.IndexOf('apt-get install -y --no-install-recommends libatomic1')
$playwrightInstallIndex = $dockerfile.IndexOf('.playwright/node/linux-x64/node .playwright/package/cli.js install')
$permissionIndex = $dockerfile.IndexOf('chmod a+rx /app/.playwright/node/linux-x64/node')
$appUserIndex = $dockerfile.IndexOf('USER $APP_UID')
$driverCheckIndex = $dockerfile.IndexOf('RUN test -x /app/.playwright/node/linux-x64/node')
if ($finalStageIndex -lt 0 -or $dependencyIndex -le $finalStageIndex -or $playwrightInstallIndex -le $dependencyIndex) {
    throw 'The final image must install libatomic1 before launching the Playwright Node driver.'
}
if ($dockerfile -notmatch 'chmod -R a\+rX /app/\.playwright' -or
    $permissionIndex -lt 0 -or $appUserIndex -le $permissionIndex -or
    $driverCheckIndex -le $appUserIndex) {
    throw 'The Playwright driver must be accessible and executable, with a check after switching to the non-root app user.'
}

foreach ($path in @('infrastructure/_common.ps1', 'infrastructure/AppService.ps1', 'infrastructure/AiFoundry.ps1', 'infrastructure/SqlDatabase.ps1', 'infrastructure/KeyVault.ps1')) {
    $tokens = $null
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot $path), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw ($parseErrors | Out-String) }
}

. "$repoRoot/infrastructure/_common.ps1"
$script:UniqueSuffix = '410c'
foreach ($environment in @('dev', 'test', 'prod')) {
    $names = Get-InfraNames -Environment $environment
    $resources = @{
        ResourceGroup = 'rg'; WebApp = 'web'; AppInsights = 'insights'
        LogAnalytics = 'logs'
        SqlServer = 'sql'; SqlFirewallRule = 'firewall'
        AiFoundry = 'ai'; AiDeployment = 'model'
    }
    foreach ($resource in $resources.Keys) {
        if ($names[$resource] -ne "$environment-$($resources[$resource])-teambuilder410c") {
            throw "Resource naming regression for '$environment/$resource'."
        }
    }
    if ($names.Plan -ne 'shared-plan-teambuilder410c' -or
        $names.PlanResourceGroup -ne 'shared-rg-teambuilder410c' -or
        $names.AppConfig -ne 'shared-config-teambuilder410c' -or
        $names.KeyVault -ne 'shared-kv-team410c' -or
        $names.SqlDatabase -ne 'TeamBuilder' -or
        $names.Registry -ne "${environment}acrteambuilder410c" -or
        $names.Registry -notmatch '^[a-z0-9]{5,50}$' -or
        $names.KeyVault.Length -gt 24) {
        throw "Shared hosting or Azure naming constraint regression for '$environment'."
    }
}

function az {
    if (($args -join ' ') -eq 'account show --query id -o tsv') {
        $global:LASTEXITCODE = 0
        return '00000000-0000-0000-0000-000000000000'
    }
    if (($args -join ' ') -match '^(appservice plan show|webapp show) ') {
        $global:LASTEXITCODE = 0
        return '{"reserved":false,"sku":{"name":"F1"}}'
    }
    throw "Unexpected Azure command: $($args -join ' ')"
}

$blockedWindowsMigration = $false
try {
    & "$repoRoot/infrastructure/AppService.ps1" -Environment dev -Target WebApp
}
catch {
    if ($_.Exception.Message -notmatch 'Azure cannot convert these resources to Linux') { throw }
    $blockedWindowsMigration = $true
}
finally {
    Remove-Item Function:az
}
if (-not $blockedWindowsMigration) { throw 'Existing Windows resources were not protected.' }

$global:ContainerTestCommands = [System.Collections.Generic.List[string]]::new()
$global:ContainerTestExisting = $false
$global:ContainerTestAppsExist = $false
function az {
    $command = $args -join ' '
    $global:ContainerTestCommands.Add($command)
    $global:LASTEXITCODE = 0
    switch -Regex ($command) {
        '^account show ' { return '00000000-0000-0000-0000-000000000000' }
        '^provider show --namespace Microsoft.ContainerRegistry ' {
            if ($global:ContainerTestExisting) { return 'Registered' }
            return 'NotRegistered'
        }
        '^provider register --namespace Microsoft.ContainerRegistry --wait$' { return }
        '^group show ' {
            if ($global:ContainerTestExisting) { return '{"name":"shared"}' }
            $global:LASTEXITCODE = 1
            return
        }
        '^appservice plan show .*--query id' { return '/subscriptions/test/resourceGroups/shared-rg-teambuilder24bc/providers/Microsoft.Web/serverfarms/shared-plan-teambuilder24bc' }
        '^appservice plan show ' {
            if ($global:ContainerTestExisting) { return '{"kind":"linux","location":"West US 2","sku":{"name":"B1"}}' }
            $global:LASTEXITCODE = 1
            return
        }
        '^webapp show .*--query id' { return '/subscriptions/test/resourceGroups/test/providers/Microsoft.Web/sites/test' }
        '^webapp show ' {
            if ($global:ContainerTestAppsExist) { return '{"kind":"app,linux,container","httpsOnly":true,"appServicePlanId":"/subscriptions/test/resourceGroups/shared-rg-teambuilder24bc/providers/Microsoft.Web/serverfarms/shared-plan-teambuilder24bc"}' }
            $global:LASTEXITCODE = 1
            return
        }
        '^acr show .*--query id' { return '/subscriptions/test/resourceGroups/test/providers/Microsoft.ContainerRegistry/registries/test' }
        '^acr show ' {
            if ($global:ContainerTestExisting) { return '{"name":"test"}' }
            $global:LASTEXITCODE = 1
            return
        }
        '^webapp config show ' { return '{"linuxFxVersion":"DOCKER|registry/teambuilder:42","minTlsVersion":"1.2"}' }
        '^webapp identity show .*--query principalId' { return '11111111-1111-1111-1111-111111111111' }
        '^webapp identity show ' { return '{"principalId":"11111111-1111-1111-1111-111111111111"}' }
        '^role assignment list ' { return '/existing/assignment' }
        '^(group create|acr create|appservice plan create|webapp create|webapp config set|webapp config appsettings set|webapp log config|resource update) ' { return }
        default { throw "Unexpected Azure command: $command" }
    }
}

try {
    & "$repoRoot/infrastructure/AppService.ps1" -Environment dev -Target WebApp
    $registrationIndex = $global:ContainerTestCommands.IndexOf('provider register --namespace Microsoft.ContainerRegistry --wait')
    $registryCreation = $global:ContainerTestCommands | Where-Object { $_ -match '^acr create ' } | Select-Object -First 1
    if ($registrationIndex -lt 0 -or $registrationIndex -ge $global:ContainerTestCommands.IndexOf($registryCreation)) {
        throw 'The registry provider was not registered and awaited before registry creation.'
    }
    if (-not ($global:ContainerTestCommands | Where-Object { $_ -match '^appservice plan create .*--sku B1 --is-linux' }) -or
        -not ($global:ContainerTestCommands | Where-Object { $_ -match '^acr create .*--admin-enabled false' }) -or
        -not ($global:ContainerTestCommands | Where-Object { $_ -match 'properties.acrUseManagedIdentityCreds=true' })) {
        throw 'Linux hosting creation did not configure the plan, registry, or managed-identity image pulls.'
    }
    $devCreation = $global:ContainerTestCommands | Where-Object { $_ -match '^webapp create .*--name dev-web-teambuilder24bc ' } | Select-Object -First 1
    if ($devCreation -notmatch '--plan (?<PlanId>\S+)') { throw 'Dev app did not receive a full shared plan ID.' }
    $sharedPlanId = $Matches.PlanId
    if ($sharedPlanId -notmatch '/resourceGroups/shared-rg-teambuilder24bc/providers/Microsoft.Web/serverfarms/shared-plan-teambuilder24bc$') {
        throw 'Dev app is not using the shared hosting resource group.'
    }

    $global:ContainerTestCommands.Clear()
    & "$repoRoot/infrastructure/AppService.ps1" -Environment dev -Target Orchestrator
    $devOrchestratorCreation = $global:ContainerTestCommands | Where-Object { $_ -match '^webapp create .*--name shared-orchestrator-teambuilder24bc ' } | Select-Object -First 1
    if ($null -eq $devOrchestratorCreation) { throw 'The shared orchestrator app was not created independently of the web app.' }
    if ($devOrchestratorCreation -notmatch '--resource-group shared-rg-teambuilder24bc ') {
        throw 'The orchestrator app is not hosted in the shared plan resource group.'
    }
    $global:ContainerTestCommands.Clear()
    $global:ContainerTestExisting = $true
    $global:ContainerTestAppsExist = $true
    & "$repoRoot/infrastructure/AppService.ps1" -Environment dev -Target WebApp
    if ($global:ContainerTestCommands | Where-Object { $_ -match '^(provider register|acr create|appservice plan create|webapp create) |--linux-fx-version|--runtime' }) {
        throw 'Infrastructure rerun registered an existing provider, recreated resources, or overwrote the deployed container.'
    }

    $global:ContainerTestCommands.Clear()
    $global:ContainerTestAppsExist = $false
    & "$repoRoot/infrastructure/AppService.ps1" -Environment prod -Target WebApp
    $prodCreation = $global:ContainerTestCommands | Where-Object { $_ -match '^webapp create .*--name prod-web-teambuilder24bc ' } | Select-Object -First 1
    if ($prodCreation -notmatch '--plan (?<PlanId>\S+)' -or $Matches.PlanId -ne $sharedPlanId -or
        $prodCreation -notmatch '--resource-group prod-rg-teambuilder24bc ' -or
        ($global:ContainerTestCommands | Where-Object { $_ -match '^appservice plan create ' })) {
        throw 'Production did not reuse the dev shared plan while keeping a separate application resource group.'
    }
}
finally {
    Remove-Item Function:az
    Remove-Variable ContainerTestCommands, ContainerTestExisting, ContainerTestAppsExist -Scope Global
}

$includes = @{
    '.pipelines/infrastructure-release.pipeline.yaml' = @('infrastructure-jobs.yaml')
    '.pipelines/teambuilder-build.pipeline.yaml' = @('build-steps.yaml')
    '.pipelines/teambuilder-release.pipeline.yaml' = @('release-jobs.yaml')
    '.pipelines/teambuilder.pipeline.yaml' = @('infrastructure-jobs.yaml', 'build-steps.yaml', 'release-jobs.yaml')
}
foreach ($pipeline in $includes.Keys) {
    $yaml = Get-Content (Join-Path $repoRoot $pipeline) -Raw
    foreach ($template in $includes[$pipeline]) {
        if ($yaml -notmatch [regex]::Escape("templates/$template")) { throw "Pipeline '$pipeline' does not include '$template'." }
    }
}

$infra = Get-Content (Join-Path $repoRoot '.pipelines/templates/infrastructure-jobs.yaml') -Raw
$build = Get-Content (Join-Path $repoRoot '.pipelines/templates/build-steps.yaml') -Raw
$release = Get-Content (Join-Path $repoRoot '.pipelines/templates/release-jobs.yaml') -Raw
foreach ($template in @($build, $release)) {
    $blocks = [regex]::Matches($template, '(?m)^(?<indent> +)(?:script|inlineScript): \|\r?\n(?<body>(?:(?:\k<indent>  .*| *)\r?\n?)+)')
    if ($blocks.Count -eq 0) { throw 'A shared pipeline template has no inline scripts.' }
    foreach ($block in $blocks) {
        $tokens = $null
        $parseErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($block.Groups['body'].Value, [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors.Count -gt 0) { throw ($parseErrors | Out-String) }
    }
}
if ($infra -notmatch '(?s)job: ApproveInfrastructure.*?pool: server.*?ManualValidation@1.*?onTimeout: ''reject''.*?deployment: DeployInfrastructure.*?dependsOn: ApproveInfrastructure.*?SqlDatabase\.ps1.*?ConnectionStrings\.ps1.*?SQL_ADMIN_PASSWORD: \$\(sqlAdminPassword\)') {
    throw 'Shared infrastructure jobs must require approval and provision connection string references after SQL.'
}
if ($release -notmatch '(?s)job: ApproveRelease.*?pool: server.*?ManualValidation@1.*?onTimeout: ''reject''.*?deployment: DeployWebApp.*?dependsOn: ApproveRelease.*?deployment: DeployOrchestrator.*?dependsOn: DeployWebApp') {
    throw 'Shared release jobs must require approval before both deployments.'
}
if ($build -notmatch 'image.tar' -or $build -notmatch 'Verify Chromium' -or $release -notmatch 'image.tar' -or $release -match 'zipDeploy|runFromPackage') {
    throw 'Shared build and release templates must preserve the tested Linux container artifact contract.'
}
if (($release | Select-String -Pattern '\$\{\{ parameters\.artifactPath \}\}' -AllMatches).Matches.Count -ne 2 -or $release -match '\$\(artifactPath\)') {
    throw 'Both release images must use the supplied template artifact path.'
}
$combined = Get-Content (Join-Path $repoRoot '.pipelines/teambuilder.pipeline.yaml') -Raw
$standalone = Get-Content (Join-Path $repoRoot '.pipelines/teambuilder-release.pipeline.yaml') -Raw
if ($combined -notmatch '(?s)artifactSource: current.*artifactPath: ''\$\(Pipeline.Workspace\)''.*buildId: ''\$\(Build.BuildId\)''' -or
    $standalone -notmatch '(?s)artifactSource: build.*artifactPath: ''\$\(Pipeline.Workspace\)/build''.*buildId: ''\$\(resources.pipeline.build.runID\)''') {
    throw 'Release pipelines must select the matching artifact source, path, and build ID.'
}

$global:ConfigTestCommands = [System.Collections.Generic.List[object]]::new()
$originalConfigAdminGroup = $env:ADMIN_GROUP_OBJECT_ID
$env:ADMIN_GROUP_OBJECT_ID = '33333333-3333-3333-3333-333333333333'
function az {
    $global:ConfigTestCommands.Add(@($args))
    $global:LASTEXITCODE = 0
    switch -Regex ($args -join ' ') {
        '^account show ' { return '00000000-0000-0000-0000-000000000000' }
        '^provider show ' { return 'Registered' }
        '^appconfig show .*--query id' { return '/subscriptions/test/resourceGroups/shared-rg-teambuilder24bc/providers/Microsoft.AppConfiguration/configurationStores/shared-config-teambuilder24bc' }
        '^appconfig show ' { return '{"sku":{"name":"Standard"}}' }
        '^webapp identity show ' { return '11111111-1111-1111-1111-111111111111' }
        '^role assignment list ' { return '/existing/assignment' }
        default { throw "Unexpected Azure operation: $($args -join ' ')" }
    }
}
try {
    foreach ($environment in @('dev', 'test', 'prod')) {
        $global:ConfigTestCommands.Clear()
        & "$repoRoot/infrastructure/AppConfiguration.ps1" -Environment $environment
        $lookups = @($global:ConfigTestCommands | Where-Object { $_[0] -eq 'appconfig' -and $_[1] -eq 'show' })
        if ($lookups.Count -lt 2 -or @($lookups | Where-Object { $_[[array]::IndexOf($_, '--name') + 1] -ne 'shared-config-teambuilder24bc' -or $_[[array]::IndexOf($_, '--resource-group') + 1] -ne 'shared-rg-teambuilder24bc' }).Count -ne 0) { throw 'App Configuration was not resolved in the shared resource group.' }
        if (-not ($global:ConfigTestCommands | Where-Object { $_[0] -eq 'webapp' -and $_ -contains "$environment-web-teambuilder24bc" -and $_ -contains "$environment-rg-teambuilder24bc" })) { throw "Web app identity was not resolved in $environment." }
    }
}
finally {
    Remove-Item Function:az
    Remove-Variable ConfigTestCommands -Scope Global
    $env:ADMIN_GROUP_OBJECT_ID = $originalConfigAdminGroup
}
$global:VaultTestCommands = [System.Collections.Generic.List[object]]::new()
$global:VaultTestPrincipal = '22222222-2222-2222-2222-222222222222'
$global:VaultTestAssigned = $false
$originalAdminGroup = $env:ADMIN_GROUP_OBJECT_ID
$env:ADMIN_GROUP_OBJECT_ID = '33333333-3333-3333-3333-333333333333'
function az {
    $command = $args -join ' '
    $global:VaultTestCommands.Add(@($args))
    $global:LASTEXITCODE = 0
    switch -Regex ($command) {
        '^account get-access-token ' {
            $json = @{ oid = $global:VaultTestPrincipal } | ConvertTo-Json -Compress
            $encoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($json)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
            return "header.$encoded.signature"
        }
        '^account show --query user.type' { return 'servicePrincipal' }
        '^account show ' { return '00000000-0000-0000-0000-000000000000' }
        '^provider show ' { return 'Registered' }
        '^keyvault show .*--query id' { return '/subscriptions/test/resourceGroups/shared-rg-teambuilder24bc/providers/Microsoft.KeyVault/vaults/shared-kv-team24bc' }
        '^keyvault show ' { return '{"properties":{"sku":{"name":"standard"},"enableRbacAuthorization":true,"softDeleteRetentionInDays":90}}' }
        '^webapp identity show ' { return '11111111-1111-1111-1111-111111111111' }
        '^role assignment list ' {
            if ($command.Contains($global:VaultTestPrincipal) -and -not $global:VaultTestAssigned) { return }
            return '/existing/assignment'
        }
        '^role assignment create ' { $global:VaultTestAssigned = $true; return }
        default { throw "Unexpected Azure operation: $($args[0..2] -join ' ')" }
    }
}
try {
    & "$repoRoot/infrastructure/KeyVault.ps1" -Environment dev
    $vaultLookups = @($global:VaultTestCommands | Where-Object { $_[0] -eq 'keyvault' -and $_[1] -eq 'show' })
    if ($vaultLookups.Count -eq 0 -or @($vaultLookups | Where-Object { $_[[array]::IndexOf($_, '--name') + 1] -ne 'shared-kv-team24bc' -or $_[[array]::IndexOf($_, '--resource-group') + 1] -ne 'shared-rg-teambuilder24bc' }).Count -ne 0) { throw 'Vault lookup did not use the shared resource group and name.' }
    $identityLookups = @($global:VaultTestCommands | Where-Object { $_[0] -eq 'webapp' -and $_[1] -eq 'identity' })
    if (-not ($identityLookups | Where-Object { $_ -contains 'dev-web-teambuilder24bc' -and $_ -contains 'dev-rg-teambuilder24bc' })) { throw 'Dev web app identity must use its environment resource group.' }
    $assignment = @($global:VaultTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'role assignment create' })
    if ($assignment.Count -ne 1 -or
        $assignment[0][[array]::IndexOf($assignment[0], '--assignee-object-id') + 1] -ne $global:VaultTestPrincipal -or
        $assignment[0][[array]::IndexOf($assignment[0], '--role') + 1] -ne 'Key Vault Secrets Officer' -or
        $assignment[0][[array]::IndexOf($assignment[0], '--assignee-principal-type') + 1] -ne 'ServicePrincipal' -or
        $assignment[0][[array]::IndexOf($assignment[0], '--scope') + 1] -notmatch '/vaults/shared-kv-team24bc$') {
        throw 'Pipeline identity was not granted vault-scoped Key Vault Secrets Officer using its object ID.'
    }
    $global:VaultTestCommands.Clear()
    & "$repoRoot/infrastructure/KeyVault.ps1" -Environment dev
    if ($global:VaultTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'role assignment create' }) {
        throw 'An existing deployment identity vault role was recreated.'
    }
}
finally {
    Remove-Item Function:az
    Remove-Variable VaultTestCommands, VaultTestPrincipal, VaultTestAssigned -Scope Global
    $env:ADMIN_GROUP_OBJECT_ID = $originalAdminGroup
}

$global:AiTestCommands = [System.Collections.Generic.List[object]]::new()
$global:AiTestSettings = @{}
$global:AiTestSecrets = @{}
$global:AiTestEnvironment = 'dev'
$global:AiTestKey = 'fake-foundry-key-for-tests'
$global:AiTestDenySecretWrite = $false
function az {
    $command = $args -join ' '
    $global:AiTestCommands.Add(@($args))
    $global:LASTEXITCODE = 0
    if ($args[0] -eq 'keyvault') {
        $option = if ($args[1] -eq 'secret') { '--vault-name' } else { '--name' }
        if ($args[[array]::IndexOf($args, $option) + 1] -ne 'shared-kv-team24bc') { throw 'Incorrect shared Key Vault.' }
        if ($args[1] -eq 'show' -and $args[[array]::IndexOf($args, '--resource-group') + 1] -ne 'shared-rg-teambuilder24bc') { throw 'Incorrect Key Vault resource group.' }
    }
    if ($args[0] -eq 'appconfig' -and $args[[array]::IndexOf($args, '--name') + 1] -ne 'shared-config-teambuilder24bc') { throw 'Incorrect shared App Configuration.' }
    switch -Regex ($command) {
        '^account show ' { return '00000000-0000-0000-0000-000000000000' }
        '^provider show ' { return 'Registered' }
        '^cognitiveservices account show .*--query id' { return "/subscriptions/test/resourceGroups/$global:AiTestEnvironment-rg-teambuilder24bc/providers/Microsoft.CognitiveServices/accounts/$global:AiTestEnvironment-ai-teambuilder24bc" }
        '^cognitiveservices account show .*--query properties.endpoint' { return 'https://example.invalid/' }
        '^cognitiveservices account show ' { return '{"kind":"AIServices","sku":{"name":"S0"}}' }
        '^cognitiveservices account deployment show ' { return '{"properties":{"model":{"name":"Ministral-3B","version":"1"}},"sku":{"name":"GlobalStandard"}}' }
        '^cognitiveservices account keys list ' { return $global:AiTestKey }
        '^webapp identity show ' { return '11111111-1111-1111-1111-111111111111' }
        '^role assignment list ' { return '/existing/ai-user-assignment' }
        '^keyvault show ' { return 'https://test-vault.vault.azure.net/' }
        '^keyvault secret show ' {
            $name = $args[[array]::IndexOf($args, '--name') + 1]
            if (-not $global:AiTestSecrets.ContainsKey($name)) { $global:LASTEXITCODE = 1; return }
            return $global:AiTestSecrets[$name]
        }
        '^keyvault secret set ' {
            if ($global:AiTestDenySecretWrite) { $global:LASTEXITCODE = 1; return }
            $name = $args[[array]::IndexOf($args, '--name') + 1]
            $fileIndex = [array]::IndexOf($args, '--file')
            if ($fileIndex -lt 0 -or $args -contains '--value' -or $name -ne "$global:AiTestEnvironment-AIAdvisor-ApiKey" -or $args -notcontains '--tags' -or $args -notcontains "environment=$global:AiTestEnvironment") { throw 'API key must use --file, the environment prefix and environment tag.' }
            $global:AiTestSecrets[$name] = [System.IO.File]::ReadAllText($args[$fileIndex + 1])
            return
        }
        '^appconfig kv (show|set|set-keyvault) ' {
            $key = $args[[array]::IndexOf($args, '--key') + 1]
            $labelIndex = [array]::IndexOf($args, '--label')
            $label = if ($labelIndex -ge 0) { $args[$labelIndex + 1] } else { '' }
            if ($label -cne $global:AiTestEnvironment) { throw 'Advisor configuration must use the environment label.' }
            $identity = "$key|$label"
            if ($args[2] -eq 'show') {
                if ($global:AiTestSettings.ContainsKey($identity)) { return $global:AiTestSettings[$identity] }
                $global:LASTEXITCODE = 1
                return
            }
            $valueArgument = if ($args[2] -eq 'set-keyvault') { '--secret-identifier' } else { '--value' }
            $global:AiTestSettings[$identity] = $args[[array]::IndexOf($args, $valueArgument) + 1]
            return
        }
        default { throw "Unexpected Azure operation: $($args[0..2] -join ' ')" }
    }
}

try {
    & "$repoRoot/infrastructure/AiFoundry.ps1" -Environment dev
    $aiRoleLookup = @($global:AiTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'role assignment list' })
    if ($aiRoleLookup.Count -ne 1 -or
        $aiRoleLookup[0][[array]::IndexOf($aiRoleLookup[0], '--role') + 1] -ne 'Cognitive Services OpenAI User' -or
        $aiRoleLookup[0][[array]::IndexOf($aiRoleLookup[0], '--scope') + 1] -notmatch '/accounts/dev-ai-teambuilder24bc$' -or
        ($aiRoleLookup[0] -join ' ') -notmatch '11111111-1111-1111-1111-111111111111') {
        throw 'Web app managed identity did not receive account-scoped chat inference access.'
    }
    $expectedPrompt = "You are an expert Pok$([char]0x00E9)mon team-building advisor named Professor Oak. Help users build balanced, competitive teams by analyzing type coverage, synergy, and common threats. Keep responses concise and actionable."
    if ($global:AiTestSecrets['dev-AIAdvisor-ApiKey'] -cne $global:AiTestKey -or
        $global:AiTestSettings['AIAdvisor:ApiKey|dev'] -ne 'https://test-vault.vault.azure.net/secrets/dev-AIAdvisor-ApiKey' -or
        $global:AiTestSettings['AIAdvisor:Endpoint|dev'] -ne 'https://example.invalid/' -or
        $global:AiTestSettings['AIAdvisor:DeploymentName|dev'] -ne 'dev-model-teambuilder24bc' -or
        $global:AiTestSettings['AIAdvisor:SystemPrompt|dev'] -cne $expectedPrompt -or
        $global:AiTestSettings.ContainsKey('AIAdvisor:SystemPrompt|')) {
        throw 'AI key vault reference or labeled prompt was seeded incorrectly.'
    }
    if ($global:AiTestCommands | Where-Object { $_[0] -eq 'appconfig' -and $_ -contains $global:AiTestKey }) {
        throw 'A raw API key was sent to App Configuration.'
    }

    $global:AiTestCommands.Clear()
    & "$repoRoot/infrastructure/AiFoundry.ps1" -Environment dev
    if ($global:AiTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'keyvault secret set' }) {
        throw 'Unchanged API key created an unnecessary secret version.'
    }

    $global:AiTestKey = 'fake-rotated-foundry-key-for-tests'
    & "$repoRoot/infrastructure/AiFoundry.ps1" -Environment dev
    if ($global:AiTestSecrets['dev-AIAdvisor-ApiKey'] -cne $global:AiTestKey) { throw 'Rotated API key was not synchronized.' }

    foreach ($environment in @('test', 'prod')) {
        $global:AiTestEnvironment = $environment
        $global:AiTestKey = "fake-$environment-key"
        & "$repoRoot/infrastructure/AiFoundry.ps1" -Environment $environment
        if ($global:AiTestSecrets["$environment-AIAdvisor-ApiKey"] -cne $global:AiTestKey -or
            $global:AiTestSettings["AIAdvisor:ApiKey|$environment"] -ne "https://test-vault.vault.azure.net/secrets/$environment-AIAdvisor-ApiKey" -or
            $global:AiTestSettings["AIAdvisor:DeploymentName|$environment"] -ne "$environment-model-teambuilder24bc" -or
            $global:AiTestSettings["AIAdvisor:SystemPrompt|$environment"] -cne $expectedPrompt) { throw "Incorrect advisor configuration for $environment." }
    }
    if ($global:AiTestSecrets['dev-AIAdvisor-ApiKey'] -cne 'fake-rotated-foundry-key-for-tests' -or $global:AiTestSecrets['test-AIAdvisor-ApiKey'] -cne 'fake-test-key' -or $global:AiTestSettings['AIAdvisor:DeploymentName|dev'] -ne 'dev-model-teambuilder24bc' -or $global:AiTestSettings['AIAdvisor:DeploymentName|test'] -ne 'test-model-teambuilder24bc') { throw 'Other environments changed dev advisor values.' }
    $global:AiTestEnvironment = 'dev'
    $global:AiTestSecrets.Remove('dev-AIAdvisor-ApiKey')
    $global:AiTestDenySecretWrite = $true
    $global:AiTestCommands.Clear()
    $permissionFailure = $false
    try { & "$repoRoot/infrastructure/AiFoundry.ps1" -Environment dev }
    catch {
        if ($_.Exception.Message -notmatch 'Key Vault Secrets Officer') { throw }
        $permissionFailure = $true
    }
    if (-not $permissionFailure -or ($global:AiTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'appconfig kv set-keyvault' })) {
        throw 'Secret write permission failure did not stop reference provisioning.'
    }
}
finally {
    Remove-Item Function:az
    Remove-Variable AiTestCommands, AiTestSettings, AiTestSecrets, AiTestEnvironment, AiTestKey, AiTestDenySecretWrite -Scope Global
}

Write-Host 'Container deployment, AI prompt labels, Key Vault reference provisioning, API key rotation, and permission failure checks passed.'