[CmdletBinding()]
param(
    [string]$RepoRoot = (Get-Location).Path,
    [string]$Context = "kind-chrono-part3",
    [string]$Namespace = "chrono-test",
    [string]$PodName = "chrono-gpu-smoke-pod",
    [string]$ExpectedImage = "chrono/placement-webhook:1.0.0-contractfix1"
)
$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest
$RepoRoot = [IO.Path]::GetFullPath($RepoRoot)
$EvidenceDir = Join-Path $RepoRoot "validation\svpq\extender-contract-fix"
New-Item -ItemType Directory -Path $EvidenceDir -Force | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logPath = Join-Path $EvidenceDir "extender-proof-$stamp.log"
$transcriptStarted = $false

function Run-Kubectl {
    param([string[]]$KubectlArguments, [string]$Title)
    Write-Host "`n===== $Title =====" -ForegroundColor Cyan
    $out = @(& kubectl --context $Context @KubectlArguments 2>&1)
    $code = $LASTEXITCODE
    $out | ForEach-Object { Write-Host "$_" }
    if ($code -ne 0) { throw "kubectl $($KubectlArguments -join ' ') failed (exit $code): $($out -join "`n")" }
    return ($out -join "`n")
}
try {
    Start-Transcript -Path $logPath -Force | Out-Null
    $transcriptStarted = $true
    Write-Host "CHRONO EXTENDER CONTRACT-FIX PROOF"
    Write-Host "Timestamp: $(Get-Date -Format o)"
    Write-Host "Context: $Context"

    $ctx = (& kubectl config current-context 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $ctx -ne $Context) { throw "Current context '$ctx' does not match '$Context'." }

    $nodesRaw = Run-Kubectl @("get","nodes","-o","json") "Node readiness and synthetic GPU capacity"
    $nodes = ($nodesRaw | ConvertFrom-Json).items
    foreach ($n in $nodes) {
        $ready = $n.status.conditions | Where-Object { $_.type -eq "Ready" } | Select-Object -Last 1
        $gpuProperty = $n.status.allocatable.PSObject.Properties['nvidia.com/gpu']
        $gpu = if ($gpuProperty) { $gpuProperty.Value } else { $null }
        Write-Host ("NODE {0} Ready={1} nvidia.com/gpu={2}" -f $n.metadata.name,$ready.status,$gpu)
    }
    $workers = @($nodes | Where-Object { $_.metadata.name -match '-worker\d*$' -and $_.status.allocatable.PSObject.Properties['nvidia.com/gpu'] })
    if ($workers.Count -lt 2) { throw "Expected two synthetic GPU workers with advertised allocatable capacity." }

    $deployRaw = Run-Kubectl @("get","deployment","chrono-placement-webhook","-n","chrono-system","-o","json") "Live Chrono Deployment"
    $deploy = $deployRaw | ConvertFrom-Json
    $container = $deploy.spec.template.spec.containers | Where-Object { $_.name -eq "chrono" } | Select-Object -First 1
    if (-not $container) { throw "Chrono container not found in Deployment." }
    Write-Host "DEPLOYMENT_IMAGE=$($container.image)"
    if ($container.image -ne $ExpectedImage) { throw "Expected image '$ExpectedImage'; found '$($container.image)'." }

    $podRaw = Run-Kubectl @("get","pod",$PodName,"-n",$Namespace,"-o","json") "GPU smoke pod binding"
    $pod = $podRaw | ConvertFrom-Json
    $bound = [string]$pod.spec.nodeName
    Write-Host "GPU_POD_PHASE=$($pod.status.phase)"
    Write-Host "GPU_POD_NODE=$bound"
    if ([string]::IsNullOrWhiteSpace($bound)) { throw "GPU smoke pod is not bound to a node." }
    if ($bound -notmatch '-worker\d*$') { throw "GPU smoke pod bound to unexpected node '$bound'." }
    $podEvents = Run-Kubectl @("describe","pod",$PodName,"-n",$Namespace) "GPU pod events and conditions"

    $chronoPodsRaw = Run-Kubectl @("get","pods","-n","chrono-system","-o","json") "Chrono pod status"
    $chronoPods = ($chronoPodsRaw | ConvertFrom-Json).items | Where-Object {
        $_.metadata.name -like "chrono-placement-webhook-*"
    }
    $running = $chronoPods | Where-Object { $_.status.phase -eq "Running" } | Select-Object -First 1
    if (-not $running) { throw "No running Chrono pod found." }
    Write-Host "CHRONO_POD=$($running.metadata.name)"
    Write-Host "CHRONO_POD_READY=$((@($running.status.containerStatuses | Where-Object { $_.ready -eq $true })).Count -gt 0)"

    $logs = Run-Kubectl @("logs","-n","chrono-system",$running.metadata.name,"--since=30m") "Chrono extender request logs"
    $filterMatches = [regex]::Matches($logs,'POST /filter status=200')
    $prioritizeMatches = [regex]::Matches($logs,'POST /prioritize status=200')
    Write-Host "FILTER_HTTP_200_COUNT=$($filterMatches.Count)"
    Write-Host "PRIORITIZE_HTTP_200_COUNT=$($prioritizeMatches.Count)"
    if ($filterMatches.Count -lt 1) { throw "No successful /filter request found in current Chrono pod logs." }
    if ($prioritizeMatches.Count -lt 1) { throw "No successful /prioritize request found in current Chrono pod logs." }

    $svc = Run-Kubectl @("get","service","chrono-placement-webhook","-n","chrono-system","-o","wide") "Chrono service"
    $events = Run-Kubectl @("get","events","-n",$Namespace,"--sort-by=.lastTimestamp") "Test namespace event history"

    Write-Host "`n========== EXTENDER CONTRACT-FIX PROOF PASS ==========" -ForegroundColor Green
    Write-Host "Patched image is live."
    Write-Host "GPU pod is bound to $bound."
    Write-Host "Scheduler-to-Chrono /filter and /prioritize calls both returned HTTP 200."
    Write-Host "Evidence transcript: $logPath"
}
catch {
    Write-Host "`nEXTENDER CONTRACT-FIX PROOF FAILED: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    if ($transcriptStarted) { Stop-Transcript | Out-Null }
}
