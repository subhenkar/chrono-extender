[CmdletBinding()]
param(
    [string]$ClusterName = "chrono-part3",
    [string]$Namespace = "chrono-test",
    [int]$OutageObservationSeconds = 20,
    [int]$RecoveryTimeoutSeconds = 180
)

$ErrorActionPreference = "Stop"
$Context = "kind-$ClusterName"
$Stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$EvidenceDir = Join-Path (Get-Location) "validation\svpq\failure-recovery"
New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null
$TranscriptPath = Join-Path $EvidenceDir "failure-recovery-$Stamp.log"
$TempManifest = Join-Path $env:TEMP "chrono-resilience-$Stamp.yaml"
$Deployment = "chrono-placement-webhook"
$PodName = "chrono-resilience-$($Stamp.ToLower())"
$OriginalReplicas = $null
$OriginalImage = $null
$ScaleChanged = $false
$PodCreated = $false
$RecoveryPodCreated = $false
$TranscriptStarted = $false
$TestPassed = $false

function Invoke-Kubectl {
    param([string[]]$KubectlArguments, [switch]$AllowFailure)
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = @(& kubectl.exe --context $Context @KubectlArguments 2>&1)
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $prevEap
    }
    $text = ($output | ForEach-Object { "$_" }) -join "`n"
    if (-not $AllowFailure -and $code -ne 0) {
        throw "kubectl $($KubectlArguments -join ' ') failed ($code): $text"
    }
    return [pscustomobject]@{ ExitCode = $code; Output = $text }
}
function Write-Section([string]$Text) {
    Write-Host "`n===== $Text =====" -ForegroundColor Cyan
}
function Assert-Context {
    $r = Invoke-Kubectl @("config","current-context")
    if ($r.Output.Trim() -ne $Context) {
        throw "Wrong kubectl context. Expected '$Context'; found '$($r.Output.Trim())'."
    }
}
function Get-DeploymentState {
    $r = Invoke-Kubectl @("-n","chrono-system","get","deployment",$Deployment,"-o","json")
    return ($r.Output | ConvertFrom-Json)
}
function Get-ReadyEndpoints {
    $r = Invoke-Kubectl @("-n","chrono-system","get","endpointslices.discovery.k8s.io","-l","kubernetes.io/service-name=chrono-placement-webhook","-o","json")
    $obj = $r.Output | ConvertFrom-Json
    $count = 0
    foreach ($slice in $obj.items) {
        foreach ($ep in $slice.endpoints) {
            if ($ep.conditions.ready -eq $true) { $count++ }
        }
    }
    return $count
}
function Wait-PodBound {
    param([string]$Name, [int]$TimeoutSeconds)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $r = Invoke-Kubectl @("-n",$Namespace,"get","pod",$Name,"-o","json") -AllowFailure
        if ($r.ExitCode -eq 0) {
            $obj = $r.Output | ConvertFrom-Json
            if ($obj.spec.nodeName) { return $obj.spec.nodeName }
        }
        Start-Sleep -Seconds 3
    } while ((Get-Date) -lt $deadline)
    return $null
}
try {
    Start-Transcript -Path $TranscriptPath -Force | Out-Null
    $TranscriptStarted = $true

    Write-Section "Preflight - read-only checks"
    Assert-Context
    $nodes = Invoke-Kubectl @("get","nodes","-o","json")
    $nodeObj = $nodes.Output | ConvertFrom-Json
    foreach ($node in $nodeObj.items) {
        $ready = @($node.status.conditions | Where-Object { $_.type -eq "Ready" -and $_.status -eq "True" }).Count -gt 0
        if (-not $ready) { throw "Node '$($node.metadata.name)' is not Ready. No changes made." }
    }
    $state = Get-DeploymentState
    $OriginalReplicas = [int]$state.spec.replicas
    if ($OriginalReplicas -lt 1) { throw "Chrono deployment has no replicas before test. No changes made." }
    $OriginalImage = [string]$state.spec.template.spec.containers[0].image
    if ($OriginalImage -notmatch "contractfix1") {
        throw "Expected patched image tag contractfix1; found '$OriginalImage'. No changes made."
    }
    $readyEndpoints = Get-ReadyEndpoints
    if ($readyEndpoints -lt 1) { throw "Chrono has no ready Service endpoints. No changes made." }
    $ns = Invoke-Kubectl @("get","namespace",$Namespace) -AllowFailure
    if ($ns.ExitCode -ne 0) { throw "Namespace '$Namespace' does not exist. No changes made." }

    # Refuse to interfere with any other unscheduled workload in the test namespace.
    $pending = Invoke-Kubectl @("-n",$Namespace,"get","pods","-o","json")
    $pendingObj = $pending.Output | ConvertFrom-Json
    $otherPending = @($pendingObj.items | Where-Object {
        $_.status.phase -eq "Pending" -and $_.metadata.name -ne "chrono-gpu-smoke-pod"
    })
    if ($otherPending.Count -gt 0) {
        throw "Other Pending pod(s) exist in $Namespace. Resolve them first; no changes made."
    }
    Write-Host "Context: $Context"
    Write-Host "Chrono deployment: $OriginalReplicas replica(s), image $OriginalImage"
    Write-Host "Ready Chrono endpoints: $readyEndpoints"
    Write-Host "All cluster nodes Ready; no conflicting Pending test workload."

    Write-Section "Create isolated GPU scheduling probe"
    $manifestLines = @(
        "apiVersion: v1",
        "kind: Pod",
        "metadata:",
        "  name: $PodName",
        "  namespace: $Namespace",
        "  labels:",
        "    app: chrono-failure-recovery-probe",
        "spec:",
        "  schedulerName: gpu-scheduler",
        "  restartPolicy: Never",
        "  containers:",
        "  - name: probe",
        "    image: $OriginalImage",
        "    imagePullPolicy: IfNotPresent",
        '    command: ["python", "-c", "import time; time.sleep(600)"]',
        "    resources:",
        "      requests:",
        '        nvidia.com/gpu: "1"',
        "      limits:",
        '        nvidia.com/gpu: "1"'
    )
    $manifest = $manifestLines -join "`n"
    Set-Content -Path $TempManifest -Value $manifest -Encoding ASCII
    Invoke-Kubectl @("apply","-f",$TempManifest) | Out-Null
    $PodCreated = $true
    $boundBefore = Wait-PodBound -Name $PodName -TimeoutSeconds 90
    if (-not $boundBefore) {
        $describe = Invoke-Kubectl @("-n",$Namespace,"describe","pod",$PodName) -AllowFailure
        throw "Baseline probe did not schedule before outage. $($describe.Output)"
    }
    Write-Host "Baseline probe scheduled on: $boundBefore"
    Invoke-Kubectl @("-n",$Namespace,"delete","pod",$PodName,"--wait=true","--timeout=60s") | Out-Null
    $PodCreated = $false

    Write-Section "Inject controlled Chrono extender outage"
    Invoke-Kubectl @("-n","chrono-system","scale","deployment/$Deployment","--replicas=0") | Out-Null
    $ScaleChanged = $true
    $deadline = (Get-Date).AddSeconds(90)
    do {
        $readyEndpoints = Get-ReadyEndpoints
        if ($readyEndpoints -eq 0) { break }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $deadline)
    if ($readyEndpoints -ne 0) { throw "Chrono endpoint did not drain after scale-down." }
    Write-Host "Chrono endpoint unavailable as expected (replicas scaled to zero)."

    # Submit a fresh scheduling request while the non-ignorable extender is down.
    Invoke-Kubectl @("apply","-f",$TempManifest) | Out-Null
    $PodCreated = $true
    Write-Host "Observing scheduler behavior for $OutageObservationSeconds seconds..."
    Start-Sleep -Seconds $OutageObservationSeconds
    $probeState = Invoke-Kubectl @("-n",$Namespace,"get","pod",$PodName,"-o","json")
    $probeObj = $probeState.Output | ConvertFrom-Json
    $podPhaseDuringOutage = [string]$probeObj.status.phase
    $nodeDuringOutage = [string]$probeObj.spec.nodeName
    $eventsDuringOutage = Invoke-Kubectl @("-n",$Namespace,"get","events","--field-selector","involvedObject.name=$PodName","--sort-by=.lastTimestamp") -AllowFailure
    Write-Host "Probe phase during outage: $podPhaseDuringOutage"
    $nodeDisplay = "<unassigned>"
    if ($nodeDuringOutage) { $nodeDisplay = $nodeDuringOutage }
    Write-Host "Probe node during outage: $nodeDisplay"
    Write-Host "Scheduler events during outage:"
    Write-Host $eventsDuringOutage.Output
    if ($nodeDuringOutage) { throw "Probe unexpectedly bound while Chrono endpoint was unavailable; inspect scheduler/extender behavior." }

    Write-Section "Restore Chrono automatically and verify recovery"
    Invoke-Kubectl @("-n","chrono-system","scale","deployment/$Deployment","--replicas=$OriginalReplicas") | Out-Null
    $ScaleChanged = $false
    Invoke-Kubectl @("-n","chrono-system","rollout","status","deployment/$Deployment","--timeout=150s") | Out-Null
    $readyEndpoints = Get-ReadyEndpoints
    if ($readyEndpoints -lt 1) { throw "Chrono deployment rolled out but Service has no ready endpoint." }
    Write-Host "Chrono restored: $OriginalReplicas replica(s), $readyEndpoints ready endpoint(s)."

    $boundAfter = Wait-PodBound -Name $PodName -TimeoutSeconds $RecoveryTimeoutSeconds
    if (-not $boundAfter) {
        $describe = Invoke-Kubectl @("-n",$Namespace,"describe","pod",$PodName) -AllowFailure
        throw "Probe did not schedule after recovery. $($describe.Output)"
    }
    Write-Host "Previously blocked probe scheduled after recovery on: $boundAfter"

    $chronoLogs = Invoke-Kubectl @("-n","chrono-system","logs","deployment/$Deployment","--since=10m") -AllowFailure
    $filterCount = ([regex]::Matches($chronoLogs.Output,'POST /filter status=200')).Count
    $prioritizeCount = ([regex]::Matches($chronoLogs.Output,'POST /prioritize status=200')).Count
    if ($filterCount -lt 1) {
        throw "Recovery probes did not produce successful /filter extender calls. filter=$filterCount prioritize=$prioritizeCount"
    }
    if ($prioritizeCount -lt 1) {
        Write-Host "NOTE: kube-scheduler skipped /prioritize because only one candidate node passed Filter."
    }
    Write-Host "FILTER_HTTP_200_COUNT=$filterCount"
    Write-Host "PRIORITIZE_HTTP_200_COUNT=$prioritizeCount"

    $TestPassed = $true
    Write-Host "`n========== FAILURE/RECOVERY SVPQ PASS ==========" -ForegroundColor Green
    Write-Host "Chrono outage was injected by scaling only its Deployment to zero."
    Write-Host "The original replica count and patched image were restored."
    Write-Host "A synthetic GPU workload held Pending during the outage and scheduled after recovery."
    Write-Host "Existing already-bound workloads were not modified."
}
catch {
    Write-Host "`nFAILURE/RECOVERY VALIDATION FAILED: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    # Always restore the original replica count before deleting only our probes.
    if ($ScaleChanged -and $null -ne $OriginalReplicas) {
        Write-Host "SAFETY RESTORE: restoring Chrono to $OriginalReplicas replica(s)." -ForegroundColor Yellow
        $restore = Invoke-Kubectl @("-n","chrono-system","scale","deployment/$Deployment","--replicas=$OriginalReplicas") -AllowFailure
        if ($restore.ExitCode -ne 0) { Write-Host "CRITICAL: automatic scale restore failed: $($restore.Output)" -ForegroundColor Red }
        else {
            $roll = Invoke-Kubectl @("-n","chrono-system","rollout","status","deployment/$Deployment","--timeout=150s") -AllowFailure
            if ($roll.ExitCode -ne 0) { Write-Host "WARNING: restore rollout did not report success: $($roll.Output)" -ForegroundColor Red }
        }
    }
    if ($PodCreated) {
        Invoke-Kubectl @("-n",$Namespace,"delete","pod",$PodName,"--ignore-not-found=true","--wait=false") -AllowFailure | Out-Null
    }
    if (Test-Path $TempManifest) { Remove-Item $TempManifest -Force -ErrorAction SilentlyContinue }
    if ($TranscriptStarted) {
        Stop-Transcript | Out-Null
        Write-Host "Evidence transcript: $TranscriptPath"
    }
    if (-not $TestPassed) {
        Write-Host "Cluster safety action completed where possible; inspect transcript before retrying." -ForegroundColor Yellow
        exit 1
    }
}
