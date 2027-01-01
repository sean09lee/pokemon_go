namespace TeamBuilder.Orchestrator.Contracts;

public interface IStoryCoordinator
{
    /// <summary>Advances the active story by one step, or starts the next eligible issue.</summary>
    Task<string> TickAsync(CancellationToken cancellationToken = default);
}
