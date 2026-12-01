<#
.SYNOPSIS
    Assembles and checksums the previous-approved rollback bundle under release\artifacts\rollback\v1.0.0.
#>

[CmdletBinding()]
param(
    [string]$BundleSource = ".\dist\chrono-1.0.0",
    [string]$RollbackVersion = "v1.0.0"
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
$SrcDir = [System.IO.Path]::GetFullPath((Join-Path $RepoRoot $BundleSource))
$DestDir = Join-Path $RepoRoot ("release\artifacts\rollback\" + $RollbackVersion)

if (-not (Test-Path -LiteralPath $SrcDir -PathType Container)) {
    throw "Source bundle directory not found: $SrcDir"
}

New-Item -ItemType Directory -Path $DestDir -Force | Out-Null

$CopyMap = @{
    (Join-Path $SrcDir "images\chrono-image.tar")               = "chrono-image.tar"
    (Join-Path $SrcDir "charts\placement-webhook-1.0.0.tgz")    = "placement-webhook-1.0.0.tgz"
    (Join-Path $RepoRoot "helm\placement-webhook\values.yaml")  = "values.yaml"
    (Join-Path $SrcDir "config\kube-scheduler-config.yaml")     = "kube-scheduler-config.yaml"
    (Join-Path $SrcDir "bundle-manifest.json")                  = "bundle-manifest.json"
}

foreach ($Entry in $CopyMap.GetEnumerator()) {
    if (-not (Test-Path -LiteralPath $Entry.Key -PathType Leaf)) {
        throw "Required rollback artifact missing: $($Entry.Key)"
    }
    Copy-Item -LiteralPath $Entry.Key -Destination (Join-Path $DestDir $Entry.Value) -Force
}

$CheckFiles = @(
    "chrono-image.tar",
    "placement-webhook-1.0.0.tgz",
    "values.yaml",
    "kube-scheduler-config.yaml",
    "bundle-manifest.json",
    "ROLLBACK-INSTRUCTIONS.md"
)

$SumLines = @()
foreach ($Name in $CheckFiles) {
    $Path = Join-Path $DestDir $Name
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing expected file in rollback bundle: $Path"
    }
    $Hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    $SumLines += "$Hash  $Name"
}

$SumLines | Set-Content -LiteralPath (Join-Path $DestDir "SHA256SUMS") -Encoding ascii
Write-Host "PASS: Rollback bundle assembled and checksummed at $DestDir"
exit 0
