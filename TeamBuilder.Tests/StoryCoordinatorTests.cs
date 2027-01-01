using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging.Abstractions;
using TeamBuilder.Data.Context;
using TeamBuilder.Data.Enums;
using TeamBuilder.Data.Repositories;
using TeamBuilder.Orchestrator.Configuration;
using TeamBuilder.Orchestrator.Contracts;
using TeamBuilder.Orchestrator.Models;
using TeamBuilder.Orchestrator.Services;

namespace TeamBuilder.Tests;

public class StoryCoordinatorTests
{
    private static CancellationToken Token => TestContext.Current.CancellationToken;

    [Fact]
    public async Task TicksHandOffFromPmThroughQaRevisionToPullRequest()
    {
        await using var fixture = await Fixture.CreateAsync();
        var github = fixture.GitHub;
        github.Issues.Add(Issue(7, "priority:low"));
        github.Issues.Add(Issue(9, "priority:high"));

        Assert.Contains("started the pm agent", await fixture.TickAsync());
        Assert.Equal("9", github.Dispatched[^1]["issue_number"]);
        Assert.Contains("ready-for-pm", github.RemovedLabels);
        Assert.Contains("waiting", await fixture.TickAsync());

        github.Complete(passed: true, "criteria");
        Assert.Contains("started the dev agent", await fixture.TickAsync());
        Assert.Contains("criteria", github.Dispatched[^1]["context"]);

        github.Complete(passed: true, "dev notes", "sha1");
        Assert.Contains("started the qa agent", await fixture.TickAsync());

        github.Complete(passed: false, "fix the tests");
        Assert.Contains("started the dev agent", await fixture.TickAsync());
        Assert.Contains("fix the tests", github.Dispatched[^1]["context"]);

        github.Complete(passed: true, "fixed", "sha2");
        await fixture.TickAsync();
        github.BranchHead = "sha2";
        github.Complete(passed: true, "all good");
        Assert.Contains("AwaitingReview", await fixture.TickAsync());

        var story = await fixture.StoryAsync(9);
        Assert.Equal(StoryStatus.AwaitingReview, story.Status);
        Assert.Equal("stories/issue-9", story.BranchName);
        Assert.Equal("criteria", story.AcceptanceCriteria);
        Assert.Equal(1, story.RevisionCount);
        Assert.Null(story.ClaimToken);
        Assert.Equal(["stories/issue-9"], github.PullRequests);
    }

    [Fact]
    public async Task BlockedStoryIsRetriedOnlyWhenReadyLabelIsAddedAgain()
    {
        await using var fixture = await Fixture.CreateAsync();
        fixture.GitHub.Issues.Add(Issue(1, "priority:medium"));
        await fixture.TickAsync();
        fixture.GitHub.Complete(passed: false, "which team size?");
        await fixture.TickAsync();

        Assert.Equal(StoryStatus.PmBlocked, (await fixture.StoryAsync(1)).Status);
        Assert.Contains("agent-blocked", fixture.GitHub.AddedLabels);
        fixture.GitHub.Issues.Clear();
        Assert.Equal("No eligible stories.", await fixture.TickAsync());

        fixture.GitHub.Issues.Add(Issue(1, "priority:medium"));
        Assert.Contains("started the pm agent", await fixture.TickAsync());
    }

    [Fact]
    public async Task IssuesWithoutExactlyOnePriorityAreSkipped()
    {
        await using var fixture = await Fixture.CreateAsync();
        fixture.GitHub.Issues.Add(Issue(1));
        fixture.GitHub.Issues.Add(Issue(2, "priority:high", "priority:low"));

        Assert.Equal("No eligible stories.", await fixture.TickAsync());
        Assert.Empty(fixture.GitHub.Dispatched);
    }

    [Theory]
    [InlineData("failure")]
    [InlineData("timeout")]
    public async Task FailedOrStalledRunStopsTheStory(string mode)
    {
        await using var fixture = await Fixture.CreateAsync();
        fixture.GitHub.Issues.Add(Issue(1, "priority:high"));
        await fixture.TickAsync();
        if (mode == "failure") fixture.GitHub.Run = new AgentRun(1, "completed", "failure", "url");
        else fixture.Clock.Advance(TimeSpan.FromHours(4));

        Assert.Contains("failed", await fixture.TickAsync());
        Assert.Equal(StoryStatus.Failed, (await fixture.StoryAsync(1)).Status);
        Assert.Contains("agent-failed", fixture.GitHub.AddedLabels);
    }

