[CmdletBinding()]
param(
    [string]$RepoRoot = (Get-Location).Path,
    [string]$ClusterName = "chrono-part3",
    [string]$Context = "kind-chrono-part3",
    [string]$Image = "chrono/placement-webhook:1.0.0-contractfix1",
    [int]$RolloutTimeoutSeconds = 180,
    [int]$ScheduleTimeoutSeconds = 120
)
$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments, [string]$Label)
    Write-Host "`n[$Label] $Exe $($Arguments -join ' ')" -ForegroundColor Cyan
    $token = [Guid]::NewGuid().ToString("N")
    $stdout = Join-Path $env:TEMP "chrono-native-$token.out"
    $stderr = Join-Path $env:TEMP "chrono-native-$token.err"
    try {
        # Start-Process keeps native stderr separate from PowerShell's error pipeline
        # (important on Windows PowerShell 5.1 with Docker BuildKit).
        $quoted = @()
        foreach ($arg in $Arguments) {
            $a = [string]$arg
            if ($a -match '[\s"]') {
                $a = '"' + ($a -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
            }
            $quoted += $a
        }
        $proc = Start-Process -FilePath $Exe -ArgumentList ($quoted -join ' ') `
            -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        if (Test-Path $stdout) {
            Get-Content $stdout | ForEach-Object { Write-Host "$_" }
        }
        if (Test-Path $stderr) {
            Get-Content $stderr | ForEach-Object { Write-Host "$_" -ForegroundColor DarkGray }
        }
        if ($proc.ExitCode -ne 0) {
            throw "$Label failed (exit $($proc.ExitCode)); see native output immediately above."
        }
        if (Test-Path $stdout) { return ,(Get-Content $stdout) }
        return @()
    }
    finally {
        Remove-Item $stdout,$stderr -Force -ErrorAction SilentlyContinue
    }
}
function Get-KubectlText {
    param([string[]]$Arguments)
    $out = @(& kubectl --context $Context @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($Arguments -join ' ') failed: $($out -join "`n")" }
    return ($out -join "`n")
}
$RepoRoot = [IO.Path]::GetFullPath($RepoRoot)
$Dockerfile = Join-Path $RepoRoot "Dockerfile"
$TestsDir = Join-Path $RepoRoot "tests"
$Workload = Join-Path $RepoRoot "tests\integration\manifests\gpu-workload.yaml"
if (-not (Test-Path $Dockerfile) -or -not (Test-Path $Workload)) {
    throw "Run from the Chrono repo root or pass -RepoRoot. Required Dockerfile/tests/integration manifest not found."
}
foreach ($tool in @("docker","kubectl","kind","python")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "$tool is not available on PATH. Load the Chrono environment first." }
}
Push-Location $RepoRoot
try {
    Write-Host "CHRONO CONTRACT-FIX DEPLOYMENT" -ForegroundColor Green
    Write-Host "Repo: $RepoRoot"
    Write-Host "Cluster: $ClusterName ($Context)"
    Write-Host "Image: $Image"

    # Guard rails: preserve the existing cluster and prove we are targeting it.
    $ctx = (& kubectl config current-context 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $ctx -ne $Context) { throw "Current kubectl context is '$ctx', expected '$Context'. No changes made." }
    Invoke-Native docker @("info") "Docker daemon check" | Out-Null
    $clusters = @(& kind get clusters 2>&1)
    if ($LASTEXITCODE -ne 0 -or ($clusters -notcontains $ClusterName)) { throw "kind cluster '$ClusterName' not found. No cluster will be created." }
    $nodesJson = Get-KubectlText @("get","nodes","-o","json")
    $nodes = ($nodesJson | ConvertFrom-Json).items
    if (@($nodes | Where-Object { $_.status.conditions | Where-Object { $_.type -eq "Ready" -and $_.status -eq "True" } }).Count -lt 3) {
        throw "Expected all three existing kind nodes Ready. No deployment changes made."
    }
    foreach ($nodeName in @("chrono-part3-worker","chrono-part3-worker2")) {
        $n = $nodes | Where-Object { $_.metadata.name -eq $nodeName } | Select-Object -First 1
        if (-not $n) { throw "Expected synthetic GPU node '$nodeName' missing." }
        $gpu = [string]$n.status.allocatable.'nvidia.com/gpu'
        if ([string]::IsNullOrWhiteSpace($gpu) -or [int]$gpu -lt 1) { throw "Synthetic GPU capacity missing on $nodeName (allocatable=$gpu)." }
    }

    # Confirm current live Chrono Deployment and service before replacing the image.
    $deployJson = Get-KubectlText @("get","deployment","chrono-placement-webhook","-n","chrono-system","-o","json")
    $deploy = $deployJson | ConvertFrom-Json
    if ([int]$deploy.spec.replicas -ne 1) { throw "Expected the existing single-replica Chrono Deployment; found $($deploy.spec.replicas)." }
    $serviceJson = Get-KubectlText @("get","service","chrono-placement-webhook","-n","chrono-system","-o","json")
    $service = $serviceJson | ConvertFrom-Json
    if (-not $service.spec.clusterIP -or $service.spec.ports[0].port -ne 8888) { throw "Chrono Service is not the expected ClusterIP:8888 service." }

    # Run the complete Python regression suite against the patched source.
    Write-Host "`n[1/5] Python regression suite" -ForegroundColor Cyan
    $env:PYTHONPATH = Join-Path $RepoRoot "app"
    & python -m unittest discover -s tests -v
    if ($LASTEXITCODE -ne 0) { throw "Python regression suite failed; image not built or deployed." }

    # Build a distinct immutable local tag so the existing 1.0.0 image is retained.
    Write-Host "`n[2/5] Build patched image" -ForegroundColor Cyan
    Invoke-Native docker @("build","--platform","linux/amd64","--tag",$Image,"--build-arg","CHRONO_VERSION=1.0.0-contractfix1",".") "Docker build" | Out-Null
    $imageInspect = Invoke-Native docker @("image","inspect",$Image,"--format","{{.Id}}") "Image identity"
    $imageId = ($imageInspect | Select-Object -Last 1).ToString().Trim()
    if ($imageId -notmatch '^sha256:') { throw "Could not establish built image ID." }

    # Import image into the existing kind cluster; do not recreate the cluster.
    Write-Host "`n[3/5] Load image into existing kind cluster" -ForegroundColor Cyan
    Invoke-Native kind @("load","docker-image",$Image,"--name",$ClusterName) "kind image load" | Out-Null

    # Update only the Chrono container image. Preserve Service, scheduler config and synthetic nodes.
    Write-Host "`n[4/5] Roll out patched Chrono image" -ForegroundColor Cyan
    Invoke-Native kubectl @("--context",$Context,"-n","chrono-system","set","image","deployment/chrono-placement-webhook","chrono=$Image") "Update Chrono image" | Out-Null
    Invoke-Native kubectl @("--context",$Context,"-n","chrono-system","rollout","status","deployment/chrono-placement-webhook","--timeout","${RolloutTimeoutSeconds}s") "Chrono rollout" | Out-Null
    # Parse Deployment JSON in PowerShell instead of kubectl JSONPath; this avoids
    # quoting/parser differences between kubectl and Windows PowerShell 5.1.
    $liveDeployJson = Get-KubectlText @("get","deployment","chrono-placement-webhook","-n","chrono-system","-o","json")
    $liveDeploy = $liveDeployJson | ConvertFrom-Json
    $liveContainer = $liveDeploy.spec.template.spec.containers | Where-Object { $_.name -eq "chrono" } | Select-Object -First 1
    if (-not $liveContainer -or $liveContainer.image -ne $Image) {
        $actual = if ($liveContainer) { $liveContainer.image } else { "<chrono container missing>" }
        throw "Live Deployment image mismatch: $actual"
    }
    $maxBytes = $liveContainer.env | Where-Object { $_.name -eq "CHRONO_MAX_REQUEST_BYTES" } | Select-Object -First 1
    if (-not $maxBytes -or [string]$maxBytes.value -ne "1048576") {
        $actual = if ($maxBytes) { $maxBytes.value } else { "<missing>" }
        throw "CHRONO_MAX_REQUEST_BYTES is '$actual', expected 1048576; refusing to continue."
    }

    # Recreate only the disposable smoke-test pod, retaining namespace and synthetic capacity.
    Write-Host "`n[5/5] Verify scheduler -> Chrono filter -> prioritize -> pod binding" -ForegroundColor Cyan
    & kubectl --context $Context -n chrono-test delete pod chrono-gpu-smoke-pod --ignore-not-found=true --wait=true 2>&1 | ForEach-Object { Write-Host "$_" }
    if ($LASTEXITCODE -ne 0) { throw "Could not clear previous disposable GPU smoke pod." }
    Invoke-Native kubectl @("--context",$Context,"apply","-f",$Workload) "Apply GPU smoke pod" | Out-Null

    $deadline = (Get-Date).AddSeconds($ScheduleTimeoutSeconds)
    $boundNode = ""
    while ((Get-Date) -lt $deadline) {
        $phase = Get-KubectlText @("get","pod","chrono-gpu-smoke-pod","-n","chrono-test","-o","jsonpath={.status.phase}")
        $boundNode = Get-KubectlText @("get","pod","chrono-gpu-smoke-pod","-n","chrono-test","-o","jsonpath={.spec.nodeName}")
        if (-not [string]::IsNullOrWhiteSpace($boundNode)) { break }
        if ($phase -eq "Failed") { break }
        Start-Sleep -Seconds 3
    }
    if ([string]::IsNullOrWhiteSpace($boundNode)) {
        $desc = Get-KubectlText @("describe","pod","chrono-gpu-smoke-pod","-n","chrono-test")
        Write-Host $desc
        throw "GPU smoke pod did not bind within ${ScheduleTimeoutSeconds}s."
    }
    if ($boundNode -notin @("chrono-part3-worker","chrono-part3-worker2")) {
        throw "GPU smoke pod bound to unexpected node '$boundNode'."
    }

    $pods = Get-KubectlText @("get","pods","-n","chrono-system","-l","app.kubernetes.io/name=placement-webhook","-o","json")
    $chronoPods = ($pods | ConvertFrom-Json).items
    if ($chronoPods.Count -lt 1) { throw "No Chrono pod found after rollout." }
    $chronoPod = $chronoPods | Where-Object { $_.status.phase -eq "Running" } | Select-Object -First 1
    if (-not $chronoPod) { throw "No running Chrono pod after rollout." }
    $logs = Get-KubectlText @("logs","-n","chrono-system",$chronoPod.metadata.name,"--since=5m")
    if ($logs -notmatch 'POST /filter status=200') { throw "No successful /filter request found in new Chrono pod logs." }
    if ($logs -notmatch 'POST /prioritize status=200') { throw "No successful /prioritize request found in new Chrono pod logs." }

    Write-Host "`n========== CHRONO CONTRACT-FIX DEPLOYMENT PASS ==========" -ForegroundColor Green
    Write-Host "Image: $Image"
    Write-Host "Image ID: $imageId"
    Write-Host "Chrono pod: $($chronoPod.metadata.name)"
    Write-Host "GPU smoke pod: chrono-test/chrono-gpu-smoke-pod"
    Write-Host "Bound node: $boundNode"
    Write-Host "Confirmed: /filter HTTP 200 and /prioritize HTTP 200"
    Write-Host "Existing kind cluster preserved; no cluster recreation."
}
catch {
    Write-Host "`nCHRONO CONTRACT-FIX DEPLOYMENT FAILED: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    Pop-Location
}
