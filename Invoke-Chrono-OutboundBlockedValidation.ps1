[CmdletBinding()]
param(
    [string]$Context = "kind-chrono-part3",
    [string]$ClusterName = "chrono-part3",
    [string]$ChronoNamespace = "chrono-system",
    [string]$TestNamespace = "chrono-test",
    [string]$PodName = "chrono-gpu-smoke-pod",
    [string]$RepoRoot = (Get-Location).Path,
    [int]$ScheduleTimeoutSeconds = 120
)
$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$RuleName = "Chrono-Part3-Block-Outbound"
$EvidenceDir = Join-Path ([IO.Path]::GetFullPath($RepoRoot)) "validation\svpq\outbound-blocked"
New-Item -ItemType Directory -Path $EvidenceDir -Force | Out-Null
$Stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$LogPath = Join-Path $EvidenceDir "outbound-validation-$Stamp.log"
$Transcript = $false
$RuleCreatedByThisRun = $false
$ValidationPassed = $false

function Invoke-Kubectl {
    param([string[]]$KubectlArguments, [string]$Label)
    Write-Host "`n===== $Label =====" -ForegroundColor Cyan
    $out = @(& kubectl --context $Context @KubectlArguments 2>&1)
    $code = $LASTEXITCODE
    $out | ForEach-Object { Write-Host "$_" }
    if ($code -ne 0) { throw "kubectl $($KubectlArguments -join ' ') failed (exit $code)." }
    return ($out -join "`n")
}
function Invoke-DockerProbe {
    param([string]$Label)
    Write-Host "`n===== $Label =====" -ForegroundColor Cyan
    $codeText = "import socket; s=socket.create_connection(('1.1.1.1',443),timeout=4); print('PUBLIC_EGRESS_CONNECTED'); s.close()"
    $token = [Guid]::NewGuid().ToString("N")
    $stdout = Join-Path $env:TEMP "chrono-egress-$token.out"
    $stderr = Join-Path $env:TEMP "chrono-egress-$token.err"
    try {
        # Keep expected connection-refused/timeout stderr as data, not a terminating
        # PowerShell 5.1 native-command error.
        $arguments = @("exec", "$ClusterName-control-plane", "python3", "-c", ('"' + $codeText + '"'))
        $proc = Start-Process -FilePath "docker" -ArgumentList ($arguments -join " ") `
            -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        $outText = if (Test-Path $stdout) { (Get-Content $stdout -Raw) } else { "" }
        $errText = if (Test-Path $stderr) { (Get-Content $stderr -Raw) } else { "" }
        if ($outText) { Write-Host $outText.TrimEnd() }
        if ($errText) { Write-Host $errText.TrimEnd() -ForegroundColor DarkGray }
        return [pscustomobject]@{
            ExitCode = [int]$proc.ExitCode
            Output = ($outText + "`n" + $errText)
        }
    }
    finally {
        Remove-Item $stdout,$stderr -Force -ErrorAction SilentlyContinue
    }
}
try {
    Start-Transcript -Path $LogPath -Force | Out-Null
    $Transcript = $true
    Write-Host "CHRONO OUTBOUND-BLOCKED SVPQ VALIDATION"
    Write-Host "Timestamp: $(Get-Date -Format o)"
    Write-Host "Context: $Context"
    Write-Host "Firewall rule: $RuleName"

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
    if (-not $isAdmin) { throw "Run this script from an elevated Administrator PowerShell. No firewall changes were made." }
    foreach ($tool in @("kubectl","docker")) {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "$tool is not on PATH. Load the Chrono environment first." }
    }
    $current = (& kubectl config current-context 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $current -ne $Context) { throw "Current kubectl context '$current' does not match '$Context'." }

    # Preserve any pre-existing rule: do not overwrite or remove an operator-owned rule.
    $existing = Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue
    if ($existing) { throw "Firewall rule '$RuleName' already exists. Inspect/remove it deliberately before running; this script will not overwrite it." }

    $nodesRaw = Invoke-Kubectl @("get","nodes","-o","json") "Preflight: existing cluster"
    $nodes = ($nodesRaw | ConvertFrom-Json).items
    $notReady = @($nodes | Where-Object {
        $ready = $_.status.conditions | Where-Object { $_.type -eq "Ready" } | Select-Object -Last 1
        -not $ready -or $ready.status -ne "True"
    })
    if ($nodes.Count -lt 3 -or $notReady.Count -gt 0) { throw "Expected the existing three-node cluster to be Ready. No firewall changes made." }

    $deploymentRaw = Invoke-Kubectl @("get","deployment","chrono-placement-webhook","-n",$ChronoNamespace,"-o","json") "Preflight: Chrono Deployment"
    $deployment = $deploymentRaw | ConvertFrom-Json
    $chronoContainer = $deployment.spec.template.spec.containers | Where-Object { $_.name -eq "chrono" } | Select-Object -First 1
    if (-not $chronoContainer -or $chronoContainer.image -ne "chrono/placement-webhook:1.0.0-contractfix1") {
        throw "Patched contract-fix image is not the live Deployment image. No firewall changes made."
    }
    Invoke-Kubectl @("get","endpointslices.discovery.k8s.io","-n",$ChronoNamespace,"-l","kubernetes.io/service-name=chrono-placement-webhook","-o","wide") "Preflight: Chrono EndpointSlice" | Out-Null

    # Confirm public egress is reachable before imposing the test rule. If baseline
    # cannot reach the public endpoint, the blocked result would be inconclusive.
    $baseline = Invoke-DockerProbe "Baseline public TCP/443 egress (must succeed before blocking)"
    if ($baseline.ExitCode -ne 0 -or $baseline.Output -notmatch "PUBLIC_EGRESS_CONNECTED") {
        throw "Baseline public egress was not reachable from the kind control-plane; cannot prove the firewall block. No firewall changes made."
    }

    Write-Host "`n[1/4] Enabling temporary public IPv4 + IPv6 outbound block" -ForegroundColor Cyan
    $ipv4 = @(
        "1.0.0.0-9.255.255.255",
        "11.0.0.0-126.255.255.255",
        "128.0.0.0-169.253.255.255",
        "169.255.0.0-172.15.255.255",
        "172.32.0.0-192.167.255.255",
        "192.169.0.0-223.255.255.255"
    )
    $blockedRanges = @($ipv4) + @("2000::/3")
    New-NetFirewallRule -DisplayName $RuleName `
        -Description "Temporary Chrono SVPQ outbound block; public IPv4 and IPv6 global-unicast only." `
        -Direction Outbound -Action Block -Profile Any -Protocol Any `
        -RemoteAddress $blockedRanges -Enabled True | Out-Null
    $RuleCreatedByThisRun = $true
    $rule = Get-NetFirewallRule -DisplayName $RuleName -ErrorAction Stop
    if ($rule.Enabled -ne "True" -or $rule.Direction -ne "Outbound" -or $rule.Action -ne "Block") {
        throw "Temporary firewall rule did not enter the expected enabled outbound-block state."
    }
    Write-Host "PASS: temporary firewall rule active."

    Write-Host "`n[2/4] Proving public egress is blocked from kind control-plane" -ForegroundColor Cyan
    $blocked = Invoke-DockerProbe "Public TCP/443 egress probe while block is active (must fail)"
    if ($blocked.ExitCode -eq 0 -or $blocked.Output -match "PUBLIC_EGRESS_CONNECTED") {
        throw "Public egress remained reachable from kind control-plane. Host firewall rule does not prove container egress is blocked."
    }
    Write-Host "PASS: public egress probe failed while outbound block was active."

    Write-Host "`n[3/4] Proving local Kubernetes and Chrono operation continues" -ForegroundColor Cyan
    Invoke-Kubectl @("get","nodes","-o","wide") "Kubernetes API remains reachable" | Out-Null
    Invoke-Kubectl @("get","endpointslices.discovery.k8s.io","-n",$ChronoNamespace,"-l","kubernetes.io/service-name=chrono-placement-webhook","-o","wide") "Chrono EndpointSlice remains available" | Out-Null

    # Replace only the disposable GPU smoke pod; retain cluster, namespace, nodes,
    # scheduler, Chrono Deployment, service, and synthetic GPU capacity.
    Invoke-Kubectl @("delete","pod",$PodName,"-n",$TestNamespace,"--ignore-not-found=true","--wait=true") "Remove previous disposable smoke pod" | Out-Null
    $manifest = Join-Path ([IO.Path]::GetFullPath($RepoRoot)) "tests\integration\manifests\gpu-workload.yaml"
    if (-not (Test-Path $manifest)) { throw "GPU workload manifest not found at $manifest." }
    Invoke-Kubectl @("apply","-f",$manifest) "Submit GPU smoke workload while outbound block is active" | Out-Null

    $deadline = (Get-Date).AddSeconds($ScheduleTimeoutSeconds)
    $boundNode = ""
    while ((Get-Date) -lt $deadline) {
        $podRaw = Invoke-Kubectl @("get","pod",$PodName,"-n",$TestNamespace,"-o","json") "Poll GPU pod" 
        $pod = $podRaw | ConvertFrom-Json
        $boundNode = [string]$pod.spec.nodeName
        if (-not [string]::IsNullOrWhiteSpace($boundNode)) { break }
        Start-Sleep -Seconds 3
    }
    if ([string]::IsNullOrWhiteSpace($boundNode) -or $boundNode -notmatch '-worker\d*$') {
        Invoke-Kubectl @("describe","pod",$PodName,"-n",$TestNamespace) "GPU pod scheduling diagnostics" | Out-Null
        throw "GPU workload did not bind to a worker while outbound block was active."
    }
    Write-Host "PASS: GPU workload bound to $boundNode while public egress was blocked."

    $chronoPodsRaw = Invoke-Kubectl @("get","pods","-n",$ChronoNamespace,"-o","json") "Find running Chrono pod"
    $chronoPods = ($chronoPodsRaw | ConvertFrom-Json).items | Where-Object { $_.metadata.name -like "chrono-placement-webhook-*" }
    $chronoPod = $chronoPods | Where-Object { $_.status.phase -eq "Running" } | Select-Object -First 1
    if (-not $chronoPod) { throw "No running Chrono pod found during blocked-network test." }
    $logs = Invoke-Kubectl @("logs","-n",$ChronoNamespace,$chronoPod.metadata.name,"--since=10m") "Chrono extender logs during blocked-network test"
    $filterCount = [regex]::Matches($logs,'POST /filter status=200').Count
    $prioritizeCount = [regex]::Matches($logs,'POST /prioritize status=200').Count
    Write-Host "FILTER_HTTP_200_COUNT=$filterCount"
    Write-Host "PRIORITIZE_HTTP_200_COUNT=$prioritizeCount"
    if ($filterCount -lt 1 -or $prioritizeCount -lt 1) { throw "Successful /filter and /prioritize calls were not both observed during blocked-network test." }

    Write-Host "`n[4/4] Evidence captured; restoring Windows Firewall state" -ForegroundColor Cyan
    $ValidationPassed = $true
}
catch {
    Write-Host "`nOUTBOUND-BLOCKED VALIDATION FAILED: $($_.Exception.Message)" -ForegroundColor Red
    $ValidationPassed = $false
}
finally {
    if ($RuleCreatedByThisRun) {
        try {
            Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
            Write-Host "FIREWALL_RESTORED: temporary rule '$RuleName' removed." -ForegroundColor Green
        }
        catch {
            Write-Host "CRITICAL: Could not remove temporary firewall rule '$RuleName': $($_.Exception.Message)" -ForegroundColor Red
            Write-Host "Run elevated: Remove-NetFirewallRule -DisplayName '$RuleName'" -ForegroundColor Yellow
            $ValidationPassed = $false
        }
    }
    if ($Transcript) {
        Write-Host "Evidence transcript: $LogPath"
        Stop-Transcript | Out-Null
    }
}
if (-not $ValidationPassed) { exit 1 }
Write-Host "`n========== OUTBOUND-BLOCKED SVPQ PASS ==========" -ForegroundColor Green
Write-Host "Public egress from kind control-plane blocked during test."
Write-Host "Kubernetes API, Chrono endpoint, extender calls, and synthetic GPU scheduling remained functional."
Write-Host "Temporary Windows Firewall rule removed after test."
Write-Host "Qualification boundary: this proves the tested kind control-plane egress path only; it does not certify every Docker Desktop/WSL2/Hyper-V or host process path as air-gapped."
