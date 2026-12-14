$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'LocalSqlAdmin.ps1'
$global:LocalSqlTestInput = $null
$global:LocalSqlTestArguments = $null
$global:LocalSqlTestExitCode = 0
$global:LocalSqlSecretInput = $null
$global:LocalSqlSecretArguments = $null
$global:LocalSqlSecretExitCode = 0
$global:LocalSqlAuthArguments = $null
$global:LocalSqlAuthPassword = $null
$global:LocalSqlAuthIni = $null
$global:LocalSqlAuthExitCode = 0

function dotnet {
	begin { $global:LocalSqlSecretArguments = @($args) }
	process { $global:LocalSqlSecretInput = $_ }
	end { $global:LASTEXITCODE = $global:LocalSqlSecretExitCode }
}

function sqlcmd {
	begin {
		$isAuth = $args -contains '-U'
		if ($isAuth) {
			$global:LocalSqlAuthArguments = @($args)
			$global:LocalSqlAuthPassword = $env:SQLCMDPASSWORD
			$global:LocalSqlAuthIni = $env:SQLCMDINI
		} else { $global:LocalSqlTestArguments = @($args) }
	}
	process { if (-not $isAuth) { $global:LocalSqlTestInput = $_ } }
	end { $global:LASTEXITCODE = if ($isAuth) { $global:LocalSqlAuthExitCode } else { $global:LocalSqlTestExitCode } }
}

