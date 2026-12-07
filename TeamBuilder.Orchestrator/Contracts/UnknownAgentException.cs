namespace TeamBuilder.Orchestrator.Contracts;

public sealed class UnknownAgentException(string agentName) : ArgumentException($"Unknown agent: {agentName}");
