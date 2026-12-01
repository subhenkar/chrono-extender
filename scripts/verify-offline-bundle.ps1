<#
.SYNOPSIS
    Verifies a Chrono offline bundle directory using its embedded verification script.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$BundlePath
)

$ErrorActionPreference = "Stop"

$Resolved = (Resolve-Path $BundlePath).Path
$VerifyScript = Join-Path $Resolved "scripts\verify-bundle.ps1"
if (-not (Test-Path $VerifyScript)) {
    throw "Missing verify-bundle.ps1 inside $Resolved"
}

& $VerifyScript -BundlePath $Resolved
exit $LASTEXITCODE
