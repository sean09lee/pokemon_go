using Microsoft.EntityFrameworkCore;
using TeamBuilder.Orchestrator.Configuration;
using TeamBuilder.Data.Context;
using TeamBuilder.Data.Contracts;
using TeamBuilder.Data.Repositories;
using TeamBuilder.Orchestrator.Agents;
using TeamBuilder.Orchestrator.Contracts;
using TeamBuilder.Orchestrator.Factories;
using TeamBuilder.Orchestrator.Services;
using TeamBuilder.Orchestrator.Workflows;

namespace TeamBuilder.Orchestrator.Extensions;

public static class OrchestratorRegistration
{
    public static void AddOrchestratorServices(this IServiceCollection services)
    {
        // Register the AgentFactory as Singleton (stateless, provides AIAgent instances)
        services.AddSingleton<AgentFactory>();

        // Register services
        services.AddScoped<IOrchestratorService, OrchestratorService>();
        services.AddDbContext<ApplicationContext>((provider, options) =>
        {
            options.UseSqlServer(provider.GetRequiredService<OrchestratorSecrets>().GetSqlConnectionString());
        });
        services.AddSingleton(TimeProvider.System);
        services.AddScoped<IStoryRepository, StoryRepository>();
        services.AddScoped<IStoryService, StoryService>();
        services.AddSingleton<OrchestratorSecrets>();
        services.AddSingleton(provider => GitHubOptions.From(provider.GetRequiredService<IConfiguration>()));
        services.AddHttpClient<IGitHubClient, GitHubClient>();
        services.AddScoped<IStoryCoordinator, StoryCoordinator>();
        // Deferred so that other operations do not require story storage or GitHub configuration.
        services.AddScoped<Func<IStoryCoordinator>>(provider => provider.GetRequiredService<IStoryCoordinator>);

        // Register agents (Scoped for Foundry AIAgent lifecycle)
        services.AddScoped<IQAAgent, QAAgent>();
        services.AddScoped<IPMAgent, PMAgent>();
        services.AddScoped<IDevAgent, DevAgent>();

        // Register workflow
        services.AddScoped<IWorkflow, Workflow>();
    }
}
