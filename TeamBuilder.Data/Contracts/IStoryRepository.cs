using TeamBuilder.Data.Entities;
using TeamBuilder.Data.Enums;

namespace TeamBuilder.Data.Contracts;

public interface IStoryRepository
{
    Task<Story?> GetAsync(Guid id, CancellationToken cancellationToken);
    Task<bool> UpdateStateAsync(Guid id, StoryStatus expected, StoryStatus next, string? handoffNotes,
        string? branchName, int revisionIncrement, DateTimeOffset updatedAt, CancellationToken cancellationToken);
}
