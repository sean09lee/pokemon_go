$ErrorActionPreference = 'Stop'
$workspaceScript = Join-Path (Split-Path $PSScriptRoot -Parent) 'AiFoundryWorkspace.ps1'
$global:SoftDeleteScenario = ''
$global:SoftDeleteCreates = 0
$global:SoftDeleteRequests = 0

function az {
    $command = $args -join ' '
    $global:LASTEXITCODE = 0
    if ($args[0] -eq 'keyvault' -and $args[1] -eq 'show' -and
        ($args[[array]::IndexOf($args, '--name') + 1] -ne 'shared-kv-team24bc' -or
         $args[[array]::IndexOf($args, '--resource-group') + 1] -ne 'shared-rg-teambuilder24bc')) {
        throw 'Workspace must resolve the shared Key Vault in the shared resource group.'
    }
    switch -Regex ($command) {
        '^account show --query id' { return '00000000-0000-0000-0000-000000000000' }
        '^cloud show --query endpoints.resourceManager' { return 'https://management.azure.com/' }
        '^account get-access-token ' { return 'test-token' }
        '^provider show ' { return 'Registered' }
        '^ml workspace show .*--query id' { return '/workspace/id' }
        '^ml workspace show .*--output json' { return '{"identity":{"principal_id":"principal"}}' }
        '^ml workspace show ' { $global:LASTEXITCODE = 1; return }
        '^keyvault show .*--query id' { return '/kv' }
        '^storage account show .*--query id' { return '/storage' }
        '^monitor log-analytics workspace show .*--query id' { return '/logs' }
        '^resource show .*--query id' { return '/insights' }
        '^(keyvault show|storage account show|monitor log-analytics workspace show|resource show|cognitiveservices account show) ' { return '{}' }
        '^role assignment list ' { return '/existing/assignment' }
        '^ml workspace create ' {
            $global:SoftDeleteCreates++
            if ($global:SoftDeleteScenario -eq 'other-error') { $global:LASTEXITCODE = 1; return 'ERROR: authorization failed' }
            if ($global:SoftDeleteScenario -ne 'fresh' -and ($global:SoftDeleteCreates -eq 1 -or $global:SoftDeleteScenario -eq 'persistent')) {
                $global:LASTEXITCODE = 1
                return 'ERROR: Soft-deleted workspace exists. Please purge or recover it.'
            }
            return
        }
        default { throw "Unexpected Azure command: $command" }
    }
}

function Invoke-WebRequest {
    param($Method, $Uri, $Headers, [switch]$SkipHttpErrorCheck)
    $global:SoftDeleteRequests++
    if ($Method -ne 'Delete' -or $Uri -notmatch '\?api-version=2024-04-01&forceToPurge=true$') { throw 'Unexpected purge request.' }
    if ($global:SoftDeleteScenario -eq 'no-content') { return @{ StatusCode = 204; Headers = @{}; Content = '' } }
    return @{ StatusCode = 200; Headers = @{}; Content = '' }
}

function Test-Scenario {
    param([string]$Scenario, [string]$ExpectedError, [int]$Creates, [int]$Requests)
    $global:SoftDeleteScenario = $Scenario
    $global:SoftDeleteCreates = 0
    $global:SoftDeleteRequests = 0
    $message = $null
    try { & $workspaceScript } catch { $message = $_.Exception.Message }
    if ($ExpectedError -and $message -notmatch $ExpectedError) { throw "Scenario '$Scenario' expected '$ExpectedError', got '$message'." }
    if (-not $ExpectedError -and $message) { throw "Scenario '$Scenario' failed: $message" }
    if ($global:SoftDeleteCreates -ne $Creates -or $global:SoftDeleteRequests -ne $Requests) {
        throw "Scenario '$Scenario' made $global:SoftDeleteCreates creation attempts and $global:SoftDeleteRequests purge requests."
    }
}

try {
    Test-Scenario 'fresh' '' 1 0
    Test-Scenario 'no-content' 'HTTP 204.*could not be confirmed' 1 1
    Test-Scenario 'persistent' 'still blocked by a soft-deleted workspace' 2 1
    Test-Scenario 'successful-purge' '' 2 1
    Test-Scenario 'other-error' 'Failed to create ML Workspace' 1 0
    Write-Host 'Workspace soft-delete tests passed.'
} finally {
    Remove-Item Function:az, Function:Invoke-WebRequest
    Remove-Variable SoftDeleteScenario, SoftDeleteCreates, SoftDeleteRequests -Scope Global -ErrorAction SilentlyContinue
}
