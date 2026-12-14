# Sets up the local SQL Express login and stores its connection in User Secrets.
[CmdletBinding()]
param(
	[ValidatePattern('^(localhost|\.|\(local\))(\\[A-Za-z0-9_]+)?$')]
	[string]$Server = '.\SQLEXPRESS',

	[Security.SecureString]$Password,

	[switch]$SaveConnection,

	[switch]$ConfigureConnectionOnly,

	[string]$User = 'teambuilderadmin'
)

$ErrorActionPreference = 'Stop'

if ($SaveConnection -and $ConfigureConnectionOnly) {
	throw 'Specify either -SaveConnection or -ConfigureConnectionOnly, not both.'
}
if (-not $ConfigureConnectionOnly -and $User -ne 'teambuilderadmin') {
	throw 'A different -User is supported only with -ConfigureConnectionOnly.'
}
if ($Server -notin @('.\SQLEXPRESS', 'localhost\SQLEXPRESS', '(local)\SQLEXPRESS')) {
	throw 'The local application connection requires the local SQLEXPRESS instance.'
}
if ([string]::IsNullOrWhiteSpace($User)) { throw 'The SQL login cannot be empty.' }
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw 'The .NET SDK is required to save User Secrets.' }
$project = Join-Path (Split-Path $PSScriptRoot -Parent) 'TeamBuilder.Migrator\TeamBuilder.Migrator.csproj'
if (-not (Test-Path -LiteralPath $project -PathType Leaf)) { throw "The migrator project was not found at '$project'." }
if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) {
	throw 'sqlcmd is required. Install the SQL Server command-line tools and try again.'
}

if ($null -eq $Password) {
	$Password = Read-Host "Password for $User" -AsSecureString
}

$pointer = [IntPtr]::Zero
try {
	$pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password)
	$plainPassword = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
	if ([string]::IsNullOrWhiteSpace($plainPassword) -or $plainPassword -match '[\x00-\x1f\x7f]') {
		throw 'The password must not be empty or contain control characters.'
	}

	if (-not $ConfigureConnectionOnly) {
		$escapedPassword = $plainPassword.Replace("'", "''")
		$query = @"
SET NOCOUNT ON;
SET XACT_ABORT ON;
IF SERVERPROPERTY('IsIntegratedSecurityOnly') = 1
	THROW 50000, 'SQL Server is configured for Windows authentication only. Enable mixed-mode authentication first.', 1;
IF SUSER_ID(N'teambuilderadmin') IS NULL
BEGIN
	BEGIN TRY
		BEGIN TRANSACTION;
		CREATE LOGIN [teambuilderadmin] WITH PASSWORD = N'$escapedPassword';
		ALTER SERVER ROLE [sysadmin] ADD MEMBER [teambuilderadmin];
		COMMIT TRANSACTION;
		PRINT 'Created teambuilderadmin as a SQL Server sysadmin.';
	END TRY
	BEGIN CATCH
		IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
		THROW;
	END CATCH;
END
ELSE
BEGIN
	IF NOT EXISTS (SELECT 1 FROM sys.sql_logins WHERE name = N'teambuilderadmin')
		THROW 50000, 'The existing teambuilderadmin principal is not a SQL login. No password was changed.', 1;
	ALTER LOGIN [teambuilderadmin] WITH PASSWORD = N'$escapedPassword';
	PRINT 'Updated the existing teambuilderadmin password; its permissions were not changed.';
END
GO
"@
		$query | & sqlcmd -S $Server -d master -E -b -r1 -x -X
		if ($LASTEXITCODE -ne 0) {
			throw 'Failed to provision the local SQL Server login. See the sqlcmd error above.'
		}
	}

	$previousSqlcmdPassword = [Environment]::GetEnvironmentVariable('SQLCMDPASSWORD', 'Process')
	$previousSqlcmdIni = [Environment]::GetEnvironmentVariable('SQLCMDINI', 'Process')
	try {
		[Environment]::SetEnvironmentVariable('SQLCMDPASSWORD', $plainPassword, 'Process')
		[Environment]::SetEnvironmentVariable('SQLCMDINI', $null, 'Process')
		& sqlcmd -S $Server -d master -U $User -b -r1 -x -N -C -Q 'SET NOCOUNT ON; SELECT 1;' | Out-Null
		if ($LASTEXITCODE -ne 0) {
			throw 'SQL authentication failed. Check the login password, mixed-mode authentication, and login status; the saved connection was not changed.'
		}
	}
	finally {
		[Environment]::SetEnvironmentVariable('SQLCMDPASSWORD', $previousSqlcmdPassword, 'Process')
		[Environment]::SetEnvironmentVariable('SQLCMDINI', $previousSqlcmdIni, 'Process')
	}

	$connection = [System.Data.Common.DbConnectionStringBuilder]::new()
	$connection['Server'] = $Server
	$connection['Database'] = 'TeamBuilder'
	$connection['User ID'] = $User
	$connection['Password'] = $plainPassword
	$connection['Encrypt'] = 'True'
	$connection['TrustServerCertificate'] = 'True'
	$settings = @{ ConnectionStrings = @{ LocalSqlConnectionString = $connection.ConnectionString } } | ConvertTo-Json -Compress
	$settings | & dotnet user-secrets set --project $project
	if ($LASTEXITCODE -ne 0) {
		throw 'Failed to save the local SQL connection in User Secrets. If the login was just created, rerun with -ConfigureConnectionOnly.'
	}
	Write-Host 'Saved the local SQL Express connection. Restart any running applications to use it.'
}
finally {
	if ($pointer -ne [IntPtr]::Zero) {
		[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
	}
	$plainPassword = $null
	$escapedPassword = $null
	$query = $null
	$connection = $null
	$settings = $null
}
