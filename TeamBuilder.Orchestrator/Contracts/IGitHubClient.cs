using TeamBuilder.Orchestrator.Models;

namespace TeamBuilder.Orchestrator.Contracts;

public interface IGitHubClient
{
    Task<IReadOnlyList<GitHubIssue>> ListOpenIssuesAsync(string labels, CancellationToken cancellationToken);
    Task AddLabelAsync(long issueNumber, string label, CancellationToken cancellationToken);
    Task RemoveLabelAsync(long issueNumber, string label, CancellationToken cancellationToken);

    /// <summary>Posts a comment unless one containing the marker already exists.</summary>
    Task EnsureCommentAsync(long issueNumber, string marker, string body, CancellationToken cancellationToken);

    Task DispatchWorkflowAsync(IReadOnlyDictionary<string, string> inputs, CancellationToken cancellationToken);
    Task<AgentRun?> FindRunAsync(string dispatchId, CancellationToken cancellationToken);
    Task CancelRunAsync(long runId, CancellationToken cancellationToken);
    Task<AgentResult> DownloadResultAsync(long runId, CancellationToken cancellationToken);
    Task<string?> GetBranchHeadAsync(string branch, CancellationToken cancellationToken);
    Task<string> EnsurePullRequestAsync(string branch, string title, string body, CancellationToken cancellationToken);
}
