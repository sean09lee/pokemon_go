# Pushes the Developer commit from a clean repository, so that nothing the agent configured
# in its working copy (hooks, remotes, credential helpers) sees the push token.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RepositoryRoot,
    [Parameter(Mandatory)][string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$result = Get-Content -LiteralPath (Join-Path $OutputDirectory 'result.json') -Raw | ConvertFrom-Json
if ($result.role -ne 'dev' -or -not $result.commitSha) {
    Write-Host 'Nothing to publish.'
    return
}
$branch = $env:STORY_BRANCH
if ($branch -notmatch '^stories/issue-\d+$') { throw "Unexpected story branch '$branch'." }

$publish = Join-Path ([IO.Path]::GetTempPath()) "publish-$($result.dispatchId)"
try {
    git init --quiet --bare $publish
    if ($LASTEXITCODE -ne 0) { throw 'Failed to create the publishing repository.' }
    git -C $publish fetch --quiet $RepositoryRoot "refs/heads/$branch"
    if ($LASTEXITCODE -ne 0) { throw 'Failed to read the story branch.' }
    if ((git -C $publish rev-parse FETCH_HEAD) -ne $result.commitSha) { throw 'The story branch moved after verification.' }

    $basic = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("x-access-token:$($env:PUSH_TOKEN)"))
    Write-Host "::add-mask::$basic"
    git -C $publish -c "http.https://github.com/.extraheader=AUTHORIZATION: basic $basic" push --quiet "https://github.com/$($env:GITHUB_REPOSITORY).git" "FETCH_HEAD:refs/heads/$branch"
    if ($LASTEXITCODE -ne 0) { throw "Failed to push '$branch'." }
}
finally {
    Remove-Item -LiteralPath $publish -Recurse -Force -ErrorAction SilentlyContinue
}
