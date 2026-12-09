namespace TeamBuilder.Orchestrator.Contracts;

public interface IStoryWorkflow
{
    Task ExecuteAsync(Guid storyId, CancellationToken cancellationToken = default);
}
