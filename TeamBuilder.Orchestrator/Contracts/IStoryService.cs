using TeamBuilder.Data.Entities;
using TeamBuilder.Data.Enums;

namespace TeamBuilder.Orchestrator.Contracts;

public interface IStoryService
{
    Task<Story> GetAsync(Guid id, CancellationToken cancellationToken = default);
    Task TransitionAsync(Guid id, StoryStatus expected, StoryStatus next, string? handoffNotes = null,
        string? branchName = null, string? acceptanceCriteria = null, string? commitSha = null,
        CancellationToken cancellationToken = default);
}
