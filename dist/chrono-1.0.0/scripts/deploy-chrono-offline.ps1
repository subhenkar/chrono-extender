<#
.SYNOPSIS
    Deploys Chrono offline from the verified bundle chart into the local kind cluster.
#>

[CmdletBinding()]
param(
    [string]$BundlePath = (Split-Path -Parent $PSScriptRoot),
    [string]$Namespace = "chrono-system",
    [string]$ReleaseName = "chrono",
    [int]$RegistryPort = 5001
)

$ErrorActionPreference = "Stop"

try {
    $ResolvedRoot = (Resolve-Path $BundlePath).Path
    $VerifyScript = Join-Path $PSScriptRoot "verify-bundle.ps1"
    & $VerifyScript -BundlePath $ResolvedRoot
    if ($LASTEXITCODE -ne 0) { throw "Bundle verification failed." }

    $Manifest = Get-Content -Path (Join-Path $ResolvedRoot "bundle-manifest.json") -Raw | ConvertFrom-Json
    $ChartArchive = Join-Path $ResolvedRoot $Manifest.chart.archive
    $ImageRepo = "localhost:${RegistryPort}/$($Manifest.image.repository)"
    $ImageTag = $Manifest.image.tag

    Write-Host "Deploying $ReleaseName from $ChartArchive into namespace $Namespace..."
    & helm upgrade --install $ReleaseName $ChartArchive `
        --namespace $Namespace `
        --create-namespace `
        --set "image.repository=$ImageRepo" `
        --set "image.tag=$ImageTag" `
        --set "image.pullPolicy=IfNotPresent" `
        --set "extender.logLevel=DEBUG" `
        --wait --timeout 120s
    if ($LASTEXITCODE -ne 0) { throw "helm upgrade --install failed." }

    & kubectl rollout status deployment/${ReleaseName}-placement-webhook -n $Namespace --timeout=120s
    if ($LASTEXITCODE -ne 0) { throw "Chrono deployment did not become ready." }

    Write-Host "PASS: Chrono deployed offline in namespace '$Namespace'."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
