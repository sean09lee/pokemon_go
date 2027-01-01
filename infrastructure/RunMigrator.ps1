[CmdletBinding()]
param(
	[Parameter(Mandatory)]
	[ValidateSet('dev', 'test', 'prod')]
	[string]$Environment,

	[Parameter(Mandatory)]
	[ValidateSet('Reset', 'Apply')]
	[string]$Action
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"

if ($Action -eq 'Reset' -and $Environment -eq 'prod') {
	throw 'Database reset is not permitted in production.'
}

$names = Get-InfraNames -Environment $Environment
$connectionString = az appconfig credential list --name $names.AppConfig --resource-group $names.PlanResourceGroup --query "[?name=='Primary'].connectionString" -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($connectionString)) {
	throw "Failed to resolve App Configuration credentials for '$($names.AppConfig)'."
}
if ($env:TF_BUILD -eq 'True') { Write-Host "##vso[task.setsecret]$connectionString" }

$previousConnection = $env:ConnectionStrings__AppConfiguration
$previousLabel = $env:ConnectionStrings__Label
try {
	$env:ConnectionStrings__AppConfiguration = $connectionString
	$env:ConnectionStrings__Label = $Environment
	$project = Join-Path (Split-Path $PSScriptRoot -Parent) 'TeamBuilder.Migrator\TeamBuilder.Migrator.csproj'
	if ($Action -eq 'Reset') {
		dotnet run --project $project --configuration Release --no-launch-profile -- --reset $Environment $names.SqlServer $names.SqlDatabase
	}
	else {
		dotnet run --project $project --configuration Release --no-launch-profile -- --apply $Environment $names.SqlServer $names.SqlDatabase
	}
	if ($LASTEXITCODE -ne 0) { throw "Database $Action failed for environment '$Environment'." }
}
finally {
	$env:ConnectionStrings__AppConfiguration = $previousConnection
	$env:ConnectionStrings__Label = $previousLabel
	$connectionString = $null
}
