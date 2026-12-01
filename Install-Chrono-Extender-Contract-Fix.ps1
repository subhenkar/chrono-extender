[CmdletBinding()]
param(
    [string]$RepoRoot = (Get-Location).Path
)
$ErrorActionPreference = 'Stop'
$patchRoot = Join-Path $PSScriptRoot 'patch'
$required = @(
    'app\chrono\request_parser.py',
    'app\chrono\filtering.py',
    'app\chrono\http_server.py',
    'tests\test_request_parser.py',
    'tests\test_http_server.py',
    'tests\test_extender.py'
)
$RepoRoot = [System.IO.Path]::GetFullPath($RepoRoot)
if (-not (Test-Path (Join-Path $RepoRoot 'Dockerfile'))) {
    throw "RepoRoot does not look like chrono-extender: Dockerfile not found at $RepoRoot"
}
foreach ($rel in $required) {
    if (-not (Test-Path (Join-Path $patchRoot $rel))) { throw "Patch payload missing: $rel" }
    if (-not (Test-Path (Join-Path $RepoRoot $rel))) { throw "Target file missing: $rel" }
}
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backup = Join-Path $RepoRoot "evidence\backups\extender-contract-fix-$stamp"
New-Item -ItemType Directory -Path $backup -Force | Out-Null
foreach ($rel in $required) {
    $target = Join-Path $RepoRoot $rel
    $backupTarget = Join-Path $backup $rel
    New-Item -ItemType Directory -Path (Split-Path $backupTarget -Parent) -Force | Out-Null
    Copy-Item -LiteralPath $target -Destination $backupTarget -Force
}
foreach ($rel in $required) {
    $target = Join-Path $RepoRoot $rel
    Copy-Item -LiteralPath (Join-Path $patchRoot $rel) -Destination $target -Force
}
Write-Host "Patched six files. Original files backed up to: $backup"
$oldPythonPath = $env:PYTHONPATH
try {
    $env:PYTHONPATH = Join-Path $RepoRoot 'app'
    Push-Location $RepoRoot
    try {
        & python -m unittest discover -s tests -v
        $testCode = $LASTEXITCODE
    } finally { Pop-Location }
} finally { $env:PYTHONPATH = $oldPythonPath }
if ($testCode -ne 0) {
    Write-Error "Unit tests failed ($testCode). Backup is available at $backup"
    exit $testCode
}
Write-Host 'PASS: 60 Chrono unit/integration tests.'
Write-Host 'Next: rebuild and redeploy the Chrono image; the running cluster image is unchanged by this patch.'
