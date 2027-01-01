$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$scriptPath = Join-Path $repoRoot 'infrastructure\ConnectionStrings.ps1'
$global:ConnectionTestSecrets = @{}
$global:ConnectionTestReferences = @{}
$global:ConnectionTestCommands = [System.Collections.Generic.List[object]]::new()
$global:ConnectionTestDenyWrite = $false
$global:ConnectionTestDenyReference = $false
$global:ConnectionTestEnvironment = 'dev'
$global:ConnectionTestInsights = 'InstrumentationKey=00000000-0000-0000-0000-000000000001'
function az {
	$command = $args -join ' '
	$global:ConnectionTestCommands.Add(@($args))
	$global:LASTEXITCODE = 0
	if ($args[0] -eq 'keyvault') {
		$option = if ($args[1] -eq 'secret') { '--vault-name' } else { '--name' }
		if ($args[[array]::IndexOf($args, $option) + 1] -ne 'shared-kv-team24bc') { throw 'Incorrect shared Key Vault.' }
		if ($args[1] -eq 'show' -and $args[[array]::IndexOf($args, '--resource-group') + 1] -ne 'shared-rg-teambuilder24bc') { throw 'Incorrect Key Vault resource group.' }
	}
	if ($args[0] -eq 'appconfig' -and $args[[array]::IndexOf($args, '--name') + 1] -ne 'shared-config-teambuilder24bc') { throw 'Incorrect shared App Configuration.' }
	switch -Regex ($command) {
		'^account show ' { return '00000000-0000-0000-0000-000000000000' }
		'^keyvault show ' { return 'https://test-vault.vault.azure.net/' }
		'^monitor app-insights component show ' { return $global:ConnectionTestInsights }
		'^keyvault secret show ' {
			$name = $args[[array]::IndexOf($args, '--name') + 1]
			if (-not $global:ConnectionTestSecrets.ContainsKey($name)) { $global:LASTEXITCODE = 1; return }
			return $global:ConnectionTestSecrets[$name]
		}
		'^keyvault secret set ' {
			if ($global:ConnectionTestDenyWrite) { $global:LASTEXITCODE = 1; return }
			$name = $args[[array]::IndexOf($args, '--name') + 1]
			$fileIndex = [array]::IndexOf($args, '--file')
			if ($fileIndex -lt 0 -or $args -contains '--value' -or $args -notcontains "environment=$global:ConnectionTestEnvironment" -or -not $name.StartsWith("$global:ConnectionTestEnvironment-") -or $args -notcontains '--tags') { throw 'Secret must use --file, the environment prefix, and environment tag.' }
			$global:ConnectionTestSecrets[$name] = [System.IO.File]::ReadAllText($args[$fileIndex + 1])
			return
		}
		'^appconfig kv set-keyvault ' {
			if ($global:ConnectionTestDenyReference) { $global:LASTEXITCODE = 1; return }
			$key = $args[[array]::IndexOf($args, '--key') + 1]
			$labelIndex = [array]::IndexOf($args, '--label')
			if ($labelIndex -lt 0 -or $labelIndex -eq $args.Count - 1 -or $args[$labelIndex + 1] -cne $global:ConnectionTestEnvironment) { throw 'App Configuration reference is missing its label.' }
			$label = $args[$labelIndex + 1]
			$global:ConnectionTestReferences["$label|$key"] = $args[[array]::IndexOf($args, '--secret-identifier') + 1]
			return
		}
		'^webapp config appsettings set ' {
			$file = ($args[[array]::IndexOf($args, '--settings') + 1]).TrimStart('@')
			$global:ConnectionTestAppSettings = Get-Content $file -Raw
			return
		}
		default { throw "Unexpected Azure operation: $($args[0..2] -join ' ')" }
	}
}
try {
	$password = 'test;"password''with=characters^&|<>%!'
	$global:ConnectionTestReferences['|ConnectionStrings:SqlConnectionString'] = 'existing-unlabeled-reference'
	& $scriptPath -Environment dev -SqlAdminPassword $password
	$sql = [System.Data.Common.DbConnectionStringBuilder]::new()
	$sql.set_ConnectionString($global:ConnectionTestSecrets['dev-Sql-ConnectionString'])
	if ($sql['Password'] -cne $password) { throw 'SQL password was not preserved.' }
	if ($sql['Database'] -cne 'TeamBuilder') { throw 'Unexpected SQL database.' }
	if ($sql['User ID'] -ne 'teambuilderadmin') { throw 'Unexpected SQL user.' }
	if ($sql['Server'] -ne 'tcp:dev-sql-teambuilder24bc.database.windows.net,1433') { throw 'Unexpected SQL server.' }
	if ($global:ConnectionTestSecrets['dev-ApplicationInsights-ConnectionString'] -ne $global:ConnectionTestInsights -or
		$global:ConnectionTestReferences['dev|ApplicationInsights:ConnectionString'] -ne 'https://test-vault.vault.azure.net/secrets/dev-ApplicationInsights-ConnectionString' -or
		$global:ConnectionTestReferences['dev|ConnectionStrings:SqlConnectionString'] -ne 'https://test-vault.vault.azure.net/secrets/dev-Sql-ConnectionString' -or
		$global:ConnectionTestReferences['|ConnectionStrings:SqlConnectionString'] -ne 'existing-unlabeled-reference') {
		throw 'The connection strings were not stored as the expected labeled Key Vault references or an existing unlabeled reference changed.'
	}
	$appSettings = @($global:ConnectionTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'webapp config appsettings' })
	if ($appSettings.Count -ne 1 -or ($appSettings[0] -join ' ') -match '\(' -or $global:ConnectionTestAppSettings -notmatch 'APPLICATIONINSIGHTS_CONNECTION_STRING' -or $global:ConnectionTestAppSettings -notmatch [regex]::Escape('@Microsoft.KeyVault(SecretUri=https://test-vault.vault.azure.net/secrets/dev-ApplicationInsights-ConnectionString)')) {
		throw 'App Service did not receive a Key Vault reference.'
	}
	if ($global:ConnectionTestCommands | Where-Object { $_[0] -eq 'appconfig' -and ($_ -contains $password -or $_ -contains $global:ConnectionTestInsights) }) {
		throw 'App Configuration received a raw connection string.'
	}
	$global:ConnectionTestCommands.Clear()
	& $scriptPath -Environment dev -SqlAdminPassword $password
	if ($global:ConnectionTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'keyvault secret set' }) { throw 'Unchanged secrets created unnecessary versions.' }
	$global:ConnectionTestInsights = 'InstrumentationKey=00000000-0000-0000-0000-000000000002'
	& $scriptPath -Environment dev -SqlAdminPassword 'rotated'
	if ($global:ConnectionTestSecrets['dev-ApplicationInsights-ConnectionString'] -ne $global:ConnectionTestInsights) { throw 'Rotated telemetry value was not updated.' }
	$sql.set_ConnectionString($global:ConnectionTestSecrets['dev-Sql-ConnectionString'])
	if ($sql['Password'] -ne 'rotated') { throw 'Rotated SQL value was not updated.' }
	foreach ($environment in @('test', 'prod')) {
		$global:ConnectionTestCommands.Clear()
		$global:ConnectionTestEnvironment = $environment
		$global:ConnectionTestInsights = "InstrumentationKey=$environment"
		& $scriptPath -Environment $environment -SqlAdminPassword $password
		$sql.set_ConnectionString($global:ConnectionTestSecrets["$environment-Sql-ConnectionString"])
		if ($sql['Database'] -cne 'TeamBuilder' -or $sql['Server'] -cne "tcp:$environment-sql-teambuilder24bc.database.windows.net,1433") {
			throw "Unexpected SQL target for '$environment'."
		}
		$references = @($global:ConnectionTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'appconfig kv set-keyvault' })
		if ($references.Count -ne 2 -or
			$global:ConnectionTestReferences["$environment|ApplicationInsights:ConnectionString"] -ne "https://test-vault.vault.azure.net/secrets/$environment-ApplicationInsights-ConnectionString" -or
			$global:ConnectionTestSecrets["$environment-ApplicationInsights-ConnectionString"] -ne $global:ConnectionTestInsights -or
			$global:ConnectionTestReferences["$environment|ConnectionStrings:SqlConnectionString"] -ne "https://test-vault.vault.azure.net/secrets/$environment-Sql-ConnectionString") {
			throw "Both connection string references must use the '$environment' label."
		}
	}
	$sql.set_ConnectionString($global:ConnectionTestSecrets['dev-Sql-ConnectionString'])
	if ($sql['Password'] -ne 'rotated' -or $global:ConnectionTestSecrets['dev-ApplicationInsights-ConnectionString'] -ne 'InstrumentationKey=00000000-0000-0000-0000-000000000002' -or $global:ConnectionTestReferences['|ConnectionStrings:SqlConnectionString'] -ne 'existing-unlabeled-reference') { throw 'Other environments changed dev or unlabeled values.' }
	$global:ConnectionTestEnvironment = 'dev'
	$global:ConnectionTestSecrets.Clear()
	$global:ConnectionTestReferences.Clear()
	$global:ConnectionTestDenyWrite = $true
	$failed = $false
	try { & $scriptPath -Environment dev -SqlAdminPassword $password } catch { if ($_.Exception.Message -notmatch 'Key Vault Secrets Officer') { throw }; $failed = $true }
	if (-not $failed -or $global:ConnectionTestReferences.Count -ne 0) { throw 'Secret write failure did not prevent reference publishing.' }
	$failed = $false
	try { & $scriptPath -Environment dev -SqlAdminPassword '' } catch { if ($_.Exception.Message -notmatch 'sqlAdminPassword') { throw }; $failed = $true }
	if (-not $failed) { throw 'Missing SQL password was accepted.' }
	$global:ConnectionTestDenyWrite = $false
	$global:ConnectionTestDenyReference = $true
	$global:ConnectionTestEnvironment = 'test'
	$global:ConnectionTestCommands.Clear()
	$failed = $false
	try { & $scriptPath -Environment test -SqlAdminPassword $password } catch { if ($_.Exception.Message -notmatch "label 'test'") { throw }; $failed = $true }
	if (-not $failed -or ($global:ConnectionTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'webapp config appsettings' })) {
		throw 'Reference publishing failure did not stop App Service configuration.'
	}
	Write-Host 'Connection string provisioning tests passed.'
}
finally {
	Remove-Item Function:az
	Remove-Variable ConnectionTestSecrets, ConnectionTestReferences, ConnectionTestCommands, ConnectionTestDenyWrite, ConnectionTestDenyReference, ConnectionTestInsights, ConnectionTestEnvironment -Scope Global
}
