using Microsoft.Extensions.Configuration;
using TeamBuilder.Configurations.Extensions;
using TeamBuilder.Migrator;
using TeamBuilder.Migrator.Extensions;

namespace TeamBuilder.Tests;

public class LocalSqlConfigurationTests
{
    private const string LocalConnection = @"Server=.\SQLEXPRESS;Database=TeamBuilder;User ID=localuser;Password=local-test-password;Encrypt=True;TrustServerCertificate=True";
    private const string RemoteConnection = "Server=remote.example.test;Database=TeamBuilder";

    [Theory]
    [InlineData(true, LocalConnection)]
    [InlineData(false, RemoteConnection)]
    public void OverrideTakesPrecedenceOnlyWhenAllowed(bool allowed, string expected)
    {
        using var configuration = Configure(RemoteConnection);
        LocalSqlConfiguration.ApplyOverride(configuration, LocalConnection, allowed);
        Assert.Equal(expected, DatabaseConfiguration.GetConnectionString(configuration));
    }

    [Fact]
    public void MissingOverridePreservesExistingConfiguration()
    {
        using var configuration = Configure(RemoteConnection);
        LocalSqlConfiguration.ApplyOverride(configuration, null, allowed: true);
        Assert.Equal(RemoteConnection, DatabaseConfiguration.GetConnectionString(configuration));
    }

    [Theory]
    [InlineData(" ")]
    [InlineData(@"Server=.\SQLEXPRESS;Database=TeamBuilder;Integrated Security=True")]
    [InlineData(@"Server=.\SQLEXPRESS;Database=TeamBuilder;User ID=localuser")]
    [InlineData(@"Server=remote.example.test;Database=TeamBuilder;User ID=localuser;Password=local-test-password")]
    [InlineData(@"Server=.\SQLEXPRESS;User ID=localuser;Password=local-test-password")]
    [InlineData("invalid")]
    public void InvalidOverrideFailsWithoutExposingConnectionString(string connection)
    {
        using var configuration = Configure(RemoteConnection);
        var error = Assert.Throws<InvalidOperationException>(() => LocalSqlConfiguration.ApplyOverride(configuration, connection, allowed: true));
        Assert.Contains("ConnectionStrings:LocalSqlConnectionString", error.Message);
        if (!string.IsNullOrWhiteSpace(connection))
            Assert.DoesNotContain(connection, error.Message);
        Assert.Equal(RemoteConnection, DatabaseConfiguration.GetConnectionString(configuration));
    }

    [Theory]
    [InlineData(null, true)]
    [InlineData("", true)]
    [InlineData("local", true)]
    [InlineData("LOCAL", true)]
    [InlineData("dev", false)]
    public void LocalOverrideIsLimitedToLocalLabel(string? label, bool expected)
    {
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ConnectionStrings:Label"] = label
        }).Build();
        Assert.Equal(expected, LocalSqlConfiguration.IsLocalLabel(configuration));
    }

    [Theory]
    [InlineData(false, false)]
    [InlineData(true, false)]
    [InlineData(true, true)]
    public void TargetedMigrationsNeverUseLocalOverride(bool isDevelopment, bool reset)
    {
        var command = new MigratorCommand(reset, new MigrationTarget("dev", "dev-sql-teambuilderabcd", "dev-db-teambuilderabcd"));
        using var configuration = Configure(RemoteConnection);
        configuration.ApplyOverride(LocalConnection, command.CanUseLocalConfiguration(isDevelopment));
        Assert.Equal(RemoteConnection, configuration.GetConnectionString());
    }

    private static ConfigurationManager Configure(string connection)
    {
        var configuration = new ConfigurationManager();
        configuration.AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ConnectionStrings:SqlConnectionString"] = connection
        });
        return configuration;
    }
}
