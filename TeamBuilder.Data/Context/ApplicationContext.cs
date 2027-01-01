using Microsoft.EntityFrameworkCore;
using TeamBuilder.Data.Entities;

namespace TeamBuilder.Data.Context;

public class ApplicationContext : DbContext
{
    public ApplicationContext(DbContextOptions<ApplicationContext> options) : base(options) { }

    protected ApplicationContext(DbContextOptions options) : base(options) { }

    public DbSet<Story> Stories => Set<Story>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        var story = modelBuilder.Entity<Story>();
        story.ToTable("Stories", table =>
        {
            table.HasCheckConstraint("CK_Stories_Status",
                "[Status] IN ('ReadyForPm', 'PmInProgress', 'PmBlocked', 'DevInProgress', 'QaInProgress', 'QaBlocked', 'AwaitingReview', 'Failed', 'Completed')");
            table.HasCheckConstraint("CK_Stories_Priority", "[Priority] IN ('High', 'Medium', 'Low')");
            table.HasCheckConstraint("CK_Stories_IssueNumber", "[IssueNumber] > 0");
            table.HasCheckConstraint("CK_Stories_RevisionCount", "[RevisionCount] >= 0");
            table.HasCheckConstraint("CK_Stories_Claim", "([ClaimToken] IS NULL AND [ClaimExpiresAt] IS NULL) OR ([ClaimToken] IS NOT NULL AND [ClaimExpiresAt] IS NOT NULL)");
        });
        story.HasKey(x => x.Id);
        story.HasIndex(x => new { x.RepositoryOwner, x.RepositoryName, x.IssueNumber }).IsUnique();
        story.Property(x => x.RepositoryOwner).HasMaxLength(100).IsRequired();
        story.Property(x => x.RepositoryName).HasMaxLength(100).IsRequired();
        story.Property(x => x.IssueUrl).HasMaxLength(2048).IsRequired();
        story.Property(x => x.Title).HasMaxLength(256).IsRequired();
        story.Property(x => x.BranchName).HasMaxLength(1024);
        story.Property(x => x.CommitSha).HasMaxLength(64);
        story.Property(x => x.Priority).HasConversion<string>().HasMaxLength(16).IsRequired();
        story.Property(x => x.Status).HasConversion<string>().HasMaxLength(32).IsRequired().IsConcurrencyToken();
    }
}
