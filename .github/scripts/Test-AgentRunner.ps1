# Checks that this machine can serve as the 'pokemon-local' self-hosted agent runner.
# Run it as the same Windows user that will run the GitHub Actions runner.
[CmdletBinding()]
param(
    # Folder the GitHub Actions runner was installed into.
    [string]$RunnerDirectory = 'C:\actions-runner',
    # Sends one small prompt to confirm Copilot CLI is signed in (uses a premium request).
    [switch]$TestCopilot
)

$failures = 0
function Write-Check([bool]$Ok, [string]$Name, [string]$Hint) {
    if ($Ok) { Write-Host "[ OK ] $Name" -ForegroundColor Green }
    else {
        Write-Host "[FAIL] $Name - $Hint" -ForegroundColor Red
        $script:failures++
    }
}

Write-Check ($PSVersionTable.PSVersion.Major -ge 7) 'PowerShell 7' 'Install PowerShell 7 and run this script with pwsh.'
Write-Check ([bool](Get-Command git -ErrorAction SilentlyContinue)) 'Git on PATH' 'Install Git for Windows.'
$sdks = if (Get-Command dotnet -ErrorAction SilentlyContinue) { dotnet --list-sdks }
Write-Check ([bool]($sdks -match '^(1\d)\.')) '.NET 10 SDK or newer' 'Install the .NET 10 SDK.'
$runtimes = if (Get-Command dotnet -ErrorAction SilentlyContinue) { dotnet --list-runtimes }
Write-Check ([bool]($runtimes -match '^Microsoft\.AspNetCore\.App 10\.')) '.NET 10 ASP.NET Core runtime' 'Install the .NET 10 runtime.'

$copilot = Get-Command copilot -ErrorAction SilentlyContinue
Write-Check ([bool]$copilot) 'Copilot CLI on PATH' 'npm install -g @github/copilot'
if ($copilot -and $TestCopilot) {
    $reply = copilot -p 'Reply with the single word READY.' -s --no-ask-user --disable-builtin-mcps | Out-String
    Write-Check ($LASTEXITCODE -eq 0 -and $reply -match 'READY') 'Copilot CLI signed in' "Run 'copilot' and use /login."
}

$configured = Test-Path -LiteralPath (Join-Path $RunnerDirectory '.runner')
Write-Check $configured "Runner registered in $RunnerDirectory" 'Follow docs\issue-to-pr-setup.md, or pass -RunnerDirectory.'
if ($configured) {
    $settings = Get-Content -LiteralPath (Join-Path $RunnerDirectory '.runner') -Raw | ConvertFrom-Json
    Write-Host "       Name: $($settings.agentName)  Repository: $($settings.gitHubUrl)"
    $listening = [bool](Get-Process -Name Runner.Listener -ErrorAction SilentlyContinue)
    Write-Check $listening 'Runner is listening' "Start $RunnerDirectory\run.cmd. Confirm it shows as Idle with the 'pokemon-local' label in GitHub."
}

if ($failures) { Write-Host "`n$failures check(s) failed."; exit 1 }
Write-Host "`nThis machine is ready."
