using System.Diagnostics.CodeAnalysis;
using System.Text.Encodings.Web;
using System.Text.Json;
using TeamBuilder.Data.Contracts;
using TeamBuilder.Data.Entities;
using TeamBuilder.Data.Enums;
using TeamBuilder.Orchestrator.Configuration;
using TeamBuilder.Orchestrator.Contracts;
using TeamBuilder.Orchestrator.Models;

namespace TeamBuilder.Orchestrator.Services;

/// <summary>
/// Owns the PM, Developer and QA handoffs. Each tick is short and resumable: all progress lives in the
/// story record, and the claim token identifies the outstanding agent workflow run.
/// </summary>
public sealed class StoryCoordinator(
    IStoryRepository repository,
    IStoryService stories,
    IGitHubClient github,
    GitHubOptions options,
    TimeProvider timeProvider,
    ILogger<StoryCoordinator> logger) : IStoryCoordinator
{
    public const string ReadyLabel = "ready-for-pm";
    public const string BlockedLabel = "agent-blocked";
    public const string FailedLabel = "agent-failed";
    public const string ReviewLabel = "awaiting-review";
    private const int MaxQaAttempts = 5;
    private static readonly string[] PriorityLabels = ["priority:high", "priority:medium", "priority:low"];
    private static readonly JsonSerializerOptions ContextJson = new(JsonSerializerDefaults.Web)
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
    };

    public async Task<string> TickAsync(CancellationToken cancellationToken = default)
    {
        var story = await repository.GetActiveAsync(options.Owner, options.Repository, cancellationToken)
            ?? await IntakeAsync(cancellationToken);
        if (story is null) return "No eligible stories.";

        if (story.Status == StoryStatus.ReadyForPm)
        {
            await github.RemoveLabelAsync(story.IssueNumber, ReadyLabel, cancellationToken);
            await stories.TransitionAsync(story.Id, StoryStatus.ReadyForPm, StoryStatus.PmInProgress, cancellationToken: cancellationToken);
            story = await stories.GetAsync(story.Id, cancellationToken);
        }

        return story.ClaimToken is null
            ? await DispatchAsync(story, cancellationToken)
            : await ReconcileAsync(story, cancellationToken);
    }

    private async Task<Story?> IntakeAsync(CancellationToken cancellationToken)
    {
        var issues = await github.ListOpenIssuesAsync($"story,{ReadyLabel}", cancellationToken);
        var eligible = issues
            .Select(issue => (Issue: issue, Ranks: PriorityLabels
                .Select((label, rank) => (label, rank))
                .Where(item => issue.Labels.Contains(item.label, StringComparer.OrdinalIgnoreCase))
                .Select(item => item.rank)
                .ToArray()))
            .Where(item => item.Ranks.Length == 1)
            .OrderBy(item => item.Ranks[0])
            .ThenBy(item => item.Issue.CreatedAt)
            .ThenBy(item => item.Issue.Number);

        foreach (var (issue, ranks) in eligible)
        {
            var priority = Enum.Parse<StoryPriority>(PriorityLabels[ranks[0]]["priority:".Length..], true);
            var title = Truncate(issue.Title, 256);
            var existing = await repository.FindByIssueAsync(options.Owner, options.Repository, issue.Number, cancellationToken);
            var now = timeProvider.GetUtcNow();
            if (existing is null)
            {
                var story = new Story
                {
                    Id = Guid.NewGuid(),
                    RepositoryOwner = options.Owner,
                    RepositoryName = options.Repository,
                    IssueNumber = issue.Number,
                    IssueUrl = issue.Url,
                    Title = title,
                    Body = issue.Body,
                    Priority = priority,
                    Status = StoryStatus.ReadyForPm,
                    CreatedAt = now,
                    UpdatedAt = now
                };
                await repository.AddAsync(story, cancellationToken);
                return story;
            }

            // Re-adding the ready label retries a story that stopped.
            if (existing.Status is StoryStatus.PmBlocked or StoryStatus.QaBlocked or StoryStatus.Failed &&
                await repository.RequeueAsync(existing.Id, existing.Status, title, issue.Body, priority, now, cancellationToken))
            {
                await github.RemoveLabelAsync(issue.Number, BlockedLabel, cancellationToken);
                await github.RemoveLabelAsync(issue.Number, FailedLabel, cancellationToken);
                return await stories.GetAsync(existing.Id, cancellationToken);
            }
        }

        return null;
    }

    private async Task<string> DispatchAsync(Story story, CancellationToken cancellationToken)
    {
        var role = RoleFor(story.Status);
        var token = Guid.NewGuid();
        var expiresAt = timeProvider.GetUtcNow().Add(options.AgentTimeout);
        if (!await repository.TryClaimAsync(story.Id, story.Status, token, expiresAt, cancellationToken))
            return $"Issue #{story.IssueNumber} was claimed by another tick.";

        var context = new
        {
            title = story.Title,
            url = story.IssueUrl,
            body = Truncate(story.Body, 20000),
            acceptanceCriteria = Truncate(story.AcceptanceCriteria, 20000),
            handoffNotes = role == "pm" ? null : Truncate(story.HandoffNotes, 15000),
            revision = story.RevisionCount,
            commitSha = story.CommitSha
        };
        try
        {
            await github.DispatchWorkflowAsync(new Dictionary<string, string>
            {
                ["role"] = role,
                ["dispatch_id"] = token.ToString("N"),
                ["issue_number"] = story.IssueNumber.ToString(),
                ["branch"] = story.BranchName ?? $"stories/issue-{story.IssueNumber}",
                ["base_branch"] = options.BaseBranch,
                ["context"] = JsonSerializer.Serialize(context, ContextJson)
            }, cancellationToken);
        }
        catch
        {
            await repository.ReleaseClaimAsync(story.Id, token, CancellationToken.None);
            throw;
        }

        return $"Issue #{story.IssueNumber}: started the {role} agent.";
    }

    private async Task<string> ReconcileAsync(Story story, CancellationToken cancellationToken)
    {
        var dispatchId = story.ClaimToken!.Value.ToString("N");
        var expired = timeProvider.GetUtcNow() >= story.ClaimExpiresAt;
        var run = await github.FindRunAsync(dispatchId, cancellationToken);
        if (run is null || run.Status != "completed")
        {
            if (!expired) return $"Issue #{story.IssueNumber}: waiting for the {RoleFor(story.Status)} agent.";
            if (run is not null) await github.CancelRunAsync(run.Id, cancellationToken);
            return await FailAsync(story, "The agent run timed out. Check that the self-hosted runner is online.", run?.Url, cancellationToken);
        }

        if (run.Conclusion != "success")
            return await FailAsync(story, $"The agent run ended with '{run.Conclusion}'.", run.Url, cancellationToken);

        try
        {
            var result = await github.DownloadResultAsync(run.Id, cancellationToken);
            if (result.DispatchId != dispatchId || result.Role != RoleFor(story.Status) || string.IsNullOrWhiteSpace(result.Notes))
                throw new InvalidDataException("The agent result does not match the dispatched step or has no notes.");
            await ApplyAsync(story, result, run, cancellationToken);
        }
        catch (InvalidDataException ex)
        {
            return await FailAsync(story, ex.Message, run.Url, cancellationToken);
        }
        catch (Exception ex) when (expired && ex is not OperationCanceledException)
        {
            logger.LogError(ex, "Could not apply the agent result for story {StoryId}.", story.Id);
            return await FailAsync(story, "The agent result could not be applied before the step timed out.", run.Url, cancellationToken);
        }

        var updated = await stories.GetAsync(story.Id, cancellationToken);
        return updated.Status is StoryStatus.DevInProgress or StoryStatus.QaInProgress
            ? await DispatchAsync(updated, cancellationToken)
            : $"Issue #{updated.IssueNumber}: {updated.Status}.";
    }

    private async Task ApplyAsync(Story story, AgentResult result, AgentRun run, CancellationToken cancellationToken)
    {
        var notes = Truncate(result.Notes, 30000);
        Task Comment(string heading) => github.EnsureCommentAsync(story.IssueNumber,
            $"<!-- orchestrator:{result.DispatchId} -->", $"## {heading}\n\n{notes}\n\n[Agent run]({run.Url})", cancellationToken);

        switch (story.Status)
        {
            case StoryStatus.PmInProgress when result.Passed:
                await Comment("PM handoff");
                await stories.TransitionAsync(story.Id, story.Status, StoryStatus.DevInProgress, notes,
                    acceptanceCriteria: notes, cancellationToken: cancellationToken);
                break;

            case StoryStatus.PmInProgress:
                await Comment($"PM blocked - answer the questions, then add `{ReadyLabel}` again");
                await github.AddLabelAsync(story.IssueNumber, BlockedLabel, cancellationToken);
                await stories.TransitionAsync(story.Id, story.Status, StoryStatus.PmBlocked, notes, cancellationToken: cancellationToken);
                break;

            case StoryStatus.DevInProgress when result.Passed:
                if (string.IsNullOrWhiteSpace(result.CommitSha))
                    throw new InvalidDataException("The Developer result has no commit.");
                await Comment("Developer handoff");
                await stories.TransitionAsync(story.Id, story.Status, StoryStatus.QaInProgress, notes,
                    branchName: story.BranchName ?? $"stories/issue-{story.IssueNumber}",
                    commitSha: result.CommitSha, cancellationToken: cancellationToken);
                break;

            case StoryStatus.DevInProgress:
                throw new InvalidDataException($"The Developer agent could not complete the story: {notes}");

            case StoryStatus.QaInProgress when result.Passed:
                if (await github.GetBranchHeadAsync(story.BranchName!, cancellationToken) != story.CommitSha)
                    throw new InvalidDataException("The story branch changed after QA tested it.");
                await Comment("QA passed");
                var pullRequest = await github.EnsurePullRequestAsync(story.BranchName!, Truncate(story.Title, 256),
                    $"Story: #{story.IssueNumber}\nTested commit: {story.CommitSha}\n\n## Acceptance criteria\n\n{Truncate(story.AcceptanceCriteria, 25000)}\n\n## QA report\n\n{notes}",
                    cancellationToken);
                await github.EnsureCommentAsync(story.IssueNumber, $"<!-- orchestrator:pr:{result.DispatchId} -->",
                    $"Pull request ready for human review: {pullRequest}", cancellationToken);
                await github.AddLabelAsync(story.IssueNumber, ReviewLabel, cancellationToken);
                await stories.TransitionAsync(story.Id, story.Status, StoryStatus.AwaitingReview, notes, cancellationToken: cancellationToken);
                break;

            case StoryStatus.QaInProgress when story.RevisionCount + 1 >= MaxQaAttempts:
                await Comment($"QA failed {MaxQaAttempts} times - a person needs to take over");
                await github.AddLabelAsync(story.IssueNumber, BlockedLabel, cancellationToken);
                await stories.TransitionAsync(story.Id, story.Status, StoryStatus.QaBlocked, notes, cancellationToken: cancellationToken);
                break;

            case StoryStatus.QaInProgress:
                await Comment("QA feedback");
                await stories.TransitionAsync(story.Id, story.Status, StoryStatus.DevInProgress, notes, cancellationToken: cancellationToken);
                break;
        }
    }

    private async Task<string> FailAsync(Story story, string reason, string? runUrl, CancellationToken cancellationToken)
    {
        var link = runUrl is null ? string.Empty : $"\n\n[Agent run]({runUrl})";
        await github.EnsureCommentAsync(story.IssueNumber, $"<!-- orchestrator:failed:{story.ClaimToken:N} -->",
            $"## Automation stopped\n\n{Truncate(reason, 30000)}{link}\n\nAdd `{ReadyLabel}` again to retry.", cancellationToken);
        await github.AddLabelAsync(story.IssueNumber, FailedLabel, cancellationToken);
        await stories.TransitionAsync(story.Id, story.Status, StoryStatus.Failed, cancellationToken: cancellationToken);
        return $"Issue #{story.IssueNumber}: failed.";
    }

    private static string RoleFor(StoryStatus status) => status switch
    {
        StoryStatus.PmInProgress => "pm",
        StoryStatus.DevInProgress => "dev",
        StoryStatus.QaInProgress => "qa",
        _ => throw new InvalidOperationException($"No agent handles status {status}.")
    };

    [return: NotNullIfNotNull(nameof(value))]
    private static string? Truncate(string? value, int length) =>
        value is null || value.Length <= length ? value : value[..length];
}