    [Fact]
    public async Task DispatchErrorReleasesTheClaimForTheNextTick()
    {
        await using var fixture = await Fixture.CreateAsync();
        fixture.GitHub.Issues.Add(Issue(1, "priority:high"));
        fixture.GitHub.FailDispatch = true;
        await Assert.ThrowsAsync<HttpRequestException>(fixture.TickAsync);
        Assert.Null((await fixture.StoryAsync(1)).ClaimToken);

        fixture.GitHub.FailDispatch = false;
        Assert.Contains("started the pm agent", await fixture.TickAsync());
    }

    [Fact]
    public async Task ChangedBranchAfterQaDoesNotCreatePullRequest()
    {
        await using var fixture = await Fixture.CreateAsync();
        fixture.GitHub.Issues.Add(Issue(1, "priority:high"));
        await fixture.TickAsync();
        fixture.GitHub.Complete(passed: true, "criteria");
        await fixture.TickAsync();
        fixture.GitHub.Complete(passed: true, "dev notes", "tested");
        await fixture.TickAsync();
        fixture.GitHub.BranchHead = "different";
        fixture.GitHub.Complete(passed: true, "good");

        Assert.Contains("failed", await fixture.TickAsync());
        Assert.Empty(fixture.GitHub.PullRequests);
    }

    [Fact]
    public async Task QaStopsAfterFiveFailedAttempts()
    {
        await using var fixture = await Fixture.CreateAsync();
        fixture.GitHub.Issues.Add(Issue(1, "priority:high"));
        await fixture.TickAsync();
        fixture.GitHub.Complete(passed: true, "criteria");
        await fixture.TickAsync();
        for (var attempt = 0; attempt < 5; attempt++)
        {
            fixture.GitHub.Complete(passed: true, "dev notes", "sha");
            await fixture.TickAsync();
            fixture.GitHub.Complete(passed: false, "still broken");
            await fixture.TickAsync();
        }

        var story = await fixture.StoryAsync(1);
        Assert.Equal(StoryStatus.QaBlocked, story.Status);
        Assert.Equal(4, story.RevisionCount);
        Assert.Empty(fixture.GitHub.PullRequests);
    }

    [Fact]
    public async Task TransitionsRejectStaleStateAndMissingHandoffOrBranch()
    {
        await using var fixture = await Fixture.CreateAsync();
        fixture.GitHub.Issues.Add(Issue(1, "priority:high"));
        await fixture.TickAsync();
        var id = (await fixture.StoryAsync(1)).Id;
        var service = fixture.Service;

        await Assert.ThrowsAsync<InvalidOperationException>(() => service.TransitionAsync(id, StoryStatus.ReadyForPm, StoryStatus.PmInProgress, cancellationToken: Token));
        await Assert.ThrowsAsync<ArgumentException>(() => service.TransitionAsync(id, StoryStatus.PmInProgress, StoryStatus.DevInProgress, cancellationToken: Token));
        await service.TransitionAsync(id, StoryStatus.PmInProgress, StoryStatus.DevInProgress, "ready", cancellationToken: Token);
        await Assert.ThrowsAsync<ArgumentException>(() => service.TransitionAsync(id, StoryStatus.DevInProgress, StoryStatus.QaInProgress, "notes", cancellationToken: Token));
        Assert.Equal(StoryStatus.DevInProgress, (await fixture.StoryAsync(1)).Status);
    }

    private static GitHubIssue Issue(long number, params string[] labels) =>
        new(number, $"https://example.test/{number}", $"Story {number}", "body", ["story", "ready-for-pm", .. labels],
            DateTimeOffset.UnixEpoch.AddMinutes(number));

    private sealed class TestClock : TimeProvider
    {
        private DateTimeOffset _now = DateTimeOffset.UtcNow;
        public override DateTimeOffset GetUtcNow() => _now;
        public void Advance(TimeSpan time) => _now += time;
    }

