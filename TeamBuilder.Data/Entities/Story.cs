using TeamBuilder.Data.Enums;

namespace TeamBuilder.Data.Entities;

public class Story
{
    public Guid Id { get; set; }
    public string RepositoryOwner { get; set; } = string.Empty;
    public string RepositoryName { get; set; } = string.Empty;
    public long IssueNumber { get; set; }
    public string IssueUrl { get; set; } = string.Empty;
    public string Title { get; set; } = string.Empty;
    public string? Body { get; set; }
    public string? BranchName { get; set; }
    public StoryPriority Priority { get; set; }
    public StoryStatus Status { get; set; }
    public string? HandoffNotes { get; set; }
    public string? AcceptanceCriteria { get; set; }
    public string? CommitSha { get; set; }
    public int RevisionCount { get; set; }
    public Guid? ClaimToken { get; set; }
    public DateTimeOffset? ClaimExpiresAt { get; set; }
    public DateTimeOffset CreatedAt { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }
}
