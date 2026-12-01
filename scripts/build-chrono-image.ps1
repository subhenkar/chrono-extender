<#
.SYNOPSIS
    Builds the Chrono placement-webhook container image from the repository root.
#>

[CmdletBinding()]
param(
    [string]$ImageRepository = "chrono/placement-webhook",
    [string]$ImageTag = "1.0.0",
    [string]$Platform = "linux/amd64",
    [switch]$NoCache,
    [switch]$SkipPart1Tests,
    [string]$SkipReason = "",
    [switch]$Push
)

$ErrorActionPreference = "Stop"

if ($ImageTag -eq "latest" -or $ImageTag -eq "dev" -or [string]::IsNullOrWhiteSpace($ImageTag)) {
    throw "ImageTag must be an explicit release version (cannot be empty, 'latest', or 'dev')."
}

$RepoRoot = Split-Path -Parent $PSScriptRoot
$OriginalLocation = Get-Location

try {
    Set-Location $RepoRoot

    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        throw "Docker CLI is not installed or not on PATH."
    }

    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & docker info 2>$null | Out-Null
        $DockerRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($DockerRc -ne 0) {
        throw "Docker daemon is not running or not reachable."
    }

    if (-not $SkipPart1Tests) {
        Write-Host "[1/2] Running Part 1 regression tests..."
        $PrevEAP = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            & python -m unittest discover -s tests -p "test_*.py" -v
            $PyRc = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $PrevEAP
        }
        if ($PyRc -ne 0) {
            throw "Part 1 regression tests failed."
        }
    }
    else {
        if ([string]::IsNullOrWhiteSpace($SkipReason)) {
            throw "Provide -SkipReason when using -SkipPart1Tests."
        }
        Write-Warning "Skipping Part 1 tests: $SkipReason"
    }

    $VcsRef = "unknown"
    if (Get-Command git -ErrorAction SilentlyContinue) {
        $PrevEAP = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            $GitRev = & git rev-parse --short HEAD 2>$null
            $GitRc = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $PrevEAP
        }
        if ($GitRc -eq 0 -and -not [string]::IsNullOrWhiteSpace($GitRev)) {
            $VcsRef = $GitRev.Trim()
        }
    }
    $BuildDate = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    $ImageRef = "${ImageRepository}:${ImageTag}"

    $BuildArgs = @(
        "build",
        "--platform", $Platform,
        "--tag", $ImageRef,
        "--build-arg", "CHRONO_VERSION=$ImageTag",
        "--build-arg", "CHRONO_VCS_REF=$VcsRef",
        "--build-arg", "CHRONO_BUILD_DATE=$BuildDate"
    )
    if ($NoCache) {
        $BuildArgs += "--no-cache"
    }
    $BuildArgs += "."

    Write-Host "[2/2] Building container image $ImageRef ($Platform)..."
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & docker @BuildArgs
        $BuildRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($BuildRc -ne 0) {
        throw "docker build failed with exit code $BuildRc."
    }

    if ($Push) {
        Write-Host "Pushing image $ImageRef..."
        $PrevEAP = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            & docker push $ImageRef
            $PushRc = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $PrevEAP
        }
        if ($PushRc -ne 0) {
            throw "docker push failed with exit code $PushRc."
        }
    }

    Write-Host "BUILT_IMAGE=$ImageRef"
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
finally {
    Set-Location $OriginalLocation
}
