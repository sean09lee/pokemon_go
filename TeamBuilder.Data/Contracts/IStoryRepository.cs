using TeamBuilder.Data.Entities;
using TeamBuilder.Data.Enums;

namespace TeamBuilder.Data.Contracts;

public interface IStoryRepository
{
    Task<Story?> GetAsync(Guid id, CancellationToken cancellationToken);
    Task<Story?> GetActiveAsync(string owner, string repository, CancellationToken cancellationToken);
    Task<Story?> FindByIssueAsync(string owner, string repository, long issueNumber, CancellationToken cancellationToken);
    Task AddAsync(Story story, CancellationToken cancellationToken);
    Task<bool> RequeueAsync(Guid id, StoryStatus expected, string title, string? body, StoryPriority priority,
        DateTimeOffset updatedAt, CancellationToken cancellationToken);
    Task<bool> TryClaimAsync(Guid id, StoryStatus expected, Guid token, DateTimeOffset expiresAt, CancellationToken cancellationToken);
    Task ReleaseClaimAsync(Guid id, Guid token, CancellationToken cancellationToken);

    /// <summary>Moves a story to its next status and releases any agent claim.</summary>
    Task<bool> UpdateStateAsync(Guid id, StoryStatus expected, StoryStatus next, string? handoffNotes,
        string? branchName, string? acceptanceCriteria, string? commitSha, int revisionIncrement,
        DateTimeOffset updatedAt, CancellationToken cancellationToken);
}
