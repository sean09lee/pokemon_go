# App Configuration Setup

One App Configuration store and one Key Vault are provisioned in the shared resource group. Scripts write App Configuration keys with the `dev`, `test`, or `prod` label, and consumers load only their selected label. Local development uses the `local` label unless configured otherwise.

Key Vault does not support App Configuration labels. Environment-specific secrets therefore use names such as `dev-Sql-ConnectionString` and `prod-AIAdvisor-ApiKey`, with an `environment` tag. The tag is metadata; the name is what isolates values. Do not reuse the same secret name across environments.

`infrastructure\AiFoundry.ps1` writes these settings for its environment:

- `AIAdvisor:ApiKey`: Key Vault reference.
- `AIAdvisor:DeploymentName`: deployed model name.
- `AIAdvisor:Endpoint`: AI Foundry endpoint URL.
- `AIAdvisor:SystemPrompt`: the default advisor instructions below.

The default system prompt is:

> You are an expert Pokémon team-building advisor named Professor Oak. Help users build balanced, competitive teams by analyzing type coverage, synergy, and common threats. Keep responses concise and actionable.

## API Key Permissions

The deployment identity needs permission to list the AI Foundry account keys (`Microsoft.CognitiveServices/accounts/listKeys/action`). The Key Vault infrastructure step also grants it **Key Vault Secrets Officer** on the shared vault. It resolves the identity's object ID from the Azure access token without Microsoft Graph queries or additional pipeline variables.

The identity running `teambuilder_connection` must be allowed to create role assignments on that vault, such as through **Role Based Access Control Administrator** at an appropriate scope. Contributor alone cannot grant roles or access secret values. If the role cannot be granted automatically, an administrator must assign it. New RBAC assignments can take several minutes to propagate; rerun infrastructure if the AI Foundry step initially still reports denied secret access.

`AiFoundry.ps1` retrieves the account's primary key and synchronizes the `<environment>-AIAdvisor-ApiKey` vault secret without printing its value. Unchanged keys do not create new secret versions. App Configuration receives a versionless secret URI under `AIAdvisor:ApiKey` with the environment label. Infrastructure grants the web app's managed identity **Key Vault Secrets User** access for resolving the reference. The current infrastructure pipeline does not run `AiFoundry.ps1`; run it separately if these settings are needed.

When no API key is loaded, the AI client uses `DefaultAzureCredential`. In App Service this is normally the web app's managed identity, not the developer's local Azure login. The AI Foundry step grants that identity **Cognitive Services OpenAI User** on the AI account so it can call chat completions. This role is separate from the pipeline's secret-write permission and the web app's secret-read permission. Allow RBAC propagation after the infrastructure run. A permission error naming the app principal indicates identity-based authentication; check for missing keys, stale labeled overrides, or an app that has not restarted since configuration changed.

## Cutover from per-environment stores

1. Inventory each existing store's keys, labels and Key Vault references, including manually created settings. Back up the current configuration securely; do not print secret values in logs.
2. Provision the shared resources, then run infrastructure for **each** environment. It creates that environment's SQL and Application Insights references and secrets; it does not copy other existing settings. Run `AiFoundry.ps1` separately where advisor settings are needed.
3. Copy any remaining required settings to the shared store under the appropriate environment label, and recreate any other required vault secrets under distinct environment-prefixed names with `environment` tags. Update Key Vault references to point to the new names. In particular, create each `<environment>-GitHub-OrchestratorToken` before deploying the Foundry orchestrator. Never copy a reference that still points to an old vault and assume it migrated the secret.
4. Check every label and reference, redeploy each web app and migrator bootstrap against the shared store, and redeploy each Foundry agent against the shared vault. Verify SQL, telemetry, advisor and orchestrator operations for each environment. Copy local settings under the `local` label if needed.
5. Keep the old stores and vaults until all consumers and references are verified and rollback is no longer needed. Removing them is a separate, explicitly authorized operation.

Labels and tags are not security boundaries. The existing App Configuration connection string and vault-scoped web-app roles grant broad access across environments; use separate stores/vaults or tighter role assignments if production isolation is required. The shared store is also a common point of failure.

Rerun `AiFoundry.ps1` after rotating the AI account's primary key to synchronize the vault secret. It does not rotate keys itself. Restart the app after synchronization. No API key pipeline variable is needed.