try {
	$password = ConvertTo-SecureString 'sample''$(variable)*password' -AsPlainText -Force
	& $scriptPath -Server 'localhost\SQLEXPRESS' -Password $password
	if ($global:LocalSqlTestInput -notmatch [regex]::Escape("PASSWORD = N'sample''`$(variable)*password'")) {
		throw 'Password was not correctly escaped in the SQL input.'
	}
	if ($global:LocalSqlTestArguments -contains "sample'`$(variable)*password" -or
		$global:LocalSqlTestArguments -notcontains '-x' -or $global:LocalSqlTestArguments -notcontains '-X' -or
		$global:LocalSqlTestArguments -notcontains '-E' -or $global:LocalSqlTestArguments -notcontains '-b') {
		throw 'sqlcmd arguments are unsafe or incomplete.'
	}
	foreach ($expected in @('IsIntegratedSecurityOnly', 'SUSER_ID', 'BEGIN TRANSACTION', 'ROLLBACK TRANSACTION', 'ALTER SERVER ROLE [sysadmin] ADD MEMBER [teambuilderadmin]', 'sys.sql_logins', 'ALTER LOGIN [teambuilderadmin] WITH PASSWORD')) {
		if (-not $global:LocalSqlTestInput.Contains($expected)) { throw "SQL input is missing '$expected'." }
	}
	if ($global:LocalSqlTestInput -notmatch [regex]::Escape("ALTER LOGIN [teambuilderadmin] WITH PASSWORD = N'sample''`$(variable)*password'")) {
		throw 'Existing-login password was not correctly escaped.'
	}

	$failed = $false
	try { & $scriptPath -Server 'remote.example.com' -Password $password } catch { $failed = $true }
	if (-not $failed) { throw 'A remote server was accepted.' }

	$global:LocalSqlTestInput = $null
	$failed = $false
	try { & $scriptPath -Password (ConvertTo-SecureString "bad`npassword" -AsPlainText -Force) } catch { $failed = $true }
	if (-not $failed -or $null -ne $global:LocalSqlTestInput) { throw 'A password containing a newline was accepted.' }

	$global:LocalSqlTestExitCode = 1
	$failed = $false
	try { & $scriptPath -Password $password } catch { $failed = $_.Exception.Message -match 'Failed to provision' }
	if (-not $failed) { throw 'A sqlcmd failure was not reported.' }

	$global:LocalSqlTestExitCode = 0
	$global:LocalSqlTestInput = $null
	& $scriptPath -ConfigureConnectionOnly -User 'local-user' -Password $password
	if ($null -ne $global:LocalSqlTestInput) { throw 'Existing-login setup invoked sqlcmd.' }
	$settings = $global:LocalSqlSecretInput | ConvertFrom-Json
	$connection = [System.Data.Common.DbConnectionStringBuilder]::new()
	$connection.set_ConnectionString($settings.ConnectionStrings.LocalSqlConnectionString)
	if ($connection['Server'] -ne '.\SQLEXPRESS' -or $connection['Database'] -ne 'TeamBuilder' -or
		$connection['User ID'] -ne 'local-user' -or $connection['Password'] -cne 'sample''$(variable)*password' -or
		$connection['Encrypt'] -ne 'True' -or $connection['TrustServerCertificate'] -ne 'True') {
		throw 'The saved SQL connection is incorrect.'
	}
	if (($global:LocalSqlSecretArguments[0..1] -join ' ') -ne 'user-secrets set' -or
		$global:LocalSqlSecretArguments -notcontains '--project' -or
		($global:LocalSqlSecretArguments -join ' ').Contains('sample''$(variable)*password')) {
		throw 'The User Secrets command was incorrect or included the password in its arguments.'
	}

	$global:LocalSqlTestInput = $null
	& $scriptPath -Password $password
	if ($null -eq $global:LocalSqlTestInput) { throw 'Default setup did not provision the login.' }
	if ($global:LocalSqlTestArguments -notcontains '.\SQLEXPRESS' -or $global:LocalSqlAuthArguments -notcontains '.\SQLEXPRESS' -or
		$global:LocalSqlAuthArguments -contains "sample'`$(variable)*password" -or $global:LocalSqlAuthPassword -cne "sample'`$(variable)*password") {
		throw 'Default SQL Express authentication was incorrect or exposed the password in arguments.'
	}
	$settings = $global:LocalSqlSecretInput | ConvertFrom-Json
	$connection.set_ConnectionString($settings.ConnectionStrings.LocalSqlConnectionString)
	if ($connection['User ID'] -ne 'teambuilderadmin' -or $connection['Server'] -ne '.\SQLEXPRESS') {
		throw 'Create-and-save did not save the created SQL login.'
	}

	$global:LocalSqlSecretInput = $null
	$global:LocalSqlTestInput = $null
	$failed = $false
	try { & $scriptPath -SaveConnection -Server 'localhost' -Password $password } catch { $failed = $_.Exception.Message -match 'SQLEXPRESS' }
	if (-not $failed -or $null -ne $global:LocalSqlTestInput -or $null -ne $global:LocalSqlSecretInput) { throw 'An unsupported instance was accepted.' }

	$originalSqlcmdPassword = [Environment]::GetEnvironmentVariable('SQLCMDPASSWORD', 'Process')
	$originalSqlcmdIni = [Environment]::GetEnvironmentVariable('SQLCMDINI', 'Process')
	try {
		[Environment]::SetEnvironmentVariable('SQLCMDPASSWORD', 'previous-value', 'Process')
		[Environment]::SetEnvironmentVariable('SQLCMDINI', 'previous-startup-script', 'Process')
		$global:LocalSqlAuthExitCode = 1
		$global:LocalSqlSecretInput = $null
		$failed = $false
		try { & $scriptPath -Password $password } catch { $failed = $_.Exception.Message -match 'SQL authentication failed' }
		if (-not $failed -or $null -ne $global:LocalSqlSecretInput -or $env:SQLCMDPASSWORD -ne 'previous-value' -or
			$env:SQLCMDINI -ne 'previous-startup-script' -or -not [string]::IsNullOrEmpty($global:LocalSqlAuthIni)) {
			throw 'Authentication failure did not stop saving or restore the environment.'
		}
	} finally {
		[Environment]::SetEnvironmentVariable('SQLCMDPASSWORD', $originalSqlcmdPassword, 'Process')
		[Environment]::SetEnvironmentVariable('SQLCMDINI', $originalSqlcmdIni, 'Process')
		$global:LocalSqlAuthExitCode = 0
	}

	$global:LocalSqlSecretExitCode = 1
	$failed = $false
	try { & $scriptPath -SaveConnection -Password $password } catch { $failed = $_.Exception.Message -match 'ConfigureConnectionOnly' }
	if (-not $failed) { throw 'A User Secrets failure did not report how to recover.' }
	Write-Host 'Local SQL admin script tests passed.'
}
finally {
	Remove-Item Function:sqlcmd, Function:dotnet
	Remove-Variable LocalSqlTestInput, LocalSqlTestArguments, LocalSqlTestExitCode, LocalSqlSecretInput, LocalSqlSecretArguments, LocalSqlSecretExitCode, LocalSqlAuthArguments, LocalSqlAuthPassword, LocalSqlAuthIni, LocalSqlAuthExitCode -Scope Global
}
