<#
.SYNOPSIS
    Verifies offline bundle completeness, file sizes, and SHA-256 checksums.
#>

[CmdletBinding()]
param(
    [string]$BundlePath = ""
)

$ErrorActionPreference = "Stop"

try {
    if ([string]::IsNullOrWhiteSpace($BundlePath)) {
        $BundlePath = Split-Path -Parent $PSScriptRoot
    }
    $ResolvedRoot = (Resolve-Path $BundlePath).Path
    $ManifestPath = Join-Path $ResolvedRoot "bundle-manifest.json"
    $SumsPath = Join-Path $ResolvedRoot "SHA256SUMS"

    if (-not (Test-Path $ManifestPath)) { throw "Missing bundle-manifest.json at $ManifestPath" }
    if (-not (Test-Path $SumsPath)) { throw "Missing SHA256SUMS at $SumsPath" }

    $Manifest = Get-Content -Path $ManifestPath -Raw | ConvertFrom-Json
    if (-not $Manifest.files) { throw "bundle-manifest.json contains no 'files' entries." }

    $SumMap = @{}
    foreach ($Line in (Get-Content -Path $SumsPath)) {
        if ([string]::IsNullOrWhiteSpace($Line)) { continue }
        if ($Line -match "^([a-fA-F0-9]{64})\s+(.+)$") {
            $SumMap[$Matches[2].Replace("\", "/")] = $Matches[1].ToLowerInvariant()
        }
        else {
            throw "Malformed line in SHA256SUMS: $Line"
        }
    }

    $Failures = 0
    foreach ($Entry in $Manifest.files) {
        $RelPath = $Entry.path.Replace("\", "/")
        $FullPath = Join-Path $ResolvedRoot $RelPath
        if (-not (Test-Path $FullPath)) {
            Write-Host "FAIL [MISSING]: $RelPath" -ForegroundColor Red
            $Failures++
            continue
        }
        $ActualSize = (Get-Item $FullPath).Length
        if ($ActualSize -ne [int64]$Entry.size_bytes) {
            Write-Host "FAIL [SIZE]: $RelPath (expected $($Entry.size_bytes), got $ActualSize)" -ForegroundColor Red
            $Failures++
            continue
        }
        $ActualHash = (Get-FileHash -Path $FullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($ActualHash -ne $Entry.sha256.ToLowerInvariant()) {
            Write-Host "FAIL [SHA256]: $RelPath" -ForegroundColor Red
            $Failures++
            continue
        }
        if ($SumMap.ContainsKey($RelPath) -and $SumMap[$RelPath] -ne $ActualHash) {
            Write-Host "FAIL [SHA256SUMS]: $RelPath" -ForegroundColor Red
            $Failures++
            continue
        }
        Write-Host "PASS: $RelPath ($ActualSize bytes)"
    }

    $ManifestHash = (Get-FileHash -Path $ManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if (-not $SumMap.ContainsKey("bundle-manifest.json") -or $SumMap["bundle-manifest.json"] -ne $ManifestHash) {
        Write-Host "FAIL [SHA256SUMS]: bundle-manifest.json" -ForegroundColor Red
        $Failures++
    }
    else {
        Write-Host "PASS: bundle-manifest.json"
    }

    if ($Failures -gt 0) {
        throw "Bundle verification failed with $Failures error(s)."
    }

    Write-Host "PASS: All bundle files verified against bundle-manifest.json and SHA256SUMS."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
