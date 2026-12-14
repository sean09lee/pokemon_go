$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$scriptPath = Join-Path $repoRoot 'infrastructure\SqlDatabase.ps1'
$global:SqlNamingCommands = [System.Collections.Generic.List[object]]::new()

function az {
    $global:SqlNamingCommands.Add(@($args))
    $global:LASTEXITCODE = 0
    switch -Regex ($args -join ' ') {
        '^account show ' { return '00000000-0000-0000-0000-000000000000' }
        '^provider show ' { return 'Registered' }
        '^sql server show ' { return '{"minimalTlsVersion":"1.2"}' }
        '^sql server update ' { return }
        '^sql server firewall-rule show ' { return '{}' }
        '^sql db show ' { $global:LASTEXITCODE = 3; return }
        '^sql db create ' { return }
        default { throw "Unexpected Azure operation: $($args[0..2] -join ' ')" }
    }
}

try {
    foreach ($environment in @('dev', 'test', 'prod')) {
        $global:SqlNamingCommands.Clear()
        & $scriptPath -Environment $environment -SqlAdminPassword 'synthetic-password'
        $create = @($global:SqlNamingCommands | Where-Object { ($_[0..2] -join ' ') -eq 'sql db create' })
        if ($create.Count -ne 1 -or
            $create[0][[array]::IndexOf($create[0], '--name') + 1] -cne 'TeamBuilder' -or
            $create[0][[array]::IndexOf($create[0], '--server') + 1] -cne "$environment-sql-teambuilder24bc" -or
            $create[0][[array]::IndexOf($create[0], '--resource-group') + 1] -cne "$environment-rg-teambuilder24bc") {
            throw "Incorrect database creation target for '$environment'."
        }
        if ($global:SqlNamingCommands | Where-Object { $_ -contains 'delete' }) {
            throw 'Database provisioning must not delete existing resources.'
        }
    }
    Write-Host 'SQL database naming checks passed.'
}
finally {
    Remove-Item Function:az
    Remove-Variable SqlNamingCommands -Scope Global
}
