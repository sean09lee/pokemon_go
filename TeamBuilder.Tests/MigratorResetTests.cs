using Microsoft.EntityFrameworkCore;
using TeamBuilder.Migrator;
using TeamBuilder.Migrator.Context;

namespace TeamBuilder.Tests;

public class MigratorResetTests
{
    private const string Server = "dev-sql-teambuilderabcd";
    private const string Database = "TeamBuilder";
    private const string Connection = "Server=tcp:dev-sql-teambuilderabcd.database.windows.net,1433;Database=TeamBuilder;Encrypt=True";

    [Theory]
    [InlineData("--apply")]
    [InlineData("--apply", "dev", Server, Database)]
    [InlineData("--apply", "prod", "prod-sql-teambuilderabcd", Database)]
    [InlineData("--reset", "test", "test-sql-teambuilderabcd", Database)]
    public void ParsesSupportedCommands(params string[] args)
    {
        Assert.True(MigratorCommand.TryParse(args, out var command));
        Assert.NotNull(command);
        Assert.Equal(args[0] == "--reset", command.Reset);
        Assert.Equal(args.Length == 4 ? args[1] : null, command.Target?.Environment);
    }

    [Theory]
    [InlineData()]
    [InlineData("--reset")]
    [InlineData("--reset", "prod", "prod-sql-teambuilderabcd", Database)]
    [InlineData("--apply", "production", Server, Database)]
    [InlineData("--reset", "Dev", Server, Database)]
    [InlineData("--reset", "dev", Server, Database, "extra")]
    [InlineData("--reset", "dev", "", Database)]
    public void RejectsUnsupportedCommands(params string[] args) => Assert.False(MigratorCommand.TryParse(args, out _));

    [Theory]
    [InlineData("dev-sql-teambuilderabcd.database.windows.net")]
    [InlineData("tcp:DEV-SQL-TEAMBUILDERABCD.database.windows.net,1433")]
    [InlineData("DEV-SQL-TEAMBUILDERABCD.database.windows.net")]
    public void AcceptsOnlyExpectedAzureServerAndDatabase(string dataSource)
    {
        var connection = $"Server={dataSource};Database={Database};Encrypt=True";
        new MigrationTarget("dev", Server, Database).Validate(connection, reset: true);
    }

    [Theory]
    [InlineData("dev", "dev-sql-teambuilderabcd")]
    [InlineData("test", "test-sql-teambuilderabcd")]
    [InlineData("prod", "prod-sql-teambuilderabcd")]
    public void ApplyAcceptsTeamBuilderOnEachEnvironmentServer(string environment, string server)
    {
        var target = new MigrationTarget(environment, server, Database);
        target.Validate($"Server={server}.database.windows.net;Database={Database}");
    }

    [Fact]
    public void ProductionApplyIsAllowedButResetIsRejected()
    {
        var target = new MigrationTarget("prod", "prod-sql-teambuilderabcd", Database);
        const string connection = "Server=prod-sql-teambuilderabcd.database.windows.net;Database=TeamBuilder";
        target.Validate(connection);
        Assert.Throws<InvalidOperationException>(() => target.Validate(connection, reset: true));
    }

    [Theory]
    [InlineData("prod", Server, Database, Connection)]
    [InlineData("dev", "DEV-sql-teambuilderabcd", Database, Connection)]
    [InlineData("dev", "dev-sql-teambuilderabcd.database.windows.net", Database, Connection)]
    [InlineData("dev", "test-sql-teambuilderabcd", Database, Connection)]
    [InlineData("dev", Server, "dev-db-teambuilderabcd", Connection)]
    [InlineData("dev", Server, "teambuilder", Connection)]
    [InlineData("dev", Server, "master", Connection)]
    [InlineData("dev", Server, Database, "Server=dev-sql-teambuilderabcd.database.windows.net;Database=other")]
    [InlineData("dev", Server, Database, "Server=tcp:dev-sql-teambuilderabcd.database.windows.net,1434;Database=TeamBuilder")]
    [InlineData("dev", Server, Database, "Server=dev-sql-teambuilderabcd.database.windows.net.attacker.invalid;Database=TeamBuilder")]
    [InlineData("dev", Server, Database, "Server=dev-sql-teambuilderabcd.database.windows.net;Database=TeamBuilder;Failover Partner=other")]
    [InlineData("dev", Server, Database, "not a connection string")]
    public void RejectsUnsafeTargets(string environment, string server, string database, string connection) =>
        Assert.Throws<InvalidOperationException>(() => new MigrationTarget(environment, server, database).Validate(connection));

    [Fact]
    public async Task ResetWithoutRegisteredMigrationsFailsBeforeConnectingOrValidatingTarget()
    {
        var options = new DbContextOptionsBuilder<MigratorContext>()
            .UseSqlServer("Server=invalid.example.test;Database=stories;Connect Timeout=1",
                sql => sql.MigrationsAssembly(typeof(MigratorResetTests).Assembly.GetName().Name))
            .Options;
        await using var context = new MigratorContext(options);
        var exception = await Assert.ThrowsAsync<InvalidOperationException>(() =>
            MigrationRunner.ResetAsync(context, new MigrationTarget("prod", "invalid", "master"), TestContext.Current.CancellationToken));
        Assert.Contains("No migrations exist", exception.Message);
    }

    [Fact]
    public void ResetSqlQuotesIdentifiersRejectsUnsupportedFeaturesAndDropsConstraintsBeforeTables()
    {
        var sql = SchemaReset.Sql;
        Assert.Contains("QUOTENAME(SCHEMA_NAME(t.schema_id))", sql);
        Assert.Contains("QUOTENAME(f.name)", sql);
        Assert.Contains("QUOTENAME(name)", sql);
        Assert.Contains("sys.sp_getapplock", sql);
        Assert.Contains("sys.triggers", sql);
        Assert.Contains("temporal_type <> 0", sql);
        Assert.Contains("sys.change_tracking_tables", sql);
        Assert.Contains("SET XACT_ABORT ON", sql);
        Assert.Contains("foreign_keys CURSOR LOCAL STATIC READ_ONLY", sql);
        Assert.Contains("user_tables CURSOR LOCAL STATIC READ_ONLY", sql);
        Assert.True(sql.IndexOf("unsupported objects", StringComparison.Ordinal) < sql.IndexOf("DROP CONSTRAINT", StringComparison.Ordinal));
        Assert.True(sql.IndexOf("DROP CONSTRAINT", StringComparison.Ordinal) < sql.IndexOf("DROP TABLE", StringComparison.Ordinal));
        Assert.DoesNotContain("DROP DATABASE", sql, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("NOCHECK", sql, StringComparison.OrdinalIgnoreCase);
    }
}
