<#
.SYNOPSIS
    Executes the full offline deployment workflow from a verified bundle.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$BundlePath
)

$ErrorActionPreference = "Stop"

try {
    $Resolved = (Resolve-Path $BundlePath).Path
    $ScriptsDir = Join-Path $Resolved "scripts"

    & (Join-Path $ScriptsDir "verify-bundle.ps1") -BundlePath $Resolved
    if ($LASTEXITCODE -ne 0) { throw "Bundle verification failed." }

    & (Join-Path $ScriptsDir "load-image.ps1") -BundlePath $Resolved
    if ($LASTEXITCODE -ne 0) { throw "Image import failed." }

    & (Join-Path $ScriptsDir "create-kind-cluster.ps1") -BundlePath $Resolved
    if ($LASTEXITCODE -ne 0) { throw "kind cluster setup failed." }

    & (Join-Path $ScriptsDir "deploy-chrono-offline.ps1") -BundlePath $Resolved
    if ($LASTEXITCODE -ne 0) { throw "Offline Helm deployment failed." }

    Write-Host "PASS: Chrono offline deployment completed."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
