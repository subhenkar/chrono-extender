<#
.SYNOPSIS
    Builds, packages, checksums, verifies, and zips the Chrono offline bundle.
#>

[CmdletBinding()]
param(
    [string]$Version = "1.0.0",
    [string]$OutputDirectory = ".\dist\chrono-1.0.0",
    [string]$ImageRepository = "chrono/placement-webhook",
    [string]$ChartPath = ".\helm\placement-webhook",
    [switch]$Overwrite
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
$OriginalLocation = Get-Location

try {
    Set-Location $RepoRoot

    foreach ($Cmd in @("docker", "helm")) {
        if (-not (Get-Command $Cmd -ErrorAction SilentlyContinue)) {
            throw "$Cmd CLI is required and was not found on PATH."
        }
    }

    $ImageRef = "${ImageRepository}:${Version}"
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $ImageId = (& docker image inspect $ImageRef --format "{{.Id}}" 2>$null)
        $InspectRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($InspectRc -ne 0 -or [string]::IsNullOrWhiteSpace($ImageId)) {
        throw "Image $ImageRef not found locally. Run scripts/build-chrono-image.ps1 first."
    }
    $ImageId = $ImageId.Trim()

    if ([System.IO.Path]::IsPathRooted($OutputDirectory)) {
        $TargetDir = [System.IO.Path]::GetFullPath($OutputDirectory)
    }
    else {
        $TargetDir = [System.IO.Path]::GetFullPath((Join-Path $RepoRoot $OutputDirectory))
    }

    if (Test-Path $TargetDir) {
        if (-not $Overwrite) {
            throw "OutputDirectory '$TargetDir' already exists. Pass -Overwrite to replace it."
        }
        Remove-Item -Path $TargetDir -Recurse -Force
    }

    foreach ($Sub in @("images", "charts", "config", "scripts", "evidence")) {
        New-Item -ItemType Directory -Path (Join-Path $TargetDir $Sub) -Force | Out-Null
    }

    Write-Host "[1/6] Linting and rendering Helm chart..."
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & helm lint $ChartPath
        $LintRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($LintRc -ne 0) { throw "helm lint failed." }

    $RenderedDir = Join-Path $RepoRoot "rendered"
    if (-not (Test-Path $RenderedDir)) { New-Item -ItemType Directory -Path $RenderedDir | Out-Null }
    $RenderedYamlPath = Join-Path $RenderedDir "placement-webhook.yaml"
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & helm template chrono $ChartPath --namespace chrono-system `
            --set "image.repository=localhost:5001/$ImageRepository" `
            --set "image.tag=$Version" | Set-Content -Path $RenderedYamlPath -Encoding utf8
        $TemplateRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($TemplateRc -ne 0) { throw "helm template failed." }

    Write-Host "[2/6] Packaging Helm chart..."
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & helm package $ChartPath --destination (Join-Path $TargetDir "charts") | Out-Null
        $PkgRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($PkgRc -ne 0) { throw "helm package failed." }
    $ChartArchiveName = "placement-webhook-${Version}.tgz"

    Write-Host "[3/6] Exporting container images to tar..."
    $ImageTar = Join-Path $TargetDir "images\chrono-image.tar"
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & docker save -o $ImageTar $ImageRef
        $SaveRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($SaveRc -ne 0) { throw "docker save failed for $ImageRef." }

    $RegTar = Join-Path $TargetDir "images\registry-image.tar"
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & docker image inspect registry:2 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Pulling registry:2 for offline bundle..."
            & docker pull registry:2
            if ($LASTEXITCODE -ne 0) { throw "docker pull registry:2 failed." }
        }
        & docker save -o $RegTar registry:2
        if ($LASTEXITCODE -ne 0) { throw "docker save failed for registry:2." }
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }

    Write-Host "[4/6] Copying configuration, scripts, and documentation..."
    Copy-Item -Path (Join-Path $RepoRoot "offline\config\*") -Destination (Join-Path $TargetDir "config") -Force
    Copy-Item -Path (Join-Path $RepoRoot "offline\scripts\*") -Destination (Join-Path $TargetDir "scripts") -Force
    Copy-Item -Path (Join-Path $RepoRoot "offline\README.md") -Destination (Join-Path $TargetDir "README.md") -Force

    Write-Host "[5/6] Generating bundle-manifest.json and SHA256SUMS..."
    $AllFiles = Get-ChildItem -Path $TargetDir -Recurse -File | Sort-Object FullName
    $FileEntries = @()
    $SumLines = @()
    $PrefixLen = $TargetDir.TrimEnd("\").Length + 1
    foreach ($File in $AllFiles) {
        $Rel = $File.FullName.Substring($PrefixLen).Replace("\", "/")
        $Hash = (Get-FileHash -Path $File.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $FileEntries += [ordered]@{
            path       = $Rel
            size_bytes = $File.Length
            sha256     = $Hash
        }
        $SumLines += "$Hash  $Rel"
    }

    $ManifestObj = [ordered]@{
        bundle_format_version = "1.0"
        chrono_version        = $Version
        created_utc           = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        image                 = [ordered]@{
            repository = $ImageRepository
            tag        = $Version
            image_id   = $ImageId
        }
        chart                 = [ordered]@{
            name    = "placement-webhook"
            version = $Version
            archive = "charts/$ChartArchiveName"
        }
        files                 = $FileEntries
    }

    $ManifestPath = Join-Path $TargetDir "bundle-manifest.json"
    $ManifestObj | ConvertTo-Json -Depth 10 | Set-Content -Path $ManifestPath -Encoding utf8
    $ManifestHash = (Get-FileHash -Path $ManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $SumLines += "$ManifestHash  bundle-manifest.json"

    $SumsPath = Join-Path $TargetDir "SHA256SUMS"
    $SumLines | Sort-Object | Set-Content -Path $SumsPath -Encoding utf8

    Write-Host "[6/6] Verifying bundle and creating transfer ZIP..."
    & (Join-Path $TargetDir "scripts\verify-bundle.ps1") -BundlePath $TargetDir
    if ($LASTEXITCODE -ne 0) { throw "Bundle self-verification failed." }

    $ZipPath = "${TargetDir}.zip"
    if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }
    Compress-Archive -Path $TargetDir -DestinationPath $ZipPath

    Write-Host "PASS: Offline bundle built and verified at $TargetDir ($ZipPath)."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
finally {
    Set-Location $OriginalLocation
}
