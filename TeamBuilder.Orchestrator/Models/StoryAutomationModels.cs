namespace TeamBuilder.Orchestrator.Models;

public sealed record GitHubIssue(long Number, string Url, string Title, string? Body, IReadOnlyList<string> Labels, DateTimeOffset CreatedAt);

public sealed record AgentRun(long Id, string Status, string? Conclusion, string Url);

/// <summary>Contract of result.json produced by the agent-step workflow.</summary>
public sealed record AgentResult(string? DispatchId, string? Role, bool Passed, string? Notes, string? CommitSha);
