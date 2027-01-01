using Microsoft.Extensions.Configuration;
using TeamBuilder.Data.Constants;

namespace TeamBuilder.Migrator.Extensions;

public static class MigratorDatabaseConfiguration
{
    public static ConfigurationManager CreateAppConfiguration(this IConfiguration bootstrap)
    {
        var configuration = new ConfigurationManager();
        configuration.AddInMemoryCollection(new Dictionary<string, string?>
        {
            [$"{ServiceConstants.ConnectionStrings}:{ServiceConstants.AppConfiguration}"] = bootstrap.GetConnectionString(ServiceConstants.AppConfiguration),
            [$"{ServiceConstants.ConnectionStrings}:{ServiceConstants.Label}"] = bootstrap.GetConnectionString(ServiceConstants.Label)
        });
        return configuration;
    }

    public static bool CanUseLocalConfiguration(this MigratorCommand command, bool isDevelopment) =>
        isDevelopment && !command.Reset && command.Target is null;
}
