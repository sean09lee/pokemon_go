using Microsoft.EntityFrameworkCore;
using TeamBuilder.Migrator.Context;
using TeamBuilder.Data.Constants;

namespace TeamBuilder.Migrator;

public static class MigrationRunner
{
    public static async Task ApplyAsync(MigratorContext context, CancellationToken cancellationToken = default)
    {
        if (!context.Database.GetMigrations().Any())
            throw new InvalidOperationException(MigratorConstants.MissingMigrationsMessage);

        await context.Database.MigrateAsync(cancellationToken);
    }
}
