# GitHub issue to pull request: end-to-end flow

This describes how a labelled GitHub issue becomes a pull request. For one-time setup and troubleshooting, see [issue-to-pr-setup.md](issue-to-pr-setup.md).

## Components

| Component | Responsibility |
| --- | --- |
| GitHub issue and labels | Queue and retry stories; show progress in comments and labels |
| `orchestrator-tick.yml` | Wakes the orchestrator every 10 minutes, after each agent step, or manually |
| Orchestrator (Foundry hosted agent) | Decides the next step, handles handoffs and retries, updates the issue and opens the pull request |
| Database | Source of truth for story state |
| `agent-step.yml` | Runs one PM, Developer or QA agent with Copilot CLI on the self-hosted runner |

## Flow

```mermaid
flowchart TD
    I[Issue: story + priority + ready-for-pm] --> O[Orchestrator picks up the story]
    O --> PM[PM agent]
    PM -->|fail| PB[PmBlocked]
    PM -->|pass: acceptance criteria| DEV[Developer agent]
    DEV -->|fail| F[Failed]
    DEV -->|pass: commit on story branch| QA[QA agent]
    QA -->|fail: feedback| DEV
    QA -->|fifth failure| QB[QaBlocked]
    QA -->|pass| PR[Pull request to develop]
    PR --> R[AwaitingReview: human review]
```

1. **Queue.** A person adds `story`, exactly one of `priority:high`, `priority:medium` or `priority:low`, and `ready-for-pm` to an issue.
2. **Intake.** When no story is in progress, a tick picks the highest-priority, oldest eligible issue, saves it to the database and removes `ready-for-pm`.
3. **Dispatch.** The orchestrator claims the story in the database and starts `agent-step.yml` for the current role.
4. **Agent work.** The runner returns an `agent-result` artifact with pass or fail, handoff notes and, for the Developer, the commit SHA. A finished agent step triggers the next tick.
5. **PM.** On pass, the notes become the acceptance criteria and the Developer starts. On fail, the story is `PmBlocked` with questions on the issue.
6. **Development.** The runner commits the changes and pushes `stories/issue-<number>`, which starts from `develop`.
7. **QA.** The runner checks out the Developer commit, then restores, builds and tests it before the QA agent reviews it. A failure goes back to the Developer with feedback.
8. **Pull request.** On pass, the orchestrator confirms the branch still matches the tested commit, opens a pull request to `develop`, comments the link and adds `awaiting-review`. A person reviews and merges it.

## States and labels

| Story state | Issue label | Next action |
| --- | --- | --- |
| `ReadyForPm` | `ready-for-pm` | Orchestrator starts the PM agent |
| `PmInProgress`, `DevInProgress`, `QaInProgress` | none | Wait for the agent |
| `PmBlocked`, `QaBlocked` | `agent-blocked` | Resolve the comments, then add `ready-for-pm` |
| `Failed` | `agent-failed` | Fix the cause, then add `ready-for-pm` |
| `AwaitingReview` | `awaiting-review` | Review the pull request |

A retry starts again at the PM agent. A step also fails if its workflow run does not succeed, returns an invalid result or exceeds the timeout (180 minutes by default).

## Foundry hosting

`infrastructure\FoundryHostedProject.ps1`, run manually, creates a separate project-enabled AIServices account and a direct Foundry project for each environment in West US 3. It leaves the existing West US 2 AI account and its web-app model unchanged. The new project does not use an Azure Machine Learning workspace; existing soft-deleted workspaces remain in Azure until their retention expires.

The project uses the `gpt-5-mini` model deployment with the `GlobalStandard` SKU. Global processing and hosted-agent compute incur charges; model availability, quota, Azure Policy and regional capacity can vary by subscription. The release pipeline does not deploy to Foundry; run `infrastructure\FoundryHostedAgent.ps1` manually (see [issue-to-pr-setup.md](issue-to-pr-setup.md)). The script creates a version of `teambuilder-orchestrator`. It pins the previous active version, waits for the candidate, invokes the PM agent in a candidate-specific session, stops the session, and promotes the candidate only after a successful response.

The identity running the scripts needs permission to create the account, project, model deployment and connections, and to create role assignments on the project, account and registry. The scripts assign the project identity access to the account and registry, and assign the deployment identity the Foundry Project Manager role. Azure CLI 2.80 or later is required. Azure authorization, tenant policies or capacity restrictions can still cause deployment to fail; errors are reported by the scripts.

The hosted agent uses the Foundry-injected `FOUNDRY_PROJECT_ENDPOINT` and the `Foundry__ModelDeployment` environment variable. It uses the hosted agent's identity for model calls. The orchestrator's local Ollama configuration remains available outside Foundry. Its local `appsettings.json` is excluded from Docker build contexts; supply local container configuration through environment variables instead of embedding credentials in an image.

The scripts do not configure an Application Insights project connection or enable agent tracing. Hosted-agent telemetry availability has not been verified; configure and validate tracing separately if needed, considering cost and access to potentially sensitive trace data.

### Invocations API

The authenticated Invocations endpoint accepts either:

```json
{"operation":"feature","message":"Describe a feature"}
```

or:

```json
{"operation":"query","agent":"pm","query":"Describe the requirements"}
```

Valid agent names are `pm`, `dev` and `qa`.

Story automation uses `{"operation":"tick"}`, which advances at most one story by one step. It needs the Key Vault and GitHub settings described in [issue-to-pr-setup.md](issue-to-pr-setup.md). Clients need Foundry agent invocation permission. Existing `/feature`, `/query` and `/health` routes remain available to local or independently hosted instances; Foundry exposes the Invocations protocol through its gateway.

The old `AiFoundryWorkspace.ps1`, `FoundryProject.ps1` and `OrchestratorFoundry.ps1` scripts are not used by the updated pipelines. They do not purge the already-deleted workspaces or implement the hosted-agent deployment.
