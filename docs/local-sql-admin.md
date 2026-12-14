# Local SQL Server administrator login

`infrastructure\LocalSqlAdmin.ps1` sets up `teambuilderadmin` on local SQL Express and stores the connection in .NET User Secrets. A newly created login receives the **sysadmin** server role, granting unrestricted access to the entire local instance. An existing SQL login has its password reset but its permissions remain unchanged. This does not configure Azure SQL or application-level authentication.

Prerequisites:

- A running local SQL Server instance with mixed-mode (SQL Server and Windows) authentication enabled.
- `sqlcmd` installed and on `PATH`.
- A Windows account that can create logins and add members to the sysadmin server role.

From the repository root, run:

```powershell
.\infrastructure\LocalSqlAdmin.ps1
```

Enter the desired password at the hidden prompt. The script connects to `.\SQLEXPRESS` using Windows authentication, creates the login if needed or **resets its existing password**, verifies SQL authentication against `master`, and saves a connection to `TeamBuilder` in the shared User Secrets store. Changing the password can break other applications using that login until their credentials are updated. The script does not check database access.

The Windows login needs permission to create a login or reset its password. SQL Server password policies still apply. An existing login keeps its permissions; it must have access to `TeamBuilder`, and the login running migrations must have permission to create or alter the schema (and create the database if needed). A database-specific account with only the required permissions is preferable to an application sysadmin.

If password reset succeeds but verification or saving fails, the SQL password has still changed. Correct the reported error and rerun. To save and verify an existing login without changing it, use `-ConfigureConnectionOnly` and optionally `-User 'another-login'`. The password is not placed in command-line arguments; it is temporarily held in process memory and, during verification, the process environment.

The projects already have a shared `UserSecretsId`; no manual creation is required. The script creates or updates the local store. User Secrets are stored outside the repository but are **not encrypted**. Use a unique local password and protect your Windows account and backups. `TrustServerCertificate=True` is intended only for a trusted local development instance; it disables server certificate validation.

The override is used only in Development with the `local` label (or no label) and only for the local SQLEXPRESS instance. Explicitly targeted migrations continue to use their Azure configuration. An untargeted Development migration requires this local secret; EF design-time tools use it too. The hosts still need their existing Azure App Configuration bootstrap and access to load other settings. Run local migrations with the migrator's **Apply local migrations** launch profile, or:

```powershell
$env:DOTNET_ENVIRONMENT = 'Development'
dotnet run --project .\TeamBuilder.Migrator\TeamBuilder.Migrator.csproj -- --apply
```

Remove the local override with `dotnet user-secrets remove ConnectionStrings:LocalSqlConnectionString --project .\TeamBuilder.Migrator\TeamBuilder.Migrator.csproj`. Restart running hosts after changes.
