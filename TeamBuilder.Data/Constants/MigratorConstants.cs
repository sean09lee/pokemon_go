namespace TeamBuilder.Data.Constants;

public class MigratorConstants
{
    public const string RunnerApplyMessage = "Specify --apply to apply migrations from Azure App Configuration.";
    public const string RunnerConnectionStringMessage = "Configure ConnectionStrings:AppConfiguration in appsettings.json or the environment.";
    public const string RunnerSuccessMessage = "Database migrations applied successfully.";
    public const string MissingMigrationsMessage = "No migrations exist. Generate and review a migration before applying it.";
    public const string DefaultConnectionString = "Server=localhost;Database=TeamBuilder;Integrated Security=true;TrustServerCertificate=true";
}
