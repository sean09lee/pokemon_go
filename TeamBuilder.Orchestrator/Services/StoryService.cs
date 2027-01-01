using TeamBuilder.Data.Contracts;
using TeamBuilder.Data.Entities;
using TeamBuilder.Data.Enums;
using TeamBuilder.Orchestrator.Contracts;

namespace TeamBuilder.Orchestrator.Services;

public sealed class StoryService(IStoryRepository repository, TimeProvider timeProvider) : IStoryService
{
    public async Task<Story> GetAsync(Guid id, CancellationToken cancellationToken = default) =>
        await repository.GetAsync(id, cancellationToken)
        ?? throw new KeyNotFoundException($"Story {id} was not found.");

    public async Task TransitionAsync(Guid id, StoryStatus expected, StoryStatus next, string? handoffNotes = null,
        string? branchName = null, string? acceptanceCriteria = null, string? commitSha = null,
        CancellationToken cancellationToken = default)
    {
        var valid = (expected, next) switch
        {
            (StoryStatus.ReadyForPm, StoryStatus.PmInProgress) => true,
            (StoryStatus.PmInProgress, StoryStatus.DevInProgress or StoryStatus.PmBlocked) => true,
            (StoryStatus.DevInProgress, StoryStatus.QaInProgress) => true,
            (StoryStatus.QaInProgress, StoryStatus.DevInProgress or StoryStatus.QaBlocked or StoryStatus.AwaitingReview) => true,
            (StoryStatus.PmInProgress or StoryStatus.DevInProgress or StoryStatus.QaInProgress, StoryStatus.Failed) => true,
            _ => false
        };
        if (!valid) throw new InvalidOperationException($"Invalid story transition from {expected} to {next}.");
        var pmCompletion = expected == StoryStatus.PmInProgress && next is (StoryStatus.DevInProgress or StoryStatus.PmBlocked);
        var devCompletion = expected == StoryStatus.DevInProgress && next == StoryStatus.QaInProgress;
        var qaCompletion = expected == StoryStatus.QaInProgress && next is (StoryStatus.DevInProgress or StoryStatus.QaBlocked or StoryStatus.AwaitingReview);
        var handoffRequired = pmCompletion || devCompletion || qaCompletion;
        if (handoffRequired && string.IsNullOrWhiteSpace(handoffNotes))
            throw new ArgumentException("Handoff notes are required when a stage completes.", nameof(handoffNotes));
        if (!handoffRequired && handoffNotes is not null)
            throw new ArgumentException("Handoff notes can only be recorded when a stage completes.", nameof(handoffNotes));
        if (devCompletion && string.IsNullOrWhiteSpace(branchName))
            throw new ArgumentException("A development branch is required.", nameof(branchName));
        if (!devCompletion && branchName is not null)
            throw new ArgumentException("A branch can only be recorded when development completes.", nameof(branchName));
        if (branchName is { Length: > 1024 }) throw new ArgumentException("Branch name is too long.", nameof(branchName));

        if (acceptanceCriteria is not null && !(expected == StoryStatus.PmInProgress && next == StoryStatus.DevInProgress))
            throw new ArgumentException("Acceptance criteria can only be recorded when planning completes.", nameof(acceptanceCriteria));
        if (commitSha is not null && !devCompletion)
            throw new ArgumentException("A commit can only be recorded when development completes.", nameof(commitSha));
        if (commitSha is { Length: > 64 }) throw new ArgumentException("Commit identifier is too long.", nameof(commitSha));

        var now = timeProvider.GetUtcNow();
        var increment = expected == StoryStatus.QaInProgress && next == StoryStatus.DevInProgress ? 1 : 0;
        var updated = await repository.UpdateStateAsync(id, expected, next, handoffNotes, branchName,
            acceptanceCriteria, commitSha, increment, now, cancellationToken);
        if (!updated)
            throw new InvalidOperationException($"Story {id} does not exist or is no longer in status {expected}.");
    }
}
