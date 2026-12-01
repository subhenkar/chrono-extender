<#
.SYNOPSIS
    Audits the Windows 11 workstation and Chrono repository prerequisites.
#>

[CmdletBinding()]
param(
    [switch]$RequireClusterTools
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$Results = @()
$Failures = 0

function Add-Check {
    param([string]$Component, [string]$Status, [string]$Detail)
    $script:Results += [PSCustomObject]@{
        Component = $Component
        Status    = $Status
        Detail    = $Detail
    }
    if ($Status -eq "FAIL") {
        $script:Failures++
    }
}

# 1. PowerShell
$PsVer = $PSVersionTable.PSVersion.ToString()
if ($PSVersionTable.PSVersion.Major -ge 5) {
    Add-Check "PowerShell" "PASS" "v$PsVer"
}
else {
    Add-Check "PowerShell" "FAIL" "v$PsVer (requires 5.1+)"
}

# 2. Python 3.12+
if (Get-Command python -ErrorAction SilentlyContinue) {
    $PyOut = (& python --version 2>&1).ToString().Trim()
    if ($PyOut -match "Python\s+3\.(\d+)" -and [int]$Matches[1] -ge 12) {
        Add-Check "Python" "PASS" $PyOut
    }
    else {
        Add-Check "Python" "FAIL" "$PyOut (requires Python 3.12+)"
    }
}
else {
    Add-Check "Python" "FAIL" "python not found on PATH"
}

# 3. Git
if (Get-Command git -ErrorAction SilentlyContinue) {
    Add-Check "Git" "PASS" ((& git --version 2>&1).ToString().Trim())
}
else {
    Add-Check "Git" "WARN" "git not found on PATH"
}

# 4. Docker CLI & Daemon
$ClusterStatus = if ($RequireClusterTools) { "FAIL" } else { "WARN" }
if (Get-Command docker -ErrorAction SilentlyContinue) {
    $DockerVer = (& docker --version 2>&1).ToString().Trim()
    & docker info 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Add-Check "Docker" "PASS" "$DockerVer (daemon running)"
    }
    else {
        Add-Check "Docker" $ClusterStatus "$DockerVer (daemon not running)"
    }
}
else {
    Add-Check "Docker" $ClusterStatus "docker CLI not found on PATH"
}

# 5. Helm 3
if (Get-Command helm -ErrorAction SilentlyContinue) {
    $HelmVer = (& helm version --short 2>&1).ToString().Trim()
    Add-Check "Helm" "PASS" $HelmVer
}
else {
    Add-Check "Helm" $ClusterStatus "helm CLI not found on PATH"
}

# 6. kubectl
if (Get-Command kubectl -ErrorAction SilentlyContinue) {
    $KubeVer = (& kubectl version --client --output=json 2>$null | ConvertFrom-Json).clientVersion.gitVersion
    if (-not $KubeVer) { $KubeVer = "installed" }
    Add-Check "kubectl" "PASS" $KubeVer
}
else {
    Add-Check "kubectl" $ClusterStatus "kubectl not found on PATH"
}

# 7. kind
if (Get-Command kind -ErrorAction SilentlyContinue) {
    $KindVer = (& kind version 2>&1).ToString().Trim()
    Add-Check "kind" "PASS" $KindVer
}
else {
    Add-Check "kind" $ClusterStatus "kind not found on PATH"
}

# 8. Repository structure
$RequiredPaths = @(
    "app\app.py",
    "app\chrono\http_server.py",
    "Dockerfile",
    "helm\placement-webhook\Chart.yaml",
    "scheduler\kube-scheduler-config.yaml",
    "offline\config\kind-config.yaml",
    "tests\test_extender.py"
)
$Missing = @($RequiredPaths | Where-Object { -not (Test-Path (Join-Path $RepoRoot $_)) })
if ($Missing.Count -eq 0) {
    Add-Check "Repo Layout" "PASS" "All core Chrono paths present"
}
else {
    Add-Check "Repo Layout" "FAIL" "Missing: $($Missing -join ', ')"
}

$Results | Format-Table -AutoSize

if ($Failures -gt 0) {
    Write-Error "Environment audit failed with $Failures required check(s) failing."
    exit 1
}

Write-Host "PASS: Environment audit completed with 0 failures."
exit 0
