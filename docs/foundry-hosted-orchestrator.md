# Foundry-hosted orchestrator

The infrastructure pipeline creates a separate project-enabled AIServices account and a direct Foundry project for each environment in West US 3. It leaves the existing West US 2 AI account and its web-app model unchanged. The new project does not use an Azure Machine Learning workspace; existing soft-deleted workspaces remain in Azure until their retention expires.

The project uses the `gpt-5-mini` model deployment with the `GlobalStandard` SKU. Global processing and hosted-agent compute incur charges; model availability, quota, Azure Policy and regional capacity can vary by subscription. The release pipeline pushes an immutable image to that environment's registry and creates a version of `teambuilder-orchestrator`. It pins the previous active version, waits for the candidate, invokes the PM agent in a candidate-specific session, stops the session, and promotes the candidate only after a successful response.

The pipeline identity needs permission to create the account, project, model deployment and connections, and to create role assignments on the project, account and registry. The scripts assign the project identity access to the account and registry, and assign the deployment identity the Foundry Project Manager role. Azure CLI 2.80 or later is required. Azure authorization, tenant policies or capacity restrictions can still cause deployment to fail; errors are reported by the pipeline.

The hosted agent uses the Foundry-injected `FOUNDRY_PROJECT_ENDPOINT` and the `Foundry__ModelDeployment` environment variable. It uses the hosted agent's identity for model calls. The orchestrator's local Ollama configuration remains available outside Foundry. Its local `appsettings.json` is excluded from Docker build contexts; supply local container configuration through environment variables instead of embedding credentials in an image.

The scripts do not configure an Application Insights project connection or enable agent tracing. Hosted-agent telemetry availability has not been verified; configure and validate tracing separately if needed, considering cost and access to potentially sensitive trace data.

The authenticated Invocations endpoint accepts either:

```json
{"operation":"feature","message":"Describe a feature"}
```

or:

```json
{"operation":"query","agent":"pm","query":"Describe the requirements"}
```

Valid agent names are `pm`, `dev` and `qa`. Clients need Foundry agent invocation permission. Existing `/feature`, `/query` and `/health` routes remain available to local or independently hosted instances; Foundry exposes the Invocations protocol through its gateway.

The old `AiFoundryWorkspace.ps1`, `FoundryProject.ps1` and `OrchestratorFoundry.ps1` scripts are not used by the updated pipelines. They do not purge the already-deleted workspaces or implement the hosted-agent deployment.
