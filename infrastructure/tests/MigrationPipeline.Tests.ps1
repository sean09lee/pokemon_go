$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$scriptPath = Join-Path $repoRoot 'infrastructure\RunMigrator.ps1'
$global:MigrationCommands = [System.Collections.Generic.List[object]]::new()
$global:MigrationFailure = $false
$global:ExpectedMigrationEnvironment = 'dev'
function az {
	$global:MigrationCommands.Add(@('az') + @($args))
	$global:LASTEXITCODE = 0
	if (($args -join ' ') -match '^account show ') { return '00000000-0000-0000-0000-000000000000' }
	if (($args -join ' ') -match '^appconfig credential list ') {
        if ($args[[array]::IndexOf($args, '--name') + 1] -ne 'shared-config-teambuilder24bc' -or $args[[array]::IndexOf($args, '--resource-group') + 1] -ne 'shared-rg-teambuilder24bc') { throw 'Migrator did not use the shared App Configuration.' }
        return 'synthetic-appconfig-connection'
    }
	throw 'Unexpected Azure command.'
}
function dotnet {
	$global:MigrationCommands.Add(@('dotnet') + @($args))
	if ($env:ConnectionStrings__AppConfiguration -ne 'synthetic-appconfig-connection' -or $env:ConnectionStrings__Label -ne $global:ExpectedMigrationEnvironment) {
		throw 'Migrator did not receive the selected environment configuration.'
	}
	$global:LASTEXITCODE = if ($global:MigrationFailure) { 1 } else { 0 }
}
$oldConnection = $env:ConnectionStrings__AppConfiguration
$oldLabel = $env:ConnectionStrings__Label
try {
	$env:ConnectionStrings__AppConfiguration = 'prior-value'
	$env:ConnectionStrings__Label = 'prior-label'
	& $scriptPath -Environment dev -Action Reset
	$call = @($global:MigrationCommands | Where-Object { $_[0] -eq 'dotnet' })
	if ($call.Count -ne 1 -or ($call[0] -join ' ') -notmatch '--reset dev dev-sql-teambuilder24bc TeamBuilder$') {
		throw 'Reset did not identify the selected environment and exact database.'
	}
	if ($env:ConnectionStrings__AppConfiguration -ne 'prior-value' -or $env:ConnectionStrings__Label -ne 'prior-label') {
		throw 'Migrator did not restore the caller environment.'
	}
	$global:MigrationCommands.Clear()
	& $scriptPath -Environment dev -Action Apply
	$call = @($global:MigrationCommands | Where-Object { $_[0] -eq 'dotnet' })
	if ($call.Count -ne 1 -or ($call[0] -join ' ') -notmatch '--apply dev dev-sql-teambuilder24bc TeamBuilder$') {
		throw 'Migration did not identify the selected environment and exact database.'
	}
	$global:MigrationCommands.Clear()
	$failed = $false
	try { & $scriptPath -Environment prod -Action Reset } catch { if ($_.Exception.Message -notmatch 'not permitted') { throw }; $failed = $true }
	if (-not $failed -or $global:MigrationCommands.Count -ne 0) { throw 'Production reset was not rejected before external commands.' }
	$global:ExpectedMigrationEnvironment = 'prod'
	& $scriptPath -Environment prod -Action Apply
	$call = @($global:MigrationCommands | Where-Object { $_[0] -eq 'dotnet' })
	if ($call.Count -ne 1 -or ($call[0] -join ' ') -notmatch '--apply prod prod-sql-teambuilder24bc TeamBuilder$') {
		throw 'Production apply did not identify the selected database.'
	}
	$global:ExpectedMigrationEnvironment = 'dev'
	$global:MigrationFailure = $true
	$failed = $false
	try { & $scriptPath -Environment dev -Action Apply } catch { if ($_.Exception.Message -notmatch 'Apply failed') { throw }; $failed = $true }
	if (-not $failed) { throw 'Migrator failure was not propagated.' }
	if ($env:ConnectionStrings__AppConfiguration -ne 'prior-value' -or $env:ConnectionStrings__Label -ne 'prior-label') {
		throw 'Migrator did not restore the caller environment after failure.'
	}

	$combined = Get-Content (Join-Path $repoRoot '.pipelines\teambuilder.pipeline.yaml') -Raw
	$standalone = Get-Content (Join-Path $repoRoot '.pipelines\migration.pipeline.yaml') -Raw
	$template = Get-Content (Join-Path $repoRoot '.pipelines\templates\migration-jobs.yaml') -Raw
	foreach ($yaml in @($combined, $standalone)) {
		if ($yaml -notmatch 'templates/migration-jobs.yaml' -or $yaml -notmatch '(?s)name: reset.*?type: boolean.*?default: false') {
			throw 'Pipeline does not use shared migration jobs with reset disabled by default.'
		}
	}
	if ($combined -notmatch '(?s)stage: Migration.*?dependsOn: Build.*?stage: Release.*?dependsOn: Build') {
		throw 'Migration and release must independently follow the build.'
	}
	if ($template -notmatch '(?s)job: ApproveMigration.*?pool: server.*?ManualValidation@1.*?onTimeout: ''reject''.*?deployment: MigrateDatabase.*?dependsOn: ApproveMigration.*?if eq\(parameters.reset, true\).*?-Action Reset.*?-Action Apply') {
		throw 'Migration approval, conditional reset, or execution ordering is missing.'
	}
	Write-Host 'Migration pipeline checks passed.'
}
finally {
	$env:ConnectionStrings__AppConfiguration = $oldConnection
	$env:ConnectionStrings__Label = $oldLabel
	Remove-Item Function:az, Function:dotnet
	Remove-Variable MigrationCommands, MigrationFailure, ExpectedMigrationEnvironment -Scope Global
}
