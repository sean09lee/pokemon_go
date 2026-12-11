using Microsoft.Extensions.Configuration;
using TeamBuilder.Configurations.Extensions;
using TeamBuilder.Data.Constants;

namespace TeamBuilder.Migrator;

public static class MigratorDatabaseConfiguration
{
    public static ConfigurationManager CreateAppConfiguration(IConfiguration bootstrap)
    {
        var configuration = new ConfigurationManager();
        configuration.AddInMemoryCollection(new Dictionary<string, string?>
        {
            [$"ConnectionStrings:{ServiceConstants.AppConfiguration}"] = bootstrap.GetConnectionString(ServiceConstants.AppConfiguration),
            [$"ConnectionStrings:{ServiceConstants.Label}"] = bootstrap.GetConnectionString(ServiceConstants.Label)
        });
        return configuration;
    }

    public static bool CanUseLocalConfiguration(MigratorCommand command, bool isDevelopment) =>
        isDevelopment && !command.Reset && command.Target is null;

    public static (string ConnectionString, bool UsedLocalFallback) Resolve(
        IConfiguration configuration, MigratorCommand command, bool isDevelopment)
    {
        if (CanUseLocalConfiguration(command, isDevelopment) &&
            string.IsNullOrWhiteSpace(configuration.GetConnectionString(DatabaseConstants.SqlConnectionString)))
        {
            return (MigratorConstants.DefaultConnectionString, true);
        }

        return (DatabaseConfiguration.GetConnectionString(configuration), false);
    }
}
