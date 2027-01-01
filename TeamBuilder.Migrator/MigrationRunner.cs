using Microsoft.EntityFrameworkCore;
using TeamBuilder.Migrator.Context;
using TeamBuilder.Data.Constants;

namespace TeamBuilder.Migrator;

public static class MigrationRunner
{
    public static async Task ApplyAsync(MigratorContext context, CancellationToken cancellationToken = default)
    {
        EnsureMigrationsExist(context);
        await context.Database.MigrateAsync(cancellationToken);
    }

    public static async Task ApplyAsync(MigratorContext context, MigrationTarget target, CancellationToken cancellationToken = default)
    {
        EnsureMigrationsExist(context);
        ValidateTarget(context, target);
        await context.Database.OpenConnectionAsync(cancellationToken);
        try
        {
            await VerifyDatabaseAsync(context, target, cancellationToken);
            await context.Database.MigrateAsync(cancellationToken);
        }
        finally
        {
            await context.Database.CloseConnectionAsync();
        }
    }

    public static async Task ResetAsync(MigratorContext context, MigrationTarget target, CancellationToken cancellationToken = default)
    {
        EnsureMigrationsExist(context);
        ValidateTarget(context, target, reset: true);
        await context.Database.OpenConnectionAsync(cancellationToken);
        try
        {
            await VerifyDatabaseAsync(context, target, cancellationToken);
            await using var transaction = await context.Database.BeginTransactionAsync(cancellationToken);
            await context.Database.ExecuteSqlRawAsync(SchemaReset.Sql, cancellationToken);
            await transaction.CommitAsync(cancellationToken);
        }
        finally
        {
            await context.Database.CloseConnectionAsync();
        }
    }

    private static void ValidateTarget(MigratorContext context, MigrationTarget target, bool reset = false) =>
        target.Validate(context.Database.GetConnectionString() ?? throw new InvalidOperationException("SQL connection string is missing."), reset);

    private static async Task VerifyDatabaseAsync(MigratorContext context, MigrationTarget target, CancellationToken cancellationToken)
    {
        await using var command = context.Database.GetDbConnection().CreateCommand();
        command.CommandText = "SELECT DB_NAME()";
        var actual = await command.ExecuteScalarAsync(cancellationToken);
        if (actual is not string database || !string.Equals(database, target.ExpectedDatabase, StringComparison.Ordinal))
            throw new InvalidOperationException("Connected database does not exactly match the expected database.");
    }

    private static void EnsureMigrationsExist(MigratorContext context)
    {
        if (!context.Database.GetMigrations().Any())
            throw new InvalidOperationException(MigratorConstants.MissingMigrationsMessage);
    }
}
