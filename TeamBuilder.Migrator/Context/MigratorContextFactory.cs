using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;
using Microsoft.Extensions.Configuration;
using TeamBuilder.Configurations.Extensions;
using TeamBuilder.Data.Constants;

namespace TeamBuilder.Migrator.Context;

public sealed class MigratorContextFactory : IDesignTimeDbContextFactory<MigratorContext>
{
    public MigratorContext CreateDbContext(string[] args)
    {
        var configuration = new ConfigurationBuilder()
            .AddUserSecrets<MigratorContextFactory>(optional: true)
            .AddEnvironmentVariables()
            .Build();
        var connectionString = configuration.GetConnectionString(DatabaseConstants.LocalSqlConnectionString).ValidateLocalSqlConnectionString();
        var options = new DbContextOptionsBuilder<MigratorContext>()
            .UseSqlServer(connectionString)
            .Options;
        return new MigratorContext(options);
    }
}
