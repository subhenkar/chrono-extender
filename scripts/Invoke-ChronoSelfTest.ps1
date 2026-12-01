<#
.SYNOPSIS
    Runs all local Chrono self-tests: Python unit/HTTP tests, PowerShell AST syntax checks, and config checks.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$OriginalLocation = Get-Location

try {
    Set-Location $RepoRoot

    Write-Host "[1/3] Running Part 1 unit tests and local HTTP smoke suite..."
    & (Join-Path $PSScriptRoot "Test-ChronoPart1.ps1")
    if ($LASTEXITCODE -ne 0) {
        throw "Test-ChronoPart1.ps1 failed."
    }

    Write-Host "[2/3] Validating PowerShell syntax across all .ps1 scripts..."
    $PsScripts = Get-ChildItem -Path $RepoRoot -Filter "*.ps1" -Recurse |
        Where-Object { $_.FullName -notmatch "\\backup-" -and $_.FullName -notmatch "\\dist\\" -and $_.FullName -notmatch "\\validation\\" }
    $ParseErrors = 0
    foreach ($Script in $PsScripts) {
        $Tokens = $null
        $Errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($Script.FullName, [ref]$Tokens, [ref]$Errors) | Out-Null
        if ($Errors -and $Errors.Count -gt 0) {
            Write-Host "FAIL [PS1 SYNTAX]: $($Script.FullName)" -ForegroundColor Red
            foreach ($Err in $Errors) {
                Write-Host "  Line $($Err.Extent.StartLineNumber): $($Err.Message)" -ForegroundColor Red
            }
            $ParseErrors++
        }
    }
    if ($ParseErrors -gt 0) {
        throw "$ParseErrors PowerShell script(s) failed syntax parsing."
    }
    Write-Host "PASS: $($PsScripts.Count) PowerShell scripts parsed with 0 syntax errors."

    Write-Host "[3/3] Checking YAML/JSON configuration files..."
    $ConfigCheck = @'
from pathlib import Path
import sys

files = [
    "helm/placement-webhook/Chart.yaml",
    "helm/placement-webhook/values.yaml",
    "scheduler/kube-scheduler-config.yaml",
    "offline/config/kind-config.yaml",
    "offline/config/kube-scheduler-config.yaml",
    "tests/integration/manifests/test-namespace.yaml",
    "tests/integration/manifests/gpu-workload.yaml",
]
for f in files:
    p = Path(f)
    if not p.exists() or p.stat().st_size == 0:
        raise SystemExit(f"Missing or empty config: {f}")
try:
    import yaml
    for f in files:
        yaml.safe_load(Path(f).read_text(encoding="utf-8"))
    print(f"YAML_PARSED: {len(files)} files")
except ImportError:
    print(f"FILE_EXISTS: {len(files)} files (PyYAML not installed; skipping YAML parse)")
'@
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $ConfigCheck | & python -
        $PyRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($PyRc -ne 0) {
        throw "Configuration check failed."
    }

    Write-Host "PASS: All Chrono self-tests succeeded."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
finally {
    Set-Location $OriginalLocation
}
