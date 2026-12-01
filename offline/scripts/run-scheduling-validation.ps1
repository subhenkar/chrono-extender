<#
.SYNOPSIS
    Runs end-to-end Kubernetes scheduling validation with synthetic GPU nodes and network checks.
#>

[CmdletBinding()]
param(
    [string]$BundlePath = (Split-Path -Parent $PSScriptRoot),
    [string]$ClusterName = "chrono-part3",
    [string]$ChronoNamespace = "chrono-system",
    [string]$TestNamespace = "chrono-test"
)

$ErrorActionPreference = "Stop"

try {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
    $IntegScripts = Join-Path $RepoRoot "tests\integration\scripts"
    $IntegManifests = Join-Path $RepoRoot "tests\integration\manifests"

    Write-Host "[1/5] Verifying outbound internet is blocked from kind control-plane..."
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $ProbeOut = & docker exec "${ClusterName}-control-plane" python3 -c "import urllib.request; urllib.request.urlopen('https://1.1.1.1', timeout=3)" 2>&1
        $ProbeRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($ProbeRc -eq 0) {
        throw "Outbound network probe unexpectedly succeeded from ${ClusterName}-control-plane."
    }
    Write-Host "PASS: Outbound probe blocked as expected."

    Write-Host "[2/5] Preparing synthetic GPU node capacity..."
    & (Join-Path $IntegScripts "prepare-synthetic-gpu-capacity.ps1") -ClusterName $ClusterName
    if ($LASTEXITCODE -ne 0) { throw "Synthetic GPU node preparation failed." }

    Write-Host "[3/5] Submitting 1-GPU workload (capacity-binpack should pick small worker)..."
    & kubectl apply -f (Join-Path $IntegManifests "test-namespace.yaml")
    & kubectl delete pod chrono-gpu-smoke-pod -n $TestNamespace --ignore-not-found=true | Out-Null
    & kubectl apply -f (Join-Path $IntegManifests "gpu-workload.yaml")
    if ($LASTEXITCODE -ne 0) { throw "Failed to apply gpu-workload.yaml." }

    & (Join-Path $IntegScripts "assert-scheduling-result.ps1") `
        -Namespace $TestNamespace `
        -PodName "chrono-gpu-smoke-pod" `
        -ExpectedNode "${ClusterName}-worker"
    if ($LASTEXITCODE -ne 0) { throw "Scheduling assertion failed for 1-GPU pod." }

    Write-Host "[4/5] Verifying Chrono /filter and /prioritize invocation in logs..."
    & (Join-Path $IntegScripts "assert-extender-invocation.ps1") -Namespace $ChronoNamespace
    if ($LASTEXITCODE -ne 0) { throw "Extender invocation assertion failed." }

    Write-Host "[5/5] Verifying determinism on clean repeat run..."
    & kubectl delete pod chrono-gpu-smoke-pod -n $TestNamespace --ignore-not-found=true | Out-Null
    & kubectl apply -f (Join-Path $IntegManifests "gpu-workload.yaml")
    & (Join-Path $IntegScripts "assert-scheduling-result.ps1") `
        -Namespace $TestNamespace `
        -PodName "chrono-gpu-smoke-pod" `
        -ExpectedNode "${ClusterName}-worker"
    if ($LASTEXITCODE -ne 0) { throw "Determinism check failed on repeat run." }

    Write-Host "PASS: End-to-end offline scheduling validation succeeded."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
