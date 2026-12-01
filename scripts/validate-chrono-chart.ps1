<#
.SYNOPSIS
    Lints and renders the Chrono placement-webhook Helm chart across test scenarios.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
$ChartDir = Join-Path $RepoRoot "helm\placement-webhook"
$RenderedDir = Join-Path $RepoRoot "rendered"
$OriginalLocation = Get-Location

function Assert-Contains {
    param(
        [string]$Content,
        [string]$Pattern,
        [string]$Message
    )
    if ($Content -notmatch $Pattern) {
        throw "Assertion failed ($Message): pattern '$Pattern' not found."
    }
}

function Invoke-HelmRender {
    param([string[]]$HelmArgs, [string]$OutFile)
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & helm @HelmArgs | Set-Content -Path $OutFile -Encoding utf8
        $Rc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($Rc -ne 0) {
        throw "helm $($HelmArgs -join ' ') failed with exit code $Rc."
    }
}

try {
    Set-Location $RepoRoot

    if (-not (Get-Command helm -ErrorAction SilentlyContinue)) {
        throw "Helm CLI is not installed or not on PATH."
    }

    if (-not (Test-Path $RenderedDir)) {
        New-Item -ItemType Directory -Path $RenderedDir | Out-Null
    }

    Write-Host "[1/5] Running helm lint..."
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & helm lint $ChartDir
        $LintRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($LintRc -ne 0) {
        throw "helm lint failed."
    }

    Write-Host "[2/5] Rendering default values..."
    $DefaultOut = Join-Path $RenderedDir "default.yaml"
    Invoke-HelmRender @("template", "chrono", $ChartDir, "--namespace", "chrono-system") $DefaultOut
    $DefaultYaml = Get-Content -Path $DefaultOut -Raw
    Assert-Contains $DefaultYaml "image:\s*`"chrono/placement-webhook:1\.0\.0`"" "default image"
    Assert-Contains $DefaultYaml "path:\s*/healthz" "liveness probe"
    Assert-Contains $DefaultYaml "path:\s*/readyz" "readiness probe"
    Assert-Contains $DefaultYaml "runAsNonRoot:\s*true" "non-root securityContext"
    Assert-Contains $DefaultYaml "readOnlyRootFilesystem:\s*true" "readOnlyRootFilesystem"
    Assert-Contains $DefaultYaml "type:\s*ClusterIP" "ClusterIP service"
    Assert-Contains $DefaultYaml "http://chrono-placement-webhook\.chrono-system\.svc:8888" "default service URL"
    Assert-Contains $DefaultYaml "schedulerName:\s*`"gpu-scheduler`"" "schedulerName"
    Assert-Contains $DefaultYaml "ignoredByScheduler:\s*false" "ignoredByScheduler false"
    if ($DefaultYaml -match "kind:\s*PodDisruptionBudget") {
        throw "PodDisruptionBudget should be disabled by default."
    }
    if ($DefaultYaml -match "<no value>") {
        throw "Unresolved <no value> placeholder detected in default render."
    }

    Write-Host "[3/5] Rendering custom release and namespace..."
    $CustomOut = Join-Path $RenderedDir "custom-namespace.yaml"
    Invoke-HelmRender @("template", "gpu-extender", $ChartDir, "--namespace", "ml-sched") $CustomOut
    $CustomYaml = Get-Content -Path $CustomOut -Raw
    Assert-Contains $CustomYaml "http://gpu-extender-placement-webhook\.ml-sched\.svc:8888" "custom service URL"

    Write-Host "[4/5] Rendering image digest override..."
    $Digest = "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    $DigestOut = Join-Path $RenderedDir "digest-override.yaml"
    Invoke-HelmRender @("template", "chrono", $ChartDir, "--namespace", "chrono-system", "--set", "image.digest=$Digest") $DigestOut
    $DigestYaml = Get-Content -Path $DigestOut -Raw
    Assert-Contains $DigestYaml "chrono/placement-webhook:1\.0\.0@$Digest" "digest image reference"

    Write-Host "[5/5] Rendering multi-replica with PDB enabled..."
    $PdbOut = Join-Path $RenderedDir "multi-replica-pdb.yaml"
    Invoke-HelmRender @("template", "chrono", $ChartDir, "--namespace", "chrono-system", "--set", "replicaCount=2", "--set", "podDisruptionBudget.enabled=true", "--set", "podDisruptionBudget.maxUnavailable=1") $PdbOut
    $PdbYaml = Get-Content -Path $PdbOut -Raw
    Assert-Contains $PdbYaml "kind:\s*PodDisruptionBudget" "PDB rendered"
    Assert-Contains $PdbYaml "maxUnavailable:\s*1" "PDB maxUnavailable"

    Write-Host "PASS: Helm lint and all 4 render scenarios validated. Rendered YAML saved under rendered\."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
finally {
    Set-Location $OriginalLocation
}
