using System.Text.RegularExpressions;
using Microsoft.Data.SqlClient;

namespace TeamBuilder.Migrator;

public sealed record MigrationTarget(string Environment, string ExpectedServer, string ExpectedDatabase)
{
    public void Validate(string connectionString, bool reset = false)
    {
        if (Environment is not ("dev" or "test" or "prod") || (reset && Environment == "prod"))
            throw new InvalidOperationException("Reset is permitted only for dev and test; apply also permits prod.");

        var serverPrefix = $"{Environment}-sql-teambuilder";
        var databasePrefix = $"{Environment}-db-teambuilder";
        if (ExpectedServer is null || !Regex.IsMatch(ExpectedServer, $@"\A{serverPrefix}[0-9a-f]{{4}}\z", RegexOptions.CultureInvariant) ||
            ExpectedDatabase is null || !ExpectedDatabase.StartsWith(databasePrefix, StringComparison.Ordinal) ||
            !string.Equals(ExpectedDatabase[databasePrefix.Length..], ExpectedServer[serverPrefix.Length..], StringComparison.Ordinal))
            throw new InvalidOperationException("Expected server and database must match the selected environment's infrastructure resource names.");

        if (new[] { "master", "model", "msdb", "tempdb", "mssqlsystemresource", "distribution" }.Contains(ExpectedDatabase, StringComparer.OrdinalIgnoreCase))
            throw new InvalidOperationException("System databases cannot be targeted.");

        SqlConnectionStringBuilder builder;
        try
        {
            builder = new SqlConnectionStringBuilder(connectionString);
        }
        catch (ArgumentException exception)
        {
            throw new InvalidOperationException("Invalid SQL connection string.", exception);
        }

        var server = builder.DataSource;
        if (server.StartsWith("tcp:", StringComparison.OrdinalIgnoreCase)) server = server[4..];
        if (server.EndsWith(",1433", StringComparison.Ordinal)) server = server[..^5];
        if (!string.Equals(server, ExpectedServer + ".database.windows.net", StringComparison.OrdinalIgnoreCase) ||
            !string.Equals(builder.InitialCatalog, ExpectedDatabase, StringComparison.Ordinal) ||
            !string.IsNullOrEmpty(builder.AttachDBFilename) || !string.IsNullOrEmpty(builder.FailoverPartner) || builder.UserInstance)
            throw new InvalidOperationException("SQL connection target does not exactly match the expected Azure SQL server and database, or uses an unsupported connection option.");
    }
}
