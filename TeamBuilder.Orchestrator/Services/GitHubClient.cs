using System.IO.Compression;
using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using TeamBuilder.Orchestrator.Configuration;
using TeamBuilder.Orchestrator.Contracts;
using TeamBuilder.Orchestrator.Models;

namespace TeamBuilder.Orchestrator.Services;

public sealed class GitHubClient(HttpClient http, GitHubOptions options, OrchestratorSecrets secrets) : IGitHubClient
{
    private const int PageSize = 100;
    private const int MaxResultBytes = 1024 * 1024;
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    private string Repo => $"https://api.github.com/repos/{options.Owner}/{options.Repository}";

    public async Task<IReadOnlyList<GitHubIssue>> ListOpenIssuesAsync(string labels, CancellationToken cancellationToken)
    {
        var items = await GetAllAsync($"{Repo}/issues?state=open&labels={Uri.EscapeDataString(labels)}&sort=created&direction=asc", cancellationToken);
        return items
            .Where(item => !item.TryGetProperty("pull_request", out _))
            .Select(item => new GitHubIssue(
                item.GetProperty("number").GetInt64(),
                item.GetProperty("html_url").GetString()!,
                item.GetProperty("title").GetString()!,
                item.GetProperty("body").GetString(),
                [.. item.GetProperty("labels").EnumerateArray().Select(label => label.GetProperty("name").GetString()!)],
                item.GetProperty("created_at").GetDateTimeOffset()))
            .ToList();
    }

    public async Task AddLabelAsync(long issueNumber, string label, CancellationToken cancellationToken)
    {
        using var response = await SendAsync(HttpMethod.Post, $"{Repo}/issues/{issueNumber}/labels", new { labels = new[] { label } }, cancellationToken);
        await EnsureSuccessAsync(response, cancellationToken);
    }

    public async Task RemoveLabelAsync(long issueNumber, string label, CancellationToken cancellationToken)
    {
        using var response = await SendAsync(HttpMethod.Delete, $"{Repo}/issues/{issueNumber}/labels/{Uri.EscapeDataString(label)}", null, cancellationToken);
        if (response.StatusCode != HttpStatusCode.NotFound) await EnsureSuccessAsync(response, cancellationToken);
    }

    public async Task EnsureCommentAsync(long issueNumber, string marker, string body, CancellationToken cancellationToken)
    {
        var url = $"{Repo}/issues/{issueNumber}/comments";
        var comments = await GetAllAsync(url, cancellationToken);
        if (comments.Any(comment => comment.GetProperty("body").GetString()?.Contains(marker) == true)) return;
        using var response = await SendAsync(HttpMethod.Post, url, new { body = $"{marker}\n{body}" }, cancellationToken);
        await EnsureSuccessAsync(response, cancellationToken);
    }

    public async Task DispatchWorkflowAsync(IReadOnlyDictionary<string, string> inputs, CancellationToken cancellationToken)
    {
        using var response = await SendAsync(HttpMethod.Post, $"{Repo}/actions/workflows/{options.WorkflowFile}/dispatches",
            new { @ref = options.WorkflowRef, inputs }, cancellationToken);
        await EnsureSuccessAsync(response, cancellationToken);
    }

    public async Task<AgentRun?> FindRunAsync(string dispatchId, CancellationToken cancellationToken)
    {
        var result = await GetAsync($"{Repo}/actions/workflows/{options.WorkflowFile}/runs?event=workflow_dispatch&per_page={PageSize}", cancellationToken);
        foreach (var run in result.GetProperty("workflow_runs").EnumerateArray())
        {
            if (run.GetProperty("display_title").GetString()?.Contains(dispatchId, StringComparison.Ordinal) == true)
            {
                return new AgentRun(run.GetProperty("id").GetInt64(), run.GetProperty("status").GetString()!,
                    run.GetProperty("conclusion").GetString(), run.GetProperty("html_url").GetString()!);
            }
        }
        return null;
    }

    public async Task CancelRunAsync(long runId, CancellationToken cancellationToken)
    {
        using var response = await SendAsync(HttpMethod.Post, $"{Repo}/actions/runs/{runId}/cancel", null, cancellationToken);
        // 409 means the run already finished.
        if (response.StatusCode != HttpStatusCode.Conflict) await EnsureSuccessAsync(response, cancellationToken);
    }

