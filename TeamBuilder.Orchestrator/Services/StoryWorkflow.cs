using TeamBuilder.Data.Enums;
using TeamBuilder.Orchestrator.Contracts;

namespace TeamBuilder.Orchestrator.Services;

public sealed class StoryWorkflow(IStoryService stories, IStoryAgentExecutor agents, ILogger<StoryWorkflow> logger) : IStoryWorkflow
{
    private const int MaxQaAttempts = 5;

    public async Task ExecuteAsync(Guid storyId, CancellationToken cancellationToken = default)
    {
        agents.EnsureAvailable();
        await stories.TransitionAsync(storyId, StoryStatus.ReadyForPm, StoryStatus.PmInProgress, cancellationToken: cancellationToken);
        var active = StoryStatus.PmInProgress;
        try
        {
            var pm = await agents.RunPmAsync(await stories.GetAsync(storyId, cancellationToken), cancellationToken);
            var next = pm.Ready ? StoryStatus.DevInProgress : StoryStatus.PmBlocked;
            await stories.TransitionAsync(storyId, active, next, handoffNotes: pm.Handoff, cancellationToken: cancellationToken);
            if (!pm.Ready) return;
            active = next;
            string? feedback = null;
            for (var attempt = 1; attempt <= MaxQaAttempts; attempt++)
            {
                var dev = await agents.RunDevAsync(await stories.GetAsync(storyId, cancellationToken), feedback, cancellationToken);
                await stories.TransitionAsync(storyId, active, StoryStatus.QaInProgress, handoffNotes: dev.HandoffNotes, branchName: dev.BranchName, cancellationToken: cancellationToken);
                active = StoryStatus.QaInProgress;
                var qa = await agents.RunQaAsync(await stories.GetAsync(storyId, cancellationToken), cancellationToken);
                if (string.IsNullOrWhiteSpace(qa.Feedback))
                    throw new InvalidOperationException("QA handoff notes are required.");
                if (qa.Passed)
                {
                    await stories.TransitionAsync(storyId, active, StoryStatus.QaInProgress, handoffNotes: qa.Feedback, cancellationToken: cancellationToken);
                    await agents.CreatePullRequestAsync(await stories.GetAsync(storyId, cancellationToken), cancellationToken);
                    await stories.TransitionAsync(storyId, active, StoryStatus.AwaitingReview, handoffNotes: qa.Feedback, cancellationToken: cancellationToken);
                    return;
                }
                if (attempt == MaxQaAttempts)
                {
                    await stories.TransitionAsync(storyId, active, StoryStatus.QaBlocked, handoffNotes: qa.Feedback, cancellationToken: cancellationToken);
                    return;
                }
                feedback = qa.Feedback;
                await stories.TransitionAsync(storyId, active, StoryStatus.DevInProgress, handoffNotes: feedback, cancellationToken: cancellationToken);
                active = StoryStatus.DevInProgress;
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            logger.LogWarning("Story {StoryId} was cancelled while in {Status}.", storyId, active);
            throw;
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "Story {StoryId} failed while in {Status}.", storyId, active);
            try
            {
                await stories.TransitionAsync(storyId, active, StoryStatus.Failed, cancellationToken: CancellationToken.None);
            }
            catch (Exception updateError)
            {
                logger.LogError(updateError, "Could not record failure for story {StoryId}.", storyId);
                throw new AggregateException("Story execution and failure-state persistence both failed.", ex, updateError);
            }
            throw;
        }
    }
}
