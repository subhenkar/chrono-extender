[CmdletBinding()]
param(
    [string]$Version = "1.0.0",
    [string]$OutputDirectory = ".\dist\chrono-1.0.0",
    [string]$LogPath = ".\clog03.log"
)

$ErrorActionPreference = "Stop"

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

try {
    $RepoRoot = $PSScriptRoot
    if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
        throw "Cannot determine Chrono repository directory. Save this script in the repository root."
    }

    Set-Location -LiteralPath $RepoRoot

    if (-not (Test-IsAdministrator)) {
        throw "Open PowerShell as Administrator, then run this script. SVPQ's temporary firewall rule requires elevation."
    }

    $Loader = Join-Path $RepoRoot "Load-ChronoEnvironment.ps1"
    $Orchestrator = Join-Path $RepoRoot "scripts\Deploy-ChronoEndToEnd.ps1"

    if (-not (Test-Path -LiteralPath $Loader -PathType Leaf)) {
        throw "Missing environment loader: $Loader"
    }
    if (-not (Test-Path -LiteralPath $Orchestrator -PathType Leaf)) {
        throw "Missing SVPQ orchestrator: $Orchestrator"
    }

    $LogFullPath = [IO.Path]::GetFullPath((Join-Path $RepoRoot $LogPath))
    $LogDirectory = Split-Path -Parent $LogFullPath
    if (-not (Test-Path -LiteralPath $LogDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $LogDirectory -Force | Out-Null
    }

    Write-Host "Loading Chrono tool environment..." -ForegroundColor Cyan
    . $Loader

    foreach ($CommandName in @("docker", "kubectl", "helm", "kind", "git", "python")) {
        if (-not (Get-Command $CommandName -ErrorAction SilentlyContinue)) {
            throw "Required command not found after environment loading: $CommandName"
        }
    }

    Write-Host "`nStarting Chrono SVPQ orchestrator..." -ForegroundColor Cyan
    Write-Host "Version: $Version"
    Write-Host "Output:  $OutputDirectory"
    Write-Host "Log:     $LogFullPath"
    Write-Host "The orchestrator controls the temporary firewall rule and cleanup."

    $ResolvedOutput = [IO.Path]::GetFullPath((Join-Path $RepoRoot $OutputDirectory))

    # Run in this process so the loaded PATH is inherited naturally.
    # Capture all PowerShell streams in one log file.
    & $Orchestrator -Version $Version -OutputDirectory $ResolvedOutput *> $LogFullPath
    $RunSucceeded = $?

    Write-Host "`n========== CHRONO SVPQ RESULT ==========" -ForegroundColor Cyan
    if ($RunSucceeded) {
        Write-Host "Orchestrator completed. Review the log and evidence before declaring qualification." -ForegroundColor Green
        Write-Host "Log: $LogFullPath"
        Get-Content -LiteralPath $LogFullPath -Tail 60
        exit 0
    } else {
        Write-Host "Orchestrator reported failure. The log is preserved for diagnosis." -ForegroundColor Red
        Write-Host "Log: $LogFullPath"
        Get-Content -LiteralPath $LogFullPath -Tail 100
        exit 1
    }
}
catch {
    Write-Host "`nCHRONO SVPQ LAUNCH FAILED: $($_.Exception.Message)" -ForegroundColor Red
    if ($LogFullPath -and (Test-Path -LiteralPath $LogFullPath)) {
        Write-Host "Existing log: $LogFullPath"
    }
    exit 1
}