    public async Task<AgentResult> DownloadResultAsync(long runId, CancellationToken cancellationToken)
    {
        var artifacts = await GetAsync($"{Repo}/actions/runs/{runId}/artifacts", cancellationToken);
        var artifact = artifacts.GetProperty("artifacts").EnumerateArray()
            .FirstOrDefault(item => item.GetProperty("name").GetString() == "agent-result");
        if (artifact.ValueKind == JsonValueKind.Undefined)
            throw new InvalidDataException("The agent run did not upload an agent-result artifact.");

        // HttpClient drops the Authorization header when following the redirect to artifact storage.
        using var response = await SendAsync(HttpMethod.Get, artifact.GetProperty("archive_download_url").GetString()!, null, cancellationToken);
        await EnsureSuccessAsync(response, cancellationToken);
        using var zip = new ZipArchive(new MemoryStream(await response.Content.ReadAsByteArrayAsync(cancellationToken)), ZipArchiveMode.Read);
        var entry = zip.GetEntry("result.json") ?? throw new InvalidDataException("The agent-result artifact has no result.json.");
        if (entry.Length > MaxResultBytes) throw new InvalidDataException("result.json is too large.");

        await using var stream = entry.Open();
        try
        {
            return await JsonSerializer.DeserializeAsync<AgentResult>(stream, Json, cancellationToken)
                ?? throw new InvalidDataException("result.json is empty.");
        }
        catch (JsonException ex)
        {
            throw new InvalidDataException("result.json is not valid JSON.", ex);
        }
    }

    public async Task<string?> GetBranchHeadAsync(string branch, CancellationToken cancellationToken)
    {
        using var response = await SendAsync(HttpMethod.Get, $"{Repo}/git/ref/heads/{branch}", null, cancellationToken);
        if (response.StatusCode == HttpStatusCode.NotFound) return null;
        await EnsureSuccessAsync(response, cancellationToken);
        var reference = await response.Content.ReadFromJsonAsync<JsonElement>(cancellationToken);
        return reference.GetProperty("object").GetProperty("sha").GetString();
    }

    public async Task<string> EnsurePullRequestAsync(string branch, string title, string body, CancellationToken cancellationToken)
    {
        var existing = await GetAsync($"{Repo}/pulls?state=open&head={Uri.EscapeDataString($"{options.Owner}:{branch}")}&base={Uri.EscapeDataString(options.BaseBranch)}", cancellationToken);
        if (existing.GetArrayLength() > 0) return existing[0].GetProperty("html_url").GetString()!;

        using var response = await SendAsync(HttpMethod.Post, $"{Repo}/pulls",
            new { title, body, head = branch, @base = options.BaseBranch }, cancellationToken);
        await EnsureSuccessAsync(response, cancellationToken);
        var created = await response.Content.ReadFromJsonAsync<JsonElement>(cancellationToken);
        return created.GetProperty("html_url").GetString()!;
    }

    private async Task<List<JsonElement>> GetAllAsync(string url, CancellationToken cancellationToken)
    {
        var items = new List<JsonElement>();
        var separator = url.Contains('?') ? '&' : '?';
        for (var page = 1; ; page++)
        {
            var result = await GetAsync($"{url}{separator}per_page={PageSize}&page={page}", cancellationToken);
            items.AddRange(result.EnumerateArray());
            if (result.GetArrayLength() < PageSize) return items;
        }
    }

    private async Task<JsonElement> GetAsync(string url, CancellationToken cancellationToken)
    {
        using var response = await SendAsync(HttpMethod.Get, url, null, cancellationToken);
        await EnsureSuccessAsync(response, cancellationToken);
        return await response.Content.ReadFromJsonAsync<JsonElement>(cancellationToken);
    }

    private async Task<HttpResponseMessage> SendAsync(HttpMethod method, string url, object? body, CancellationToken cancellationToken)
    {
        using var request = new HttpRequestMessage(method, url);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", secrets.GetGitHubToken());
        request.Headers.Accept.ParseAdd("application/vnd.github+json");
        request.Headers.UserAgent.ParseAdd("TeamBuilder-Orchestrator");
        request.Headers.Add("X-GitHub-Api-Version", "2022-11-28");
        if (body is not null) request.Content = JsonContent.Create(body);
        return await http.SendAsync(request, cancellationToken);
    }

    private static async Task EnsureSuccessAsync(HttpResponseMessage response, CancellationToken cancellationToken)
    {
        if (response.IsSuccessStatusCode) return;
        var details = await response.Content.ReadAsStringAsync(cancellationToken);
        throw new HttpRequestException(
            $"GitHub {response.RequestMessage?.Method} {response.RequestMessage?.RequestUri?.AbsolutePath} returned {(int)response.StatusCode}: {details[..Math.Min(details.Length, 500)]}",
            null, response.StatusCode);
    }
}
