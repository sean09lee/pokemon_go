using TeamBuilder.Data.Entities;

namespace TeamBuilder.Orchestrator.Contracts;

public record PmStoryResult(bool Ready, string Handoff);
public record DevStoryResult(string BranchName, string HandoffNotes);
public record QaStoryResult(bool Passed, string Feedback);

public interface IStoryAgentExecutor
{
    void EnsureAvailable();
    Task<PmStoryResult> RunPmAsync(Story story, CancellationToken cancellationToken);
    Task<DevStoryResult> RunDevAsync(Story story, string? feedback, CancellationToken cancellationToken);
    Task<QaStoryResult> RunQaAsync(Story story, CancellationToken cancellationToken);
    Task CreatePullRequestAsync(Story story, CancellationToken cancellationToken);
}
