namespace TeamBuilder.Data.Constants;

public class DatabaseConstants
{
    public const string SqlConnectionString = nameof(SqlConnectionString);
    public const string LocalSqlConnectionString = nameof(LocalSqlConnectionString);
    public const string MissingConnectionStringMessage = "Configure ConnectionStrings:SqlConnectionString in Azure App Configuration.";
    public const string InvalidConnectionStringMessage = "ConnectionStrings:SqlConnectionString is not a valid SQL Server connection string.";
    public const string InvalidConnectionStringHint = "ConnectionStrings:SqlConnectionString must specify a SQL server and database.";
}
