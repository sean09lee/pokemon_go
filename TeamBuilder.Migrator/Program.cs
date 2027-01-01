using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Hosting;
using TeamBuilder.Configurations.Extensions;
using TeamBuilder.Data.Constants;
using TeamBuilder.Migrator;
using TeamBuilder.Migrator.Context;
using TeamBuilder.Migrator.Extensions;

if (!MigratorCommand.TryParse(args, out var command))
{
    Console.Error.WriteLine("Usage: --apply [<dev|test|prod> <expectedServer> <expectedDatabase>] | --reset <dev|test> <expectedServer> <expectedDatabase>");
    return 1;
}

var builder = Host.CreateApplicationBuilder(new HostApplicationBuilderSettings { Args = [] });
var localSqlConnection = builder.Configuration.GetConnectionString(DatabaseConstants.LocalSqlConnectionString);
var useLocalSql = command!.CanUseLocalConfiguration(builder.Environment.IsDevelopment()) &&
    builder.Configuration.IsLocalLabel();
if (useLocalSql)
    localSqlConnection = localSqlConnection.ValidateLocalSqlConnectionString();
using var configuration = builder.Configuration.CreateAppConfiguration();
if (string.IsNullOrWhiteSpace(configuration.GetConnectionString(ServiceConstants.AppConfiguration)))
{
    Console.Error.WriteLine(MigratorConstants.RunnerConnectionStringMessage);
    return 1;
}

builder.Services.AddAppConfiguration(configuration, builder.Environment);
configuration.ApplyOverride(localSqlConnection, useLocalSql);

var connectionString = configuration.GetConnectionString();
var options = new DbContextOptionsBuilder<MigratorContext>().UseSqlServer(connectionString).Options;
await using var context = new MigratorContext(options);

if (command!.Reset)
{
    Console.WriteLine("Resetting user tables; exclude all other schema writers for the duration. No migrations will be applied.");
    await MigrationRunner.ResetAsync(context, command.Target!);
    Console.WriteLine("Schema reset completed. Run --apply separately to rebuild it.");
}
else
{
    if (command.Target is null)
        await MigrationRunner.ApplyAsync(context);
    else
        await MigrationRunner.ApplyAsync(context, command.Target);
    Console.WriteLine(MigratorConstants.RunnerSuccessMessage);
}
return 0;
