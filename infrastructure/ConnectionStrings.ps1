# Publishes connection strings as Key Vault secrets and App Configuration references.
[CmdletBinding()]
param(
	[Parameter(Mandatory)]
	[ValidateSet('dev', 'test', 'prod')]
	[string]$Environment,

	[string]$SqlAdminPassword = $env:SQL_ADMIN_PASSWORD
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"

if ([string]::IsNullOrWhiteSpace($SqlAdminPassword) -or $SqlAdminPassword -match '^\$\([^)]+\)$') {
	throw 'Set the sqlAdminPassword secret pipeline variable to the existing SQL administrator password.'
}

$names = Get-InfraNames -Environment $Environment
$label = $Environment.ToLowerInvariant()
$vaultUri = az keyvault show --name $names.KeyVault --resource-group $names.PlanResourceGroup --query properties.vaultUri -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($vaultUri)) { throw 'Failed to resolve the Key Vault URI.' }

$insightsConnection = az monitor app-insights component show --app $names.AppInsights --resource-group $names.ResourceGroup --query connectionString -o tsv
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($insightsConnection)) { throw 'Failed to resolve the Application Insights connection string.' }

$sql = [System.Data.Common.DbConnectionStringBuilder]::new()
$sql['Server'] = "tcp:$($names.SqlServer).database.windows.net,1433"
$sql['Database'] = $names.SqlDatabase
$sql['User ID'] = $names.SqlAdminUser
$sql['Password'] = $SqlAdminPassword
$sql['Encrypt'] = 'True'
$sql['TrustServerCertificate'] = 'False'
$sql['Connection Timeout'] = '30'
$sqlConnection = $sql.get_ConnectionString()

if ($env:TF_BUILD -eq 'True') {
	Write-Host "##vso[task.setsecret]$SqlAdminPassword"
	Write-Host "##vso[task.setsecret]$insightsConnection"
	Write-Host "##vso[task.setsecret]$sqlConnection"
}

try {
	$settings = @(
		@{ Key = 'ApplicationInsights:ConnectionString'; Secret = "$label-ApplicationInsights-ConnectionString"; Value = $insightsConnection },
		@{ Key = 'ConnectionStrings:SqlConnectionString'; Secret = "$label-Sql-ConnectionString"; Value = $sqlConnection }
	)
	foreach ($setting in $settings) {
		$current = az keyvault secret show --vault-name $names.KeyVault --name $setting.Secret --query value -o tsv 2>$null
		if ($LASTEXITCODE -ne 0 -or $current -cne $setting.Value) {
			# Passed as a file so that cmd.exe (az.cmd) cannot alter the password or connection string.
			$secretFile = Join-Path ([System.IO.Path]::GetTempPath()) "secret-$([guid]::NewGuid())"
			try {
				[System.IO.File]::WriteAllText($secretFile, $setting.Value)
				az keyvault secret set --vault-name $names.KeyVault --name $setting.Secret --file $secretFile --tags "environment=$label" --output none 2>$null
			}
			finally { Remove-Item -LiteralPath $secretFile -Force -ErrorAction SilentlyContinue }
			if ($LASTEXITCODE -ne 0) { throw "Failed to store secret '$($setting.Secret)'. Check the deployment identity's Key Vault Secrets Officer permission." }
		}
		$secretUri = "$($vaultUri.TrimEnd('/'))/secrets/$($setting.Secret)"
		az appconfig kv set-keyvault --name $names.AppConfig --key $setting.Key --label $label --secret-identifier $secretUri --auth-mode key --yes --output none
		if ($LASTEXITCODE -ne 0) { throw "Failed to configure App Configuration reference '$($setting.Key)' with label '$label'." }
		Write-Host "Configured App Configuration reference '$($setting.Key)' with label '$label'."
	}

	# A settings file keeps the parentheses out of the command line; az.cmd on Windows agents passes it through cmd.exe, which mis-parses them.
	$insightsSecretUri = "$($vaultUri.TrimEnd('/'))/secrets/$label-ApplicationInsights-ConnectionString"
	$appSettingsFile = Join-Path ([System.IO.Path]::GetTempPath()) "appsettings-$([guid]::NewGuid()).json"
	@(@{ name = 'APPLICATIONINSIGHTS_CONNECTION_STRING'; value = "@Microsoft.KeyVault(SecretUri=$insightsSecretUri)"; slotSetting = $false }) |
		ConvertTo-Json -AsArray | Set-Content -Path $appSettingsFile -Encoding utf8
	az webapp config appsettings set --name $names.WebApp --resource-group $names.ResourceGroup --settings "@$appSettingsFile" --output none
	if ($LASTEXITCODE -ne 0) { throw 'Failed to configure the web app Application Insights Key Vault reference.' }
}
finally {
	if ($appSettingsFile) { Remove-Item -Path $appSettingsFile -Force -ErrorAction SilentlyContinue }
	$SqlAdminPassword = $null
	$sqlConnection = $null
	$insightsConnection = $null
	$current = $null
	$settings = $null
	$sql = $null
}
