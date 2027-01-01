using System.IO.Compression;
using System.Net;
using System.Text;
using Microsoft.Extensions.Configuration;
using TeamBuilder.Orchestrator.Configuration;
using TeamBuilder.Orchestrator.Services;

namespace TeamBuilder.Tests;

public class GitHubClientTests
{
    private static CancellationToken Token => TestContext.Current.CancellationToken;

    [Fact]
    public async Task FindsTheRunForADispatchAndReadsItsArtifact()
    {
        var client = Client(request => request.RequestUri!.AbsolutePath switch
        {
            var path when path.EndsWith("/runs") => JsonResponse(
                """{"workflow_runs":[{"id":5,"display_title":"Agent qa abc123","status":"completed","conclusion":"success","html_url":"u"}]}"""),
            var path when path.EndsWith("/artifacts") => JsonResponse(
                """{"artifacts":[{"name":"agent-result","archive_download_url":"https://api.github.com/zip"}]}"""),
            _ => new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new ByteArrayContent(Zip("""{"dispatchId":"abc123","role":"qa","passed":true,"notes":"ok","commitSha":null}"""))
            }
        });

        var run = await client.FindRunAsync("abc123", Token);
        var result = await client.DownloadResultAsync(run!.Id, Token);

        Assert.Equal(5, run.Id);
        Assert.True(result.Passed);
        Assert.Equal("qa", result.Role);
        Assert.Null(await client.FindRunAsync("other", Token));
    }

    [Fact]
    public async Task ListsIssuesWithoutPullRequestsAndSendsTheToken()
    {
        string? authorization = null;
        var client = Client(request =>
        {
            authorization = request.Headers.Authorization?.ToString();
            return JsonResponse("""
                [{"number":1,"html_url":"u","title":"t","body":null,"labels":[{"name":"story"}],"created_at":"2026-01-01T00:00:00Z"},
                 {"number":2,"pull_request":{}}]
                """);
        });

        var issue = Assert.Single(await client.ListOpenIssuesAsync("story", Token));

        Assert.Equal(1, issue.Number);
        Assert.Equal("Bearer test-token", authorization);
    }

    [Fact]
    public async Task ExistingPullRequestIsReused()
    {
        var methods = new List<HttpMethod>();
        var client = Client(request =>
        {
            methods.Add(request.Method);
            return JsonResponse("""[{"html_url":"https://example.test/pr/1"}]""");
        });

        Assert.Equal("https://example.test/pr/1", await client.EnsurePullRequestAsync("stories/issue-1", "t", "b", Token));
        Assert.Equal([HttpMethod.Get], methods);
    }

    private static GitHubClient Client(Func<HttpRequestMessage, HttpResponseMessage> respond)
    {
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["GitHub:Token"] = "test-token"
        }).Build();
        var options = new GitHubOptions("owner", "repo", "develop", "agent-step.yml", "main", TimeSpan.FromHours(1));
        return new GitHubClient(new HttpClient(new Handler(respond)), options, new OrchestratorSecrets(configuration));
    }

    private static HttpResponseMessage JsonResponse(string json) =>
        new(HttpStatusCode.OK) { Content = new StringContent(json, Encoding.UTF8, "application/json") };

    private static byte[] Zip(string json)
    {
        using var stream = new MemoryStream();
        using (var zip = new ZipArchive(stream, ZipArchiveMode.Create, true))
        using (var writer = new StreamWriter(zip.CreateEntry("result.json").Open()))
        {
            writer.Write(json);
        }
        return stream.ToArray();
    }

    private sealed class Handler(Func<HttpRequestMessage, HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var response = respond(request);
            response.RequestMessage = request;
            return Task.FromResult(response);
        }
    }
}
