using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Configuration;
using TeamBuilder.Orchestrator.Contracts;
using TeamBuilder.Orchestrator.Factories;
using TeamBuilder.Orchestrator.Hosting;

namespace TeamBuilder.Tests;

public class OrchestratorInvocationHandlerTests
{
    [Fact]
    public async Task FeatureRequestCallsWorkflowAndReturnsItsResult()
    {
        var service = new FakeOrchestrator();
        var (status, json) = await InvokeAsync(service, "{\"operation\":\"feature\",\"message\":\"build a team\"}");

        Assert.Equal(StatusCodes.Status200OK, status);
        Assert.Equal("build a team", service.Feature);
        Assert.Equal("feature result", json.GetProperty("message").GetString());
        Assert.True(json.GetProperty("success").GetBoolean());
    }

    [Fact]
    public async Task TickRequestAdvancesTheStoryCoordinator()
    {
        var (status, json) = await InvokeAsync(new FakeOrchestrator(), "{\"operation\":\"tick\"}");

        Assert.Equal(StatusCodes.Status200OK, status);
        Assert.Equal("tick result", json.GetProperty("message").GetString());
    }

    [Fact]
    public async Task QueryRequestCallsTheSelectedAgent()
    {
        var service = new FakeOrchestrator();
        var (status, json) = await InvokeAsync(service, "{\"operation\":\"query\",\"agent\":\"qa\",\"query\":\"check this\"}");

        Assert.Equal(StatusCodes.Status200OK, status);
        Assert.Equal(("qa", "check this"), service.Query);
        Assert.Equal("query result", json.GetProperty("message").GetString());
    }

    [Theory]
    [InlineData("{")]
    [InlineData("{\"operation\":\"feature\",\"message\":\" \"}")]
    [InlineData("{\"operation\":\"query\",\"agent\":\"qa\"}")]
    public async Task InvalidInputReturnsBadRequestWithoutCallingAnAgent(string input)
    {
        var service = new FakeOrchestrator();
        var (status, json) = await InvokeAsync(service, input);

        Assert.Equal(StatusCodes.Status400BadRequest, status);
        Assert.False(string.IsNullOrWhiteSpace(json.GetProperty("error").GetString()));
        Assert.Null(service.Feature);
        Assert.Null(service.Query);
    }

    [Fact]
    public async Task UnsupportedContentTypeReturnsUnsupportedMediaType()
    {
        var (status, _) = await InvokeAsync(new FakeOrchestrator(), "hello", "text/plain");
        Assert.Equal(StatusCodes.Status415UnsupportedMediaType, status);
    }

    [Fact]
    public async Task UnknownAgentReturnsBadRequest()
    {
        var service = new FakeOrchestrator { QueryError = new UnknownAgentException("other") };
        var (status, json) = await InvokeAsync(service, "{\"operation\":\"query\",\"agent\":\"other\",\"query\":\"test\"}");

        Assert.Equal(StatusCodes.Status400BadRequest, status);
        Assert.Equal("Unknown agent: other", json.GetProperty("error").GetString());
    }

    [Fact]
    public async Task InternalArgumentErrorIsNotReportedAsInvalidInput()
    {
        var failure = new ArgumentException("model configuration error");
        var service = new FakeOrchestrator { QueryError = failure };

        var actual = await Assert.ThrowsAsync<ArgumentException>(() => InvokeAsync(service, "{\"operation\":\"query\",\"agent\":\"pm\",\"query\":\"test\"}"));
        Assert.Same(failure, actual);
    }

    [Fact]
    public void FoundryConfigurationMustIncludeBothEndpointAndModel()
    {
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["Foundry:ModelDeployment"] = "model"
        }).Build();

        var exception = Assert.Throws<InvalidOperationException>(() => new AgentFactory(configuration));
        Assert.Contains("FOUNDRY_PROJECT_ENDPOINT", exception.Message);
    }

    private static async Task<(int Status, JsonElement Body)> InvokeAsync(FakeOrchestrator service, string body, string contentType = "application/json")
    {
        var context = new DefaultHttpContext();
        context.Request.ContentType = contentType;
        context.Request.Body = new MemoryStream(Encoding.UTF8.GetBytes(body));
        context.Response.Body = new MemoryStream();
        await new OrchestratorInvocationHandler(service, () => new FakeCoordinator()).HandleAsync(context.Request, context.Response, null!, CancellationToken.None);
        context.Response.Body.Position = 0;
        using var document = await JsonDocument.ParseAsync(context.Response.Body);
        return (context.Response.StatusCode, document.RootElement.Clone());
    }

    private sealed class FakeCoordinator : IStoryCoordinator
    {
        public Task<string> TickAsync(CancellationToken cancellationToken = default) => Task.FromResult("tick result");
    }

    private sealed class FakeOrchestrator : IOrchestratorService
    {
        public string? Feature { get; private set; }
        public (string Agent, string Text)? Query { get; private set; }
        public Exception? QueryError { get; init; }

        public Task<string> ExecuteFeatureWorkflowAsync(string featureRequest)
        {
            Feature = featureRequest;
            return Task.FromResult("feature result");
        }

        public Task<string> QueryAgentAsync(string agentName, string query)
        {
            Query = (agentName, query);
            if (QueryError is not null) throw QueryError;
            return Task.FromResult("query result");
        }
    }
}
