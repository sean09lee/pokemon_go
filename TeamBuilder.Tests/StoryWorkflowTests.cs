using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging.Abstractions;
using TeamBuilder.Data.Context;
using TeamBuilder.Data.Entities;
using TeamBuilder.Data.Enums;
using TeamBuilder.Data.Repositories;
using TeamBuilder.Orchestrator.Contracts;
using TeamBuilder.Orchestrator.Services;

namespace TeamBuilder.Tests;

public class StoryWorkflowTests
{
    private static readonly string[] expected = ["pm:PmInProgress", "dev:DevInProgress::PM requirements", "qa:QaInProgress:Dev notes", "dev:DevInProgress:fix tests:fix tests", "qa:QaInProgress:Dev notes", "pr:QaInProgress:passed"];
    private static readonly string[] expectedArray = ["pm:PmInProgress"];

    [Fact]
    public async Task WorkflowStoresHandoffBranchAndQaRevisionBeforePullRequest()
    {
        await using var fixture = await Fixture.CreateAsync();
        var agents = new FakeAgents { QaResults = new Queue<QaStoryResult>([new(false, "fix tests"), new(true, "passed")]) };
        await fixture.Workflow(agents).ExecuteAsync(fixture.Id, TestContext.Current.CancellationToken);
        var story = await fixture.Service.GetAsync(fixture.Id, TestContext.Current.CancellationToken);

        Assert.Equal(StoryStatus.AwaitingReview, story.Status);
        Assert.Equal("passed", story.HandoffNotes);
        Assert.Equal("stories/123", story.BranchName);
        Assert.Equal(1, story.RevisionCount);
        Assert.Equal(expected, agents.Calls);
    }

    [Fact]
    public async Task BlockedPmDoesNotRunDev()
    {
        await using var fixture = await Fixture.CreateAsync();
        var agents = new FakeAgents { PmReady = false };
        await fixture.Workflow(agents).ExecuteAsync(fixture.Id, TestContext.Current.CancellationToken);
        var story = await fixture.Service.GetAsync(fixture.Id, TestContext.Current.CancellationToken);
        Assert.Equal(StoryStatus.PmBlocked, story.Status);
        Assert.Equal("PM requirements", story.HandoffNotes);
        Assert.Equal(expectedArray, agents.Calls);
    }

    [Fact]
    public async Task QaFailureStopsAfterFiveAttempts()
    {
        await using var fixture = await Fixture.CreateAsync();
        var agents = new FakeAgents { QaResults = new Queue<QaStoryResult>(Enumerable.Repeat(new QaStoryResult(false, "fix"), 5)) };
        await fixture.Workflow(agents).ExecuteAsync(fixture.Id, TestContext.Current.CancellationToken);
        var story = await fixture.Service.GetAsync(fixture.Id, TestContext.Current.CancellationToken);
        Assert.Equal(StoryStatus.QaBlocked, story.Status);
        Assert.Equal("fix", story.HandoffNotes);
        Assert.Equal(4, story.RevisionCount);
        Assert.Equal(5, agents.Calls.Count(call => call.StartsWith("qa:")));
        Assert.DoesNotContain(agents.Calls, call => call.StartsWith("pr:"));
    }

    [Fact]
    public async Task PullRequestFailureKeepsQaNotesForHumanReview()
    {
        await using var fixture = await Fixture.CreateAsync();
        var agents = new FakeAgents { FailPullRequest = true };
        await Assert.ThrowsAsync<InvalidOperationException>(() => fixture.Workflow(agents).ExecuteAsync(fixture.Id, TestContext.Current.CancellationToken));
        var story = await fixture.Service.GetAsync(fixture.Id, TestContext.Current.CancellationToken);
        Assert.Equal(StoryStatus.Failed, story.Status);
        Assert.Equal("passed", story.HandoffNotes);
    }

    [Fact]
    public async Task EmptyQaNotesFailInsteadOfReportingACompletedHandoff()
    {
        await using var fixture = await Fixture.CreateAsync();
        var agents = new FakeAgents { QaResults = new Queue<QaStoryResult>([new(true, " ")]) };
        await Assert.ThrowsAsync<InvalidOperationException>(() => fixture.Workflow(agents).ExecuteAsync(fixture.Id, TestContext.Current.CancellationToken));
        var story = await fixture.Service.GetAsync(fixture.Id, TestContext.Current.CancellationToken);
        Assert.Equal(StoryStatus.Failed, story.Status);
        Assert.Equal("Dev notes", story.HandoffNotes);
        Assert.DoesNotContain(agents.Calls, call => call.StartsWith("pr:"));
    }

    [Fact]
    public async Task UnconfiguredAgentsFailBeforeChangingStory()
    {
        await using var fixture = await Fixture.CreateAsync();
        await Assert.ThrowsAsync<NotSupportedException>(() => fixture.Workflow(new UnconfiguredStoryAgentExecutor()).ExecuteAsync(fixture.Id, TestContext.Current.CancellationToken));
        Assert.Equal(StoryStatus.ReadyForPm, (await fixture.Service.GetAsync(fixture.Id, TestContext.Current.CancellationToken)).Status);
    }

