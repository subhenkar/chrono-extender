<#
.SYNOPSIS
    End-to-end Chrono build, Helm validation, offline bundle, kind deployment, and scheduling validation orchestrator.
#>

[CmdletBinding()]
param(
    [string]$Version = "1.0.0",
    [string]$OutputDirectory = ".\dist\chrono-1.0.0",
    [switch]$SkipSelfTest,
    [switch]$SkipNetworkBlock,
    [switch]$Cleanup
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$OriginalLocation = Get-Location

try {
    Set-Location $RepoRoot

    if ($Cleanup) {
        Write-Host "[Cleanup] Tearing down local kind cluster and registry..."
        & (Join-Path $PSScriptRoot "validate-local-cluster.ps1") -Cleanup
        exit $LASTEXITCODE
    }

    Write-Host "=== Step 1/7: Environment Audit ==="
    & (Join-Path $PSScriptRoot "Invoke-ChronoEnvironmentAudit.ps1") -RequireClusterTools
    if ($LASTEXITCODE -ne 0) { throw "Environment audit failed." }

    if (-not $SkipSelfTest) {
        Write-Host "=== Step 2/7: Self-Test Suite ==="
        & (Join-Path $PSScriptRoot "Invoke-ChronoSelfTest.ps1")
        if ($LASTEXITCODE -ne 0) { throw "Self-test failed." }
    }

    Write-Host "=== Step 3/7: Build & Verify Container Image ==="
    & (Join-Path $PSScriptRoot "build-chrono-image.ps1") -ImageTag $Version -SkipPart1Tests -SkipReason "Already executed in Step 2"
    if ($LASTEXITCODE -ne 0) { throw "Container image build failed." }
    & (Join-Path $PSScriptRoot "verify-chrono-image.ps1") -ImageTag $Version
    if ($LASTEXITCODE -ne 0) { throw "Container image verification failed." }

    Write-Host "=== Step 4/7: Validate Helm Chart ==="
    & (Join-Path $PSScriptRoot "validate-chrono-chart.ps1")
    if ($LASTEXITCODE -ne 0) { throw "Helm chart validation failed." }

    Write-Host "=== Step 5/7: Build & Verify Offline Bundle ==="
    & (Join-Path $PSScriptRoot "build-offline-bundle.ps1") -Version $Version -OutputDirectory $OutputDirectory -Overwrite
    if ($LASTEXITCODE -ne 0) { throw "Offline bundle build failed." }

    Write-Host "=== Step 6/7: Deploy Offline to Local kind Cluster ==="
    & (Join-Path $PSScriptRoot "deploy-offline.ps1") -BundlePath $OutputDirectory
    if ($LASTEXITCODE -ne 0) { throw "Offline deployment failed." }

    Write-Host "=== Step 7/7: Scheduling Validation & Evidence Capture ==="
    if (-not $SkipNetworkBlock) {
        & (Join-Path $RepoRoot "offline\scripts\block-outbound-network.ps1") -Enable
        try {
            & (Join-Path $RepoRoot "offline\scripts\run-scheduling-validation.ps1") -BundlePath $OutputDirectory
            if ($LASTEXITCODE -ne 0) { throw "Scheduling validation failed." }
        }
        finally {
            & (Join-Path $RepoRoot "offline\scripts\block-outbound-network.ps1") -Disable
        }
    }
    else {
        Write-Warning "Skipping firewall outbound block (-SkipNetworkBlock specified)."
        & (Join-Path $RepoRoot "offline\scripts\run-scheduling-validation.ps1") -BundlePath $OutputDirectory
        if ($LASTEXITCODE -ne 0) { throw "Scheduling validation failed." }
    }

    & (Join-Path $RepoRoot "offline\scripts\collect-validation-evidence.ps1") -OutputDirectory ".\offline\evidence"
    if ($LASTEXITCODE -ne 0) { throw "Evidence collection failed." }

    Write-Host "PASS: Chrono end-to-end build, deployment, and validation completed."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
finally {
    Set-Location $OriginalLocation
}
