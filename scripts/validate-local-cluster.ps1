<#
.SYNOPSIS
    Validates or cleans up the Part 3 local kind cluster and registry.
#>

[CmdletBinding()]
param(
    [string]$BundlePath = "",
    [string]$ClusterName = "chrono-part3",
    [string]$RegistryName = "chrono-registry",
    [switch]$Cleanup
)

$ErrorActionPreference = "Stop"

try {
    if ($Cleanup) {
        Write-Host "Cleaning up kind cluster '$ClusterName' and local registry '$RegistryName'..."
        $Clusters = & kind get clusters 2>$null
        if ($Clusters -contains $ClusterName) {
            & kind delete cluster --name $ClusterName
            if ($LASTEXITCODE -ne 0) { throw "Failed to delete kind cluster '$ClusterName'." }
        }
        $RegExists = & docker ps -a --filter "name=^${RegistryName}$" --format "{{.Names}}" 2>$null
        if (-not [string]::IsNullOrWhiteSpace($RegExists)) {
            & docker rm -f $RegistryName | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Failed to remove registry container '$RegistryName'." }
        }
        Write-Host "PASS: Cleanup completed."
        exit 0
    }

    if ([string]::IsNullOrWhiteSpace($BundlePath)) {
        throw "Provide -BundlePath to run validation, or -Cleanup to tear down the test environment."
    }

    $Resolved = (Resolve-Path $BundlePath).Path
    & (Join-Path $Resolved "scripts\run-scheduling-validation.ps1") -BundlePath $Resolved
    exit $LASTEXITCODE
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
