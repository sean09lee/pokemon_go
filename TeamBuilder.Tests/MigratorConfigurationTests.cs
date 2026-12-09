using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using TeamBuilder.Configurations.Extensions;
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
