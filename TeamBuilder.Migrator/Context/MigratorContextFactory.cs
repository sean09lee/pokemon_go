using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;
using TeamBuilder.Data.Constants;

namespace TeamBuilder.Migrator.Context;

public sealed class MigratorContextFactory : IDesignTimeDbContextFactory<MigratorContext>
{
    public MigratorContext CreateDbContext(string[] args)
    {
        var options = new DbContextOptionsBuilder<MigratorContext>()
            .UseSqlServer(MigratorConstants.DefaultConnectionString)
            .Options;
        return new MigratorContext(options);
    }
}
