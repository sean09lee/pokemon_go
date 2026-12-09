using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using TeamBuilder.Data.Context;
using TeamBuilder.Orchestrator.Extensions;

namespace TeamBuilder.Tests;

public class StoryDatabaseConfigurationTests
{
    [Fact]
    public void OrchestratorUsesSharedSqlConnectionString()
    {
        const string connectionString = "Server=sql.example.test;Database=stories;User ID=writer;Password=test;Encrypt=True";
        using var provider = CreateProvider(connectionString);
        using var scope = provider.CreateScope();

        var context = scope.ServiceProvider.GetRequiredService<ApplicationContext>();
        var actual = new SqlConnectionStringBuilder(context.Database.GetConnectionString());

        Assert.Equal("sql.example.test", actual.DataSource);
        Assert.Equal("stories", actual.InitialCatalog);
        Assert.Equal("writer", actual.UserID);
        Assert.Equal("test", actual.Password);
    }

    [Fact]
    public void OrchestratorReportsMissingSharedSqlConnectionString()
    {
        using var provider = CreateProvider(null);
        using var scope = provider.CreateScope();

        var exception = Assert.Throws<InvalidOperationException>(() => scope.ServiceProvider.GetRequiredService<ApplicationContext>());

        Assert.Contains("ConnectionStrings:SqlConnectionString", exception.Message);
    }

    private static ServiceProvider CreateProvider(string? connectionString)
    {
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ConnectionStrings:SqlConnectionString"] = connectionString
        }).Build();
        var services = new ServiceCollection();
        services.AddSingleton<IConfiguration>(configuration);
        services.AddLogging();
        services.AddOrchestratorServices();
        return services.BuildServiceProvider();
    }
}
