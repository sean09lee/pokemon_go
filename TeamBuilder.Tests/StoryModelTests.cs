using Microsoft.EntityFrameworkCore;
using TeamBuilder.Data.Entities;
using TeamBuilder.Data.Enums;
using TeamBuilder.Migrator.Context;

namespace TeamBuilder.Tests;

public class StoryModelTests
{
    [Fact]
    public void ModelUsesOneRecordPerRepositoryIssueAndStoresEnumsAsStrings()
    {
        using var context = CreateContext();
        var entity = context.Model.FindEntityType(typeof(Story))!;
        var issueIndex = entity.GetIndexes().Single(index => index.Properties.Select(p => p.Name)
            .SequenceEqual([nameof(Story.RepositoryOwner), nameof(Story.RepositoryName), nameof(Story.IssueNumber)]));

        Assert.True(issueIndex.IsUnique);
        Assert.Equal(typeof(string), entity.FindProperty(nameof(Story.Status))!.GetTypeMapping().Converter!.ProviderClrType);
        Assert.Equal(typeof(string), entity.FindProperty(nameof(Story.Priority))!.GetTypeMapping().Converter!.ProviderClrType);
    }

    [Fact]
    public void ModelGeneratesStoryTableWithAllStatusesAndConstraints()
    {
        using var context = CreateContext();
        var script = context.Database.GenerateCreateScript();

        Assert.Contains("CREATE TABLE [Stories]", script);
        Assert.Contains("CREATE UNIQUE INDEX [IX_Stories_RepositoryOwner_RepositoryName_IssueNumber]", script);
        Assert.Contains("[BranchName] nvarchar(1024) NULL", script);
        Assert.Contains("[HandoffNotes] nvarchar(max) NULL", script);
        Assert.DoesNotContain("[PmHandoff]", script);
        Assert.Contains("CK_Stories_Claim", script);
        Assert.Contains("CK_Stories_IssueNumber", script);
        Assert.Contains("CK_Stories_RevisionCount", script);
        foreach (var status in Enum.GetNames<StoryStatus>())
        {
            Assert.Contains($"'{status}'", script);
        }
        foreach (var priority in Enum.GetNames<StoryPriority>())
        {
            Assert.Contains($"'{priority}'", script);
        }
    }

    private static MigratorContext CreateContext()
    {
        var options = new DbContextOptionsBuilder<MigratorContext>()
            .UseSqlServer("Server=localhost;Database=TeamBuilder;Integrated Security=true;TrustServerCertificate=true")
            .Options;
        return new MigratorContext(options);
    }
}
