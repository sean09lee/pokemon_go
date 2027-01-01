using Microsoft.EntityFrameworkCore;
using TeamBuilder.Data.Context;
using TeamBuilder.Data.Contracts;
using TeamBuilder.Data.Entities;
using TeamBuilder.Data.Enums;

namespace TeamBuilder.Data.Repositories;

public sealed class StoryRepository(ApplicationContext db) : IStoryRepository
{
    public Task<Story?> GetAsync(Guid id, CancellationToken cancellationToken) =>
        db.Stories.AsNoTracking().SingleOrDefaultAsync(story => story.Id == id, cancellationToken);

    public async Task<Story?> GetActiveAsync(string owner, string repository, CancellationToken cancellationToken)
    {
        var active = await db.Stories.AsNoTracking()
            .Where(story => story.RepositoryOwner == owner && story.RepositoryName == repository &&
                (story.Status == StoryStatus.ReadyForPm || story.Status == StoryStatus.PmInProgress ||
                 story.Status == StoryStatus.DevInProgress || story.Status == StoryStatus.QaInProgress))
            .ToListAsync(cancellationToken);
        return active.OrderBy(story => story.CreatedAt).FirstOrDefault();
    }

    public Task<Story?> FindByIssueAsync(string owner, string repository, long issueNumber, CancellationToken cancellationToken) =>
        db.Stories.AsNoTracking().SingleOrDefaultAsync(story => story.RepositoryOwner == owner &&
            story.RepositoryName == repository && story.IssueNumber == issueNumber, cancellationToken);

    public async Task AddAsync(Story story, CancellationToken cancellationToken)
    {
        db.Stories.Add(story);
        await db.SaveChangesAsync(cancellationToken);
        db.Entry(story).State = EntityState.Detached;
    }

    public async Task<bool> RequeueAsync(Guid id, StoryStatus expected, string title, string? body, StoryPriority priority,
        DateTimeOffset updatedAt, CancellationToken cancellationToken) =>
        await db.Stories.Where(story => story.Id == id && story.Status == expected)
            .ExecuteUpdateAsync(update => update
                .SetProperty(story => story.Status, StoryStatus.ReadyForPm)
                .SetProperty(story => story.Title, title)
                .SetProperty(story => story.Body, body)
                .SetProperty(story => story.Priority, priority)
                .SetProperty(story => story.HandoffNotes, (string?)null)
                .SetProperty(story => story.AcceptanceCriteria, (string?)null)
                .SetProperty(story => story.CommitSha, (string?)null)
                .SetProperty(story => story.RevisionCount, 0)
                .SetProperty(story => story.ClaimToken, (Guid?)null)
                .SetProperty(story => story.ClaimExpiresAt, (DateTimeOffset?)null)
                .SetProperty(story => story.UpdatedAt, updatedAt), cancellationToken) == 1;

    public async Task<bool> TryClaimAsync(Guid id, StoryStatus expected, Guid token, DateTimeOffset expiresAt,
        CancellationToken cancellationToken) =>
        await db.Stories.Where(story => story.Id == id && story.Status == expected && story.ClaimToken == null)
            .ExecuteUpdateAsync(update => update
                .SetProperty(story => story.ClaimToken, token)
                .SetProperty(story => story.ClaimExpiresAt, expiresAt), cancellationToken) == 1;

    public async Task ReleaseClaimAsync(Guid id, Guid token, CancellationToken cancellationToken) =>
        await db.Stories.Where(story => story.Id == id && story.ClaimToken == token)
            .ExecuteUpdateAsync(update => update
                .SetProperty(story => story.ClaimToken, (Guid?)null)
                .SetProperty(story => story.ClaimExpiresAt, (DateTimeOffset?)null), cancellationToken);

    public async Task<bool> UpdateStateAsync(Guid id, StoryStatus expected, StoryStatus next, string? handoffNotes,
        string? branchName, string? acceptanceCriteria, string? commitSha, int revisionIncrement,
        DateTimeOffset updatedAt, CancellationToken cancellationToken)
    {
        var affected = await db.Stories.Where(story => story.Id == id && story.Status == expected)
            .ExecuteUpdateAsync(update => update
                .SetProperty(story => story.Status, next)
                .SetProperty(story => story.HandoffNotes, story => handoffNotes ?? story.HandoffNotes)
                .SetProperty(story => story.BranchName, story => branchName ?? story.BranchName)
                .SetProperty(story => story.AcceptanceCriteria, story => acceptanceCriteria ?? story.AcceptanceCriteria)
                .SetProperty(story => story.CommitSha, story => commitSha ?? story.CommitSha)
                .SetProperty(story => story.RevisionCount, story => story.RevisionCount + revisionIncrement)
                .SetProperty(story => story.ClaimToken, (Guid?)null)
                .SetProperty(story => story.ClaimExpiresAt, (DateTimeOffset?)null)
                .SetProperty(story => story.UpdatedAt, updatedAt), cancellationToken);
        return affected == 1;
    }
}
