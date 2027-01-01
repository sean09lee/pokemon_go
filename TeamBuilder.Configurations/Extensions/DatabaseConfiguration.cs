using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Configuration;
using TeamBuilder.Data.Constants;

namespace TeamBuilder.Configurations.Extensions;

public static class DatabaseConfiguration
{
    public static string GetConnectionString(this IConfiguration configuration)
    {
        var connectionString = configuration.GetConnectionString(DatabaseConstants.SqlConnectionString);
        if (string.IsNullOrWhiteSpace(connectionString))
        {
            throw new InvalidOperationException(DatabaseConstants.MissingConnectionStringMessage);
        }

        SqlConnectionStringBuilder sql;
        try
        {
            sql = new SqlConnectionStringBuilder(connectionString);
        }
        catch (ArgumentException)
        {
            throw new InvalidOperationException(DatabaseConstants.InvalidConnectionStringMessage);
        }

        if (string.IsNullOrWhiteSpace(sql.DataSource) || string.IsNullOrWhiteSpace(sql.InitialCatalog))
        {
            throw new InvalidOperationException(DatabaseConstants.InvalidConnectionStringHint);
        }

        return connectionString;
    }
}
