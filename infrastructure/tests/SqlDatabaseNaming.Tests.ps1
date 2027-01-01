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
        '^sql server update ' {
            $value = $args[[array]::IndexOf($args, '--admin-password') + 1]
            if (-not $value.StartsWith('@')) { throw 'The password must be passed as a file.' }
            $global:SqlNamingPasswordFile = $value.Substring(1)
            $global:SqlNamingPassword = [System.IO.File]::ReadAllText($global:SqlNamingPasswordFile)
            return
        }
        '^sql server firewall-rule show ' { return '{}' }
        '^sql db show ' { $global:LASTEXITCODE = 3; return }
        '^sql db create ' { return }
        default { throw "Unexpected Azure operation: $($args[0..2] -join ' ')" }
    }
}

try {
    foreach ($environment in @('dev', 'test', 'prod')) {
        $global:SqlNamingCommands.Clear()
        $password = 'synthetic^&|<>%!"password'
        & $scriptPath -Environment $environment -SqlAdminPassword $password
        if ($global:SqlNamingPassword -cne $password) { throw 'The admin password was not preserved.' }
        if (Test-Path -LiteralPath $global:SqlNamingPasswordFile) { throw 'The password file was not removed.' }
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
    Remove-Variable SqlNamingCommands, SqlNamingPassword, SqlNamingPasswordFile -Scope Global -ErrorAction SilentlyContinue
}
