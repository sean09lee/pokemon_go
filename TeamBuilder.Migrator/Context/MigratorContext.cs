using Microsoft.EntityFrameworkCore;
using TeamBuilder.Data.Context;

namespace TeamBuilder.Migrator.Context;

public class MigratorContext(DbContextOptions<MigratorContext> options) : ApplicationContext(options);
