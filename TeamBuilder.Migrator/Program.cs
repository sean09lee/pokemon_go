using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Hosting;
using TeamBuilder.Configurations.Extensions;
using TeamBuilder.Data.Constants;
using TeamBuilder.Migrator;
using TeamBuilder.Migrator.Context;

if (args.Length != 1 || args[0] != "--apply")
{
    Console.Error.WriteLine(MigratorConstants.RunnerApplyMessage);
    return 1;
}

var builder = Host.CreateApplicationBuilder(new HostApplicationBuilderSettings { Args = [] });
var configuration = builder.Configuration;
if (string.IsNullOrWhiteSpace(configuration.GetConnectionString(ServiceConstants.AppConfiguration)))
{
    Console.Error.WriteLine(MigratorConstants.RunnerConnectionStringMessage);
    return 1;
}
builder.Services.AddAppConfiguration(configuration, builder.Environment);

var connectionString = DatabaseConfiguration.GetConnectionString(configuration);
var options = new DbContextOptionsBuilder<MigratorContext>().UseSqlServer(connectionString).Options;
await using var context = new MigratorContext(options);

await MigrationRunner.ApplyAsync(context);
Console.WriteLine(MigratorConstants.RunnerSuccessMessage);
return 0;