    [Fact]
    public async Task AgentFailureMarksStoryFailedAndPropagates()
    {
        await using var fixture = await Fixture.CreateAsync();
        var agents = new FakeAgents { FailDev = true };
        await Assert.ThrowsAsync<InvalidOperationException>(() => fixture.Workflow(agents).ExecuteAsync(fixture.Id, TestContext.Current.CancellationToken));
        Assert.Equal(StoryStatus.Failed, (await fixture.Service.GetAsync(fixture.Id, TestContext.Current.CancellationToken)).Status);
    }

    [Fact]
    public async Task TransitionsRejectStaleStateAndMissingHandoffOrBranch()
    {
        await using var fixture = await Fixture.CreateAsync();
        var token = TestContext.Current.CancellationToken;
        await fixture.Service.TransitionAsync(fixture.Id, StoryStatus.ReadyForPm, StoryStatus.PmInProgress, cancellationToken: token);
        await Assert.ThrowsAsync<InvalidOperationException>(() => fixture.Service.TransitionAsync(fixture.Id, StoryStatus.ReadyForPm, StoryStatus.PmInProgress, cancellationToken: token));
        await Assert.ThrowsAsync<ArgumentException>(() => fixture.Service.TransitionAsync(fixture.Id, StoryStatus.PmInProgress, StoryStatus.DevInProgress, cancellationToken: token));
        await fixture.Service.TransitionAsync(fixture.Id, StoryStatus.PmInProgress, StoryStatus.DevInProgress, handoffNotes: "ready", cancellationToken: token);
        await Assert.ThrowsAsync<ArgumentException>(() => fixture.Service.TransitionAsync(fixture.Id, StoryStatus.DevInProgress, StoryStatus.QaInProgress, cancellationToken: token));
        await Assert.ThrowsAsync<ArgumentException>(() => fixture.Service.TransitionAsync(fixture.Id, StoryStatus.DevInProgress, StoryStatus.QaInProgress, branchName: "branch", cancellationToken: token));
        Assert.Equal(StoryStatus.DevInProgress, (await fixture.Service.GetAsync(fixture.Id, token)).Status);
    }

    private sealed class FakeAgents : IStoryAgentExecutor
    {
        public bool PmReady { get; init; } = true;
        public bool FailDev { get; init; }
        public bool FailPullRequest { get; init; }
        public Queue<QaStoryResult> QaResults { get; init; } = new([new(true, "passed")]);
        public List<string> Calls { get; } = [];
        public void EnsureAvailable() { }
        public Task<PmStoryResult> RunPmAsync(Story story, CancellationToken cancellationToken)
        {
            Calls.Add($"pm:{story.Status}");
            return Task.FromResult(new PmStoryResult(PmReady, "PM requirements"));
        }
        public Task<DevStoryResult> RunDevAsync(Story story, string? feedback, CancellationToken cancellationToken)
        {
            Calls.Add($"dev:{story.Status}:{feedback}:{story.HandoffNotes}");
            if (FailDev) throw new InvalidOperationException("Dev failed");
            return Task.FromResult(new DevStoryResult("stories/123", "Dev notes"));
        }
        public Task<QaStoryResult> RunQaAsync(Story story, CancellationToken cancellationToken)
        {
            Calls.Add($"qa:{story.Status}:{story.HandoffNotes}");
            return Task.FromResult(QaResults.Dequeue());
        }
        public Task CreatePullRequestAsync(Story story, CancellationToken cancellationToken)
        {
            Calls.Add($"pr:{story.Status}:{story.HandoffNotes}");
            if (FailPullRequest) throw new InvalidOperationException("PR failed");
            return Task.CompletedTask;
        }
    }

    private sealed class Fixture : IAsyncDisposable
    {
        private readonly SqliteConnection _connection;
        private readonly ApplicationContext _db;
        public Guid Id { get; } = Guid.NewGuid();
        public StoryService Service { get; }
        private Fixture(SqliteConnection connection, ApplicationContext db)
        {
            _connection = connection;
            _db = db;
            Service = new StoryService(new StoryRepository(db), TimeProvider.System);
        }
        public static async Task<Fixture> CreateAsync()
        {
            var connection = new SqliteConnection("Data Source=:memory:");
            await connection.OpenAsync(TestContext.Current.CancellationToken);
            var db = new ApplicationContext(new DbContextOptionsBuilder<ApplicationContext>().UseSqlite(connection).Options);
            await db.Database.EnsureCreatedAsync(TestContext.Current.CancellationToken);
            var fixture = new Fixture(connection, db);
            db.Stories.Add(new Story { Id = fixture.Id, RepositoryOwner = "owner", RepositoryName = "repo", IssueNumber = 123, IssueUrl = "https://example.test/123", Title = "Story", Status = StoryStatus.ReadyForPm, CreatedAt = DateTimeOffset.UtcNow, UpdatedAt = DateTimeOffset.UtcNow });
            await db.SaveChangesAsync(TestContext.Current.CancellationToken);
            db.ChangeTracker.Clear();
            return fixture;
        }
        public StoryWorkflow Workflow(IStoryAgentExecutor agents) => new(Service, agents, NullLogger<StoryWorkflow>.Instance);
        public async ValueTask DisposeAsync()
        {
            await _db.DisposeAsync();
            await _connection.DisposeAsync();
        }
    }
}
