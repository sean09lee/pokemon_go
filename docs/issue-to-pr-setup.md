# Issue to pull request: setup

The Foundry-hosted orchestrator manages intake, PM/Developer/QA handoffs, retries, issue updates and pull request creation. The database is the source of truth for story state; the orchestrator reads it on every tick and keeps nothing in memory between ticks. GitHub Actions only wakes it and runs one agent at a time on your self-hosted runner. See [the end-to-end flow](issue-to-pr-flow.md).

## Using it

1. Create an issue and add `story`, exactly one of `priority:high`, `priority:medium` or `priority:low`, and `ready-for-pm`.
2. One story is processed at a time, highest priority first.
3. Watch the issue comments. The orchestrator adds `agent-blocked`, `agent-failed` or `awaiting-review`.
4. To retry a blocked or failed story, fix the cause and add `ready-for-pm` again.

## One-time setup

### 1. Self-hosted runner

Issue text is untrusted input to an agent that can run commands on this machine. Use a dedicated Windows user or VM that holds no personal credentials, keep the repository private or restrict who can label issues, and read an issue before adding `ready-for-pm`.

Install PowerShell 7, Git, the .NET 10 SDK, Node.js and Copilot CLI (`npm install -g @github/copilot`). Signed in as the runner user:

1. Run `copilot`, then `/login`.
2. In GitHub, open **Settings > Actions > Runners > New self-hosted runner > Windows** and follow the download steps in `C:\actions-runner`.
3. Register it with the label the workflow expects, using the token shown on that page:

   ```powershell
   .\config.cmd --url https://github.com/sean09lee/pokemon_go --token <registration-token> --labels pokemon-local
   .\run.cmd
   ```

4. In the repository checkout, run `pwsh .\.github\scripts\Test-AgentRunner.ps1 -TestCopilot`.

Keep `run.cmd` running. If you install it as a service instead, run the service as the same user that signed in to Copilot; `NETWORK SERVICE` cannot see that sign-in. Alternatively, store a fine-grained token with the **Copilot Requests** permission as the repository secret `COPILOT_GITHUB_TOKEN`.

### 2. GitHub token for the orchestrator

Create a fine-grained personal access token for this repository only: **Actions**, **Issues** and **Pull requests** read and write, **Contents** read. In the shared Key Vault, create `<environment>-GitHub-OrchestratorToken` (for example `dev-GitHub-OrchestratorToken`) and tag it `environment=dev` using the Azure portal. Repeat for each environment that runs the orchestrator; do not put the token in a command line or shell history.

The same vault must contain `<environment>-Sql-ConnectionString`, created and tagged by `infrastructure\ConnectionStrings.ps1`. See [App Configuration setup](app-config-setup.md) for shared-store migration and isolation.

### 3. Database

Apply the `AddStoryAutomationFields` migration with the existing migration pipeline.

### 4. Deploy the orchestrator to Foundry

No pipeline currently deploys to Foundry, so run this manually from the repository root with an identity that can create resources and role assignments:

```powershell
az login
. .\infrastructure\_common.ps1
$names = Get-InfraNames -Environment dev
.\infrastructure\FoundryHostedProject.ps1 -Environment dev
.\infrastructure\FoundryHostedAgent.ps1 -Environment dev -ImageUri "$($names.Registry).azurecr.io/teambuilder-orchestrator:<build-id>"
```

Use the build ID of a run of the main pipeline whose **Release** stage has pushed the orchestrator image to the registry.

The agent script passes the Key Vault and repository settings to the container and grants the agent identity read access to the two secrets.

### 5. Let GitHub call the orchestrator

Create an identity that GitHub can use through OpenID Connect, with no stored secret:

```powershell
$appId = az ad app create --display-name teambuilder-orchestrator-tick --query appId -o tsv
az ad sp create --id $appId --output none
@{
    name = 'main'
    issuer = 'https://token.actions.githubusercontent.com'
    subject = 'repo:sean09lee/pokemon_go:ref:refs/heads/main'
    audiences = @('api://AzureADTokenExchange')
} | ConvertTo-Json | Set-Content fic.json
az ad app federated-credential create --id $appId --parameters '@fic.json'
Remove-Item fic.json
$projectId = az cognitiveservices account project show --name $names.HostedFoundry --resource-group $names.ResourceGroup --project-name $names.HostedProject --query id -o tsv
# 53ca6127-... is the Foundry User role (formerly Azure AI User).
az role assignment create --assignee $appId --role 53ca6127-db72-4b80-b1b0-d745d6d5456d --scope $projectId
```

In **Settings > Secrets and variables > Actions > Variables**, add:

| Variable | Value |
| --- | --- |
| `AZURE_CLIENT_ID` | `$appId` from above |
| `AZURE_TENANT_ID` | `az account show --query tenantId -o tsv` |
| `AZURE_SUBSCRIPTION_ID` | `az account show --query id -o tsv` |
| `ORCHESTRATOR_INVOCATIONS_URL` | The invocations URL printed by the agent script (without the final period), followed by `?api-version=v1` |
| `ORCHESTRATOR_ENABLED` | `true` |

### 6. Publish the workflows

Merge `.github\workflows`, `.github\scripts` and `.github\agents` to `main`; GitHub only runs scheduled and dispatched workflows from the default branch. `develop` must exist, as story branches start there.

Create the labels `story`, `ready-for-pm`, `priority:high`, `priority:medium` and `priority:low`.

## Settings

| Setting | Default | Purpose |
| --- | --- | --- |
| `GitHub__Owner`, `GitHub__Repository` | set by the deploy script | Repository to work on |
| `GitHub__BaseBranch` | `develop` | Story base and pull request target |
| `GitHub__WorkflowFile`, `GitHub__WorkflowRef` | `agent-step.yml`, `main` | Agent workflow to dispatch |
| `Orchestrator__AgentTimeoutMinutes` | `180` | Cancel and fail a step after this long |

## Troubleshooting

- **Nothing happens:** check `ORCHESTRATOR_ENABLED` and the latest **Orchestrator tick** run.
- **Agent step stays queued:** the runner is offline or lacks the `pokemon-local` label.
- **Tick returns 401 or 403:** check the federated credential subject and the role assignment; new assignments take a few minutes.
- **Tick fails inside the orchestrator:** check the token and SQL secrets, and that the migration was applied.
