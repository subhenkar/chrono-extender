<#
.SYNOPSIS
    Verifies the offline bundle, ensures the local registry is running, and imports the bundled Chrono image.
#>

[CmdletBinding()]
param(
    [string]$BundlePath = (Split-Path -Parent $PSScriptRoot),
    [string]$RegistryName = "chrono-registry",
    [int]$RegistryPort = 5001
)

$ErrorActionPreference = "Stop"

try {
    $ResolvedRoot = (Resolve-Path $BundlePath).Path
    $VerifyScript = Join-Path $PSScriptRoot "verify-bundle.ps1"
    & $VerifyScript -BundlePath $ResolvedRoot
    if ($LASTEXITCODE -ne 0) { throw "Bundle verification failed; aborting image import." }

    $Manifest = Get-Content -Path (Join-Path $ResolvedRoot "bundle-manifest.json") -Raw | ConvertFrom-Json
    $ImageTar = Join-Path $ResolvedRoot "images\chrono-image.tar"

    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $ExistingReg = & docker ps -a --filter "name=^${RegistryName}$" --format "{{.Names}}"
        $PsRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($PsRc -ne 0) { throw "Docker daemon is not reachable." }

    if ([string]::IsNullOrWhiteSpace($ExistingReg)) {
        $RegTar = Join-Path $ResolvedRoot "images\registry-image.tar"
        if (Test-Path $RegTar) {
            Write-Host "Loading bundled registry:2 image..."
            $PrevEAP = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            try {
                & docker load -i $RegTar
                $RegLoadRc = $LASTEXITCODE
            }
            finally {
                $ErrorActionPreference = $PrevEAP
            }
            if ($RegLoadRc -ne 0) { throw "Failed to load registry-image.tar" }
        }
        Write-Host "Starting local registry '$RegistryName' on 127.0.0.1:$RegistryPort..."
        $PrevEAP = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            & docker run -d --restart=always -p "127.0.0.1:${RegistryPort}:5000" --name $RegistryName registry:2 | Out-Null
            $RegRunRc = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $PrevEAP
        }
        if ($RegRunRc -ne 0) { throw "Failed to start local registry container '$RegistryName'." }
    }
    else {
        $PrevEAP = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            & docker start $RegistryName | Out-Null
            $RegStartRc = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $PrevEAP
        }
        if ($RegStartRc -ne 0) { throw "Failed to start existing registry '$RegistryName'." }
    }

    Write-Host "Loading bundled Chrono image archive..."
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & docker load -i $ImageTar
        $LoadRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($LoadRc -ne 0) { throw "docker load failed for $ImageTar." }

    $SourceRef = "$($Manifest.image.repository):$($Manifest.image.tag)"
    $LoadedId = (& docker image inspect $SourceRef --format "{{.Id}}").Trim()
    if ($LASTEXITCODE -ne 0) { throw "Loaded image $SourceRef not found after docker load." }
    if ($Manifest.image.image_id -and $LoadedId -ne $Manifest.image.image_id) {
        throw "Image ID mismatch: expected $($Manifest.image.image_id), got $LoadedId."
    }

    $TargetRef = "localhost:${RegistryPort}/$($Manifest.image.repository):$($Manifest.image.tag)"
    Write-Host "Tagging and pushing $TargetRef..."
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & docker tag $SourceRef $TargetRef
        $TagRc = $LASTEXITCODE
        if ($TagRc -eq 0) {
            & docker push $TargetRef
            $PushRc = $LASTEXITCODE
        }
        else {
            $PushRc = $TagRc
        }
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($TagRc -ne 0) { throw "docker tag failed." }
    if ($PushRc -ne 0) { throw "docker push to $TargetRef failed." }

    Write-Host "PASS: Image $TargetRef ($LoadedId) loaded and pushed to local registry."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
