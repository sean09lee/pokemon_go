using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Configuration;
using TeamBuilder.Data.Constants;

namespace TeamBuilder.Configurations.Extensions;

public static class LocalSqlConfiguration
{
    public static bool IsLocalLabel(this IConfiguration configuration)
    {
        var label = configuration.GetConnectionString(ServiceConstants.Label);
        return string.IsNullOrWhiteSpace(label) || label.Equals(ServiceConstants.Local, StringComparison.OrdinalIgnoreCase);
    }

    public static void ApplyOverride(this IConfigurationManager configuration, string? connectionString, bool allowed)
    {
        if (!allowed || connectionString is null)
            return;

        var localConnection = connectionString.ValidateLocalSqlConnectionString();
        configuration.AddInMemoryCollection(new Dictionary<string, string?>
        {
            [$"ConnectionStrings:{DatabaseConstants.SqlConnectionString}"] = localConnection
        });
    }

    public static string ValidateLocalSqlConnectionString(this string? connectionString)
    {
        const string message = "Configure ConnectionStrings:LocalSqlConnectionString with SQL authentication for the local SQLEXPRESS instance and a database. See docs/local-sql-admin.md.";
        if (string.IsNullOrWhiteSpace(connectionString))
            throw new InvalidOperationException(message);

        SqlConnectionStringBuilder sql;
        try
        {
            sql = new SqlConnectionStringBuilder(connectionString);
        }
        catch (ArgumentException)
        {
            throw new InvalidOperationException(message);
        }

        var server = sql.DataSource;
        if (!server.Equals(@".\SQLEXPRESS", StringComparison.OrdinalIgnoreCase) &&
            !server.Equals(@"localhost\SQLEXPRESS", StringComparison.OrdinalIgnoreCase) &&
            !server.Equals(@"(local)\SQLEXPRESS", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException(message);

        if (string.IsNullOrWhiteSpace(sql.InitialCatalog) || sql.IntegratedSecurity ||
            sql.Authentication != SqlAuthenticationMethod.NotSpecified ||
            string.IsNullOrWhiteSpace(sql.UserID) || string.IsNullOrWhiteSpace(sql.Password))
            throw new InvalidOperationException(message);

        return connectionString;
    }
}
