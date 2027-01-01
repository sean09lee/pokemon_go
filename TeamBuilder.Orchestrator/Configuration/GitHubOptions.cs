namespace TeamBuilder.Orchestrator.Configuration;

public sealed record GitHubOptions(
    string Owner,
    string Repository,
    string BaseBranch,
    string WorkflowFile,
    string WorkflowRef,
    TimeSpan AgentTimeout)
{
    public static GitHubOptions From(IConfiguration configuration)
    {
        string Required(string key) => configuration[key] is { Length: > 0 } value
            ? value
            : throw new InvalidOperationException($"Configure {key}.");
        string Optional(string key, string fallback) => configuration[key] is { Length: > 0 } value ? value : fallback;

        var minutes = int.TryParse(configuration["Orchestrator:AgentTimeoutMinutes"], out var configured) && configured > 0
            ? configured
            : 180;
        return new GitHubOptions(
            Required("GitHub:Owner"),
            Required("GitHub:Repository"),
            Optional("GitHub:BaseBranch", "develop"),
            Optional("GitHub:WorkflowFile", "agent-step.yml"),
            Optional("GitHub:WorkflowRef", "main"),
            TimeSpan.FromMinutes(minutes));
    }
}