    private sealed class FakeGitHub : IGitHubClient
    {
        private AgentResult? _result;
        public List<GitHubIssue> Issues { get; } = [];
        public List<IReadOnlyDictionary<string, string>> Dispatched { get; } = [];
        public List<string> AddedLabels { get; } = [];
        public List<string> RemovedLabels { get; } = [];
        public List<string> PullRequests { get; } = [];
        public AgentRun? Run { get; set; }
        public string? BranchHead { get; set; }
        public bool FailDispatch { get; set; }

        public void Complete(bool passed, string notes, string? commit = null)
        {
            var dispatch = Dispatched[^1];
            _result = new AgentResult(dispatch["dispatch_id"], dispatch["role"], passed, notes, commit);
            Run = new AgentRun(1, "completed", "success", "url");
        }

        public Task<IReadOnlyList<GitHubIssue>> ListOpenIssuesAsync(string labels, CancellationToken cancellationToken) =>
            Task.FromResult<IReadOnlyList<GitHubIssue>>(Issues);
        public Task AddLabelAsync(long issueNumber, string label, CancellationToken cancellationToken)
        {
            AddedLabels.Add(label);
            return Task.CompletedTask;
        }
        public Task RemoveLabelAsync(long issueNumber, string label, CancellationToken cancellationToken)
        {
            RemovedLabels.Add(label);
            return Task.CompletedTask;
        }
        public Task EnsureCommentAsync(long issueNumber, string marker, string body, CancellationToken cancellationToken) => Task.CompletedTask;
        public Task DispatchWorkflowAsync(IReadOnlyDictionary<string, string> inputs, CancellationToken cancellationToken)
        {
            if (FailDispatch) throw new HttpRequestException("dispatch failed");
            Dispatched.Add(inputs);
            Run = null;
            return Task.CompletedTask;
        }
        public Task<AgentRun?> FindRunAsync(string dispatchId, CancellationToken cancellationToken) => Task.FromResult(Run);
        public Task CancelRunAsync(long runId, CancellationToken cancellationToken) => Task.CompletedTask;
        public Task<AgentResult> DownloadResultAsync(long runId, CancellationToken cancellationToken) => Task.FromResult(_result!);
        public Task<string?> GetBranchHeadAsync(string branch, CancellationToken cancellationToken) => Task.FromResult(BranchHead);
        public Task<string> EnsurePullRequestAsync(string branch, string title, string body, CancellationToken cancellationToken)
        {
            PullRequests.Add(branch);
            return Task.FromResult("https://example.test/pr/1");
        }
    }

    private sealed class Fixture : IAsyncDisposable
    {
        private readonly SqliteConnection _connection;
        private readonly ApplicationContext _db;
        private readonly StoryCoordinator _coordinator;
        public FakeGitHub GitHub { get; } = new();
        public TestClock Clock { get; } = new();
        public StoryService Service { get; }

        private Fixture(SqliteConnection connection, ApplicationContext db)
        {
            _connection = connection;
            _db = db;
            var repository = new StoryRepository(db);
            Service = new StoryService(repository, Clock);
            var options = new GitHubOptions("owner", "repo", "develop", "agent-step.yml", "main", TimeSpan.FromHours(3));
            _coordinator = new StoryCoordinator(repository, Service, GitHub, options, Clock, NullLogger<StoryCoordinator>.Instance);
        }

        public static async Task<Fixture> CreateAsync()
        {
            var connection = new SqliteConnection("Data Source=:memory:");
            await connection.OpenAsync(Token);
            var db = new ApplicationContext(new DbContextOptionsBuilder<ApplicationContext>().UseSqlite(connection).Options);
            await db.Database.EnsureCreatedAsync(Token);
            return new Fixture(connection, db);
        }

        public Task<string> TickAsync() => _coordinator.TickAsync(Token);

        public Task<Data.Entities.Story> StoryAsync(long issueNumber) =>
            _db.Stories.AsNoTracking().SingleAsync(story => story.IssueNumber == issueNumber, Token);

        public async ValueTask DisposeAsync()
        {
            await _db.DisposeAsync();
            await _connection.DisposeAsync();
        }
    }
}
