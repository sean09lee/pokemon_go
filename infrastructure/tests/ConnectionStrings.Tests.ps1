$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$scriptPath = Join-Path $repoRoot 'infrastructure\ConnectionStrings.ps1'
$global:ConnectionTestSecrets = @{}
$global:ConnectionTestReferences = @{}
$global:ConnectionTestCommands = [System.Collections.Generic.List[object]]::new()
$global:ConnectionTestDenyWrite = $false
$global:ConnectionTestInsights = 'InstrumentationKey=00000000-0000-0000-0000-000000000001'
function az {
	$command = $args -join ' '
	$global:ConnectionTestCommands.Add(@($args))
	$global:LASTEXITCODE = 0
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
			$global:ConnectionTestSecrets[$name] = $args[[array]::IndexOf($args, '--value') + 1]
			return
		}
		'^appconfig kv set-keyvault ' {
			$key = $args[[array]::IndexOf($args, '--key') + 1]
			$global:ConnectionTestReferences[$key] = $args[[array]::IndexOf($args, '--secret-identifier') + 1]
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
	$password = 'test;"password''with=characters'
	& $scriptPath -Environment dev -SqlAdminPassword $password
	$sql = [System.Data.Common.DbConnectionStringBuilder]::new()
	$sql.set_ConnectionString($global:ConnectionTestSecrets['Sql-ConnectionString'])
	if ($sql['Password'] -cne $password) { throw 'SQL password was not preserved.' }
	if ($sql['Database'] -ne 'dev-db-teambuilder24bc') { throw 'Unexpected SQL database.' }
	if ($sql['User ID'] -ne 'teambuilderadmin') { throw 'Unexpected SQL user.' }
	if ($sql['Server'] -ne 'tcp:dev-sql-teambuilder24bc.database.windows.net,1433') { throw 'Unexpected SQL server.' }
	if ($global:ConnectionTestSecrets['ApplicationInsights-ConnectionString'] -ne $global:ConnectionTestInsights -or
		$global:ConnectionTestReferences['ApplicationInsights:ConnectionString'] -ne 'https://test-vault.vault.azure.net/secrets/ApplicationInsights-ConnectionString' -or
		$global:ConnectionTestReferences['ConnectionStrings:SqlConnectionString'] -ne 'https://test-vault.vault.azure.net/secrets/Sql-ConnectionString') {
		throw 'The connection strings were not stored as the expected Key Vault references.'
	}
	$appSettings = @($global:ConnectionTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'webapp config appsettings' })
	if ($appSettings.Count -ne 1 -or ($appSettings[0] -join ' ') -match '\(' -or $global:ConnectionTestAppSettings -notmatch 'APPLICATIONINSIGHTS_CONNECTION_STRING' -or $global:ConnectionTestAppSettings -notmatch [regex]::Escape('@Microsoft.KeyVault(SecretUri=https://test-vault.vault.azure.net/secrets/ApplicationInsights-ConnectionString)')) {
		throw 'App Service did not receive a Key Vault reference.'
	}
	if ($global:ConnectionTestCommands | Where-Object { $_[0] -eq 'appconfig' -and ($_ -contains '--label' -or $_ -contains $password -or $_ -contains $global:ConnectionTestInsights) }) {
		throw 'App Configuration received a label or a raw connection string.'
	}
	$global:ConnectionTestCommands.Clear()
	& $scriptPath -Environment dev -SqlAdminPassword $password
	if ($global:ConnectionTestCommands | Where-Object { ($_[0..2] -join ' ') -eq 'keyvault secret set' }) { throw 'Unchanged secrets created unnecessary versions.' }
	$global:ConnectionTestInsights = 'InstrumentationKey=00000000-0000-0000-0000-000000000002'
	& $scriptPath -Environment dev -SqlAdminPassword 'rotated'
	if ($global:ConnectionTestSecrets['ApplicationInsights-ConnectionString'] -ne $global:ConnectionTestInsights) { throw 'Rotated telemetry value was not updated.' }
	$sql.set_ConnectionString($global:ConnectionTestSecrets['Sql-ConnectionString'])
	if ($sql['Password'] -ne 'rotated') { throw 'Rotated SQL value was not updated.' }
	$global:ConnectionTestSecrets.Clear()
	$global:ConnectionTestReferences.Clear()
	$global:ConnectionTestDenyWrite = $true
	$failed = $false
	try { & $scriptPath -Environment dev -SqlAdminPassword $password } catch { if ($_.Exception.Message -notmatch 'Key Vault Secrets Officer') { throw }; $failed = $true }
	if (-not $failed -or $global:ConnectionTestReferences.Count -ne 0) { throw 'Secret write failure did not prevent reference publishing.' }
	$failed = $false
	try { & $scriptPath -Environment dev -SqlAdminPassword '' } catch { if ($_.Exception.Message -notmatch 'sqlAdminPassword') { throw }; $failed = $true }
	if (-not $failed) { throw 'Missing SQL password was accepted.' }
	Write-Host 'Connection string provisioning tests passed.'
}
finally {
	Remove-Item Function:az
	Remove-Variable ConnectionTestSecrets, ConnectionTestReferences, ConnectionTestCommands, ConnectionTestDenyWrite, ConnectionTestInsights -Scope Global
}
