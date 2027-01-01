using Azure.Identity;
using Azure.Security.KeyVault.Secrets;
using TeamBuilder.Configurations.Extensions;
using TeamBuilder.Data.Constants;

namespace TeamBuilder.Orchestrator.Configuration;

/// <summary>
/// Resolves secrets from configuration, falling back to Key Vault (KeyVault:Uri) for the Foundry-hosted agent.
/// Values are read on first use so that startup and health checks do not depend on the vault.
/// </summary>
public sealed class OrchestratorSecrets(IConfiguration configuration)
{
    public const string SqlSecretName = "Sql-ConnectionString";
    public const string GitHubSecretName = "GitHub-OrchestratorToken";

    private string? _sqlConnectionString;
    private string? _gitHubToken;

    public string GetSqlConnectionString()
    {
        var key = $"ConnectionStrings:{DatabaseConstants.SqlConnectionString}";
        if (!string.IsNullOrWhiteSpace(configuration[key]) || string.IsNullOrWhiteSpace(configuration["KeyVault:Uri"]))
        {
            return configuration.GetConnectionString();
        }

        return _sqlConnectionString ??= new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?> { [key] = ReadSecret(SqlSecretName) })
            .Build()
            .GetConnectionString();
    }

    public string GetGitHubToken()
    {
        if (configuration["GitHub:Token"] is { Length: > 0 } token) return token;
        if (string.IsNullOrWhiteSpace(configuration["KeyVault:Uri"]))
        {
            throw new InvalidOperationException("Configure GitHub:Token or KeyVault:Uri.");
        }

        return _gitHubToken ??= ReadSecret(GitHubSecretName);
    }

    private string ReadSecret(string name) =>
        new SecretClient(new Uri(configuration["KeyVault:Uri"]!), new DefaultAzureCredential())
            .GetSecret($"{configuration["KeyVault:SecretPrefix"]}{name}").Value.Value;
}
