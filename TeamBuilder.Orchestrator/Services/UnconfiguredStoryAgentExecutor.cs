using TeamBuilder.Data.Entities;
using TeamBuilder.Orchestrator.Contracts;

namespace TeamBuilder.Orchestrator.Services;

public sealed class UnconfiguredStoryAgentExecutor : IStoryAgentExecutor
{
    private static NotSupportedException Unavailable() => new("Story agent execution is not configured. The existing PM, Dev and QA agents are placeholders and cannot execute story workflows.");
    public void EnsureAvailable() => throw Unavailable();
    public Task<PmStoryResult> RunPmAsync(Story story, CancellationToken cancellationToken) => throw Unavailable();
    public Task<DevStoryResult> RunDevAsync(Story story, string? feedback, CancellationToken cancellationToken) => throw Unavailable();
    public Task<QaStoryResult> RunQaAsync(Story story, CancellationToken cancellationToken) => throw Unavailable();
    public Task CreatePullRequestAsync(Story story, CancellationToken cancellationToken) => throw Unavailable();
}
