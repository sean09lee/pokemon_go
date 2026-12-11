using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using TeamBuilder.Configurations.Extensions;
using TeamBuilder.Data.Constants;
using TeamBuilder.Migrator;
using TeamBuilder.Migrator.Context;

namespace TeamBuilder.Tests;

public class MigratorConfigurationTests
{
    [Fact]
    public void ReadsCompleteConnectionStringFromConfiguration()
    {
        const string connection = "Server=sql.example.test;Database=stories;User ID=writer;Password=example;Encrypt=True";
        var configuration = Configure(connection);
        Assert.Equal(connection, DatabaseConfiguration.GetConnectionString(configuration));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("Server=sql.example.test")]
    [InlineData("Database=stories")]
    [InlineData("not-a-connection-string")]
    public void MissingOrInvalidConnectionStringIsRejected(string? connection)
    {
        var exception = Assert.Throws<InvalidOperationException>(() => DatabaseConfiguration.GetConnectionString(Configure(connection)));
        Assert.Contains("ConnectionStrings:SqlConnectionString", exception.Message);
        if (!string.IsNullOrEmpty(connection)) Assert.DoesNotContain(connection, exception.Message);
    }

    [Fact]
    public void AppConfigurationCopiesOnlyBootstrapSettingsAndUsesStoreSqlValue()
    {
        var bootstrap = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ConnectionStrings:AppConfiguration"] = "bootstrap-connection",
            ["ConnectionStrings:Label"] = "dev",
            ["ConnectionStrings:SqlConnectionString"] = "Server=local-config;Database=wrong"
        }).Build();
        using var configuration = MigratorDatabaseConfiguration.CreateAppConfiguration(bootstrap);

        Assert.Equal("bootstrap-connection", configuration.GetConnectionString("AppConfiguration"));
        Assert.Equal("dev", configuration.GetConnectionString("Label"));
        Assert.Null(configuration.GetConnectionString("SqlConnectionString"));
        var local = MigratorDatabaseConfiguration.Resolve(configuration, new MigratorCommand(false, null), isDevelopment: true);
        Assert.True(local.UsedLocalFallback);
        Assert.Equal(MigratorConstants.DefaultConnectionString, local.ConnectionString);

        const string storeConnection = "Server=store-config;Database=stories";
        configuration.AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ConnectionStrings:SqlConnectionString"] = storeConnection
        });
        var resolved = MigratorDatabaseConfiguration.Resolve(configuration, new MigratorCommand(false, null), isDevelopment: true);
        Assert.False(resolved.UsedLocalFallback);
        Assert.Equal(storeConnection, resolved.ConnectionString);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    public void LocalDevelopmentApplyUsesDefaultWhenSqlConnectionIsMissing(string? connection)
    {
        var result = MigratorDatabaseConfiguration.Resolve(Configure(connection), new MigratorCommand(false, null), isDevelopment: true);

        Assert.True(result.UsedLocalFallback);
        Assert.Equal(MigratorConstants.DefaultConnectionString, result.ConnectionString);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void MigratorUsesConfiguredSqlConnection(bool isDevelopment)
    {
        const string connection = "Server=sql.example.test;Database=stories;Encrypt=True";
        var result = MigratorDatabaseConfiguration.Resolve(Configure(connection), new MigratorCommand(false, null), isDevelopment);

        Assert.False(result.UsedLocalFallback);
        Assert.Equal(connection, result.ConnectionString);
    }

    [Theory]
    [InlineData("not-a-connection-string")]
    [InlineData("Server=sql.example.test")]
    public void InvalidConfiguredSqlConnectionDoesNotFallBack(string connection)
    {
        var exception = Assert.Throws<InvalidOperationException>(() =>
            MigratorDatabaseConfiguration.Resolve(Configure(connection), new MigratorCommand(false, null), isDevelopment: true));

        Assert.Contains("ConnectionStrings:SqlConnectionString", exception.Message);
        Assert.DoesNotContain(connection, exception.Message);
    }

    [Theory]
    [InlineData(false, false, false, false)]
    [InlineData(true, false, false, true)]
    [InlineData(true, false, true, false)]
    [InlineData(true, true, true, false)]
    [InlineData(true, true, false, false)]
    public void LocalConfigurationIsAllowedOnlyForUntargetedDevelopmentApply(bool isDevelopment, bool reset, bool targeted, bool expected)
    {
        var target = targeted ? new MigrationTarget("dev", "dev-sql-teambuilderabcd", "dev-db-teambuilderabcd") : null;
        var command = new MigratorCommand(reset, target);

        Assert.Equal(expected, MigratorDatabaseConfiguration.CanUseLocalConfiguration(command, isDevelopment));
        if (!expected)
        {
            var exception = Assert.Throws<InvalidOperationException>(() =>
                MigratorDatabaseConfiguration.Resolve(Configure(null), command, isDevelopment));
            Assert.Contains("ConnectionStrings:SqlConnectionString", exception.Message);
        }
    }

    [Fact]
    public async Task NoMigrationsFailsBeforeConnectingToSql()
    {
        var options = new DbContextOptionsBuilder<MigratorContext>()
            .UseSqlServer("Server=invalid.example.test;Database=stories;User ID=writer;Password=example;Connect Timeout=1",
                sql => sql.MigrationsAssembly(typeof(MigratorConfigurationTests).Assembly.GetName().Name))
            .Options;
        await using var context = new MigratorContext(options);
        var exception = await Assert.ThrowsAsync<InvalidOperationException>(() => MigrationRunner.ApplyAsync(context, TestContext.Current.CancellationToken));
        Assert.Contains("No migrations exist", exception.Message);
    }

    private static IConfiguration Configure(string? connection) => new ConfigurationBuilder()
        .AddInMemoryCollection(new Dictionary<string, string?> { ["ConnectionStrings:SqlConnectionString"] = connection })
        .Build();
}
