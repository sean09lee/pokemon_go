using System.Text.Json;
using Azure.AI.AgentServer.Invocations;
using TeamBuilder.Orchestrator.Contracts;

namespace TeamBuilder.Orchestrator.Hosting;

public sealed class OrchestratorInvocationHandler(
    IOrchestratorService orchestrator,
    Func<IStoryCoordinator> coordinator) : InvocationHandler
{
    public override async Task HandleAsync(
        HttpRequest request,
        HttpResponse response,
        InvocationContext context,
        CancellationToken cancellationToken)
    {
        if (!request.HasJsonContentType())
        {
            response.StatusCode = StatusCodes.Status415UnsupportedMediaType;
            await response.WriteAsJsonAsync(new { error = "The request content type must be application/json." }, cancellationToken);
            return;
        }

        InvocationRequest? input;
        try
        {
            input = await request.ReadFromJsonAsync<InvocationRequest>(cancellationToken);
        }
        catch (JsonException)
        {
            response.StatusCode = StatusCodes.Status400BadRequest;
            await response.WriteAsJsonAsync(new { error = "The request body must be valid JSON." }, cancellationToken);
            return;
        }

        string result;
        if (input?.Operation == "tick")
        {
            result = await coordinator().TickAsync(cancellationToken);
        }
        else if (input?.Operation == "feature" && !string.IsNullOrWhiteSpace(input.Message))
        {
            result = await orchestrator.ExecuteFeatureWorkflowAsync(input.Message);
        }
        else if (input?.Operation == "query" && !string.IsNullOrWhiteSpace(input.Agent) && !string.IsNullOrWhiteSpace(input.Query))
        {
            try
            {
                result = await orchestrator.QueryAgentAsync(input.Agent, input.Query);
            }
            catch (UnknownAgentException ex)
            {
                response.StatusCode = StatusCodes.Status400BadRequest;
                await response.WriteAsJsonAsync(new { error = ex.Message }, cancellationToken);
                return;
            }
        }
        else
        {
            response.StatusCode = StatusCodes.Status400BadRequest;
            await response.WriteAsJsonAsync(new { error = "Specify operation 'tick', 'feature' with message, or 'query' with agent and query." }, cancellationToken);
            return;
        }

        await response.WriteAsJsonAsync(new { message = result, success = true }, cancellationToken);
    }

    private sealed record InvocationRequest(string? Operation, string? Message, string? Agent, string? Query);
}
