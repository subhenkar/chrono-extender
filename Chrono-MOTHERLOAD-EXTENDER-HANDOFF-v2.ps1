[CmdletBinding()]
param(
    [string]$Context = 'kind-chrono-part3',
    [string]$ClusterName = 'chrono-part3',
    [string]$TestNamespace = 'chrono-test',
    [string]$TestPod = 'chrono-gpu-smoke-pod',
    [string]$ChronoNamespace = 'chrono-system',
    [string]$ChronoService = 'chrono-placement-webhook',
    [int]$LocalPort = 18888
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$evidenceDir = Join-Path (Get-Location) 'evidence\diagnostics'
New-Item -ItemType Directory -Path $evidenceDir -Force | Out-Null
$logPath = Join-Path $evidenceDir "CHRONO-MOTHERLOAD-HANDOFF-$stamp.log"
$script:LogLines = New-Object System.Collections.Generic.List[string]
$script:Failures = New-Object System.Collections.Generic.List[string]
$pf = $null

function Write-Log([string]$Message) {
    $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss.fff'), $Message
    $script:LogLines.Add($line)
    Write-Host $line
}
function Add-Failure([string]$Message) {
    $script:Failures.Add($Message)
    Write-Log "FAIL: $Message"
}
function Invoke-Kubectl([string[]]$Arguments, [switch]$AllowFailure) {
    $out = @(& kubectl.exe --context $Context @Arguments 2>&1)
    $code = $LASTEXITCODE
    $text = ($out | ForEach-Object { [string]$_ }) -join "`n"
    if ($code -ne 0 -and -not $AllowFailure) { throw "kubectl $($Arguments -join ' ') failed ($code): $text" }
    return [pscustomobject]@{ ExitCode = $code; Text = $text }
}
function Get-KubeJson([string[]]$Arguments) {
    $r = Invoke-Kubectl $Arguments
    try { return ($r.Text | ConvertFrom-Json -ErrorAction Stop) }
    catch { throw "Could not parse kubectl JSON for '$($Arguments -join ' ')': $($_.Exception.Message)`n$($r.Text)" }
}
function Invoke-HttpPost([string]$Uri, [string]$Body) {
    try {
        $r = Invoke-WebRequest -UseBasicParsing -Method Post -Uri $Uri -ContentType 'application/json' -Body $Body -TimeoutSec 20
        return [pscustomobject]@{ Status = [int]$r.StatusCode; Content = [string]$r.Content }
    } catch {
        $status = 0; $content = $_.Exception.Message
        if ($_.Exception.Response) {
            try { $status = [int]$_.Exception.Response.StatusCode } catch {}
            try { $sr = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream()); $content = $sr.ReadToEnd(); $sr.Close() } catch {}
        }
        return [pscustomobject]@{ Status = $status; Content = $content }
    }
}

try {
    Write-Log 'CHRONO EXTENDER HANDOFF MOTHERLOAD — READ-ONLY except local kubectl port-forward process.'
    Write-Log "Evidence: $logPath"
    $ctx = Invoke-Kubectl @('config','current-context')
    Write-Log "Current context: $($ctx.Text.Trim())"
    if ($ctx.Text.Trim() -ne $Context) { throw "Wrong kubectl context. Expected '$Context'. No cluster changes made." }

    Write-Log '--- HOST / CLUSTER / NODE STATE ---'
    (Invoke-Kubectl @('version','--client','-o','yaml')).Text -split "`n" | ForEach-Object { Write-Log $_ }
    (Invoke-Kubectl @('get','nodes','-o','wide')).Text -split "`n" | ForEach-Object { Write-Log $_ }
    $nodesObj = Get-KubeJson @('get','nodes','-o','json')
    $podObj = Get-KubeJson @('get','pod',$TestPod,'-n',$TestNamespace,'-o','json')
    $nodeItems = @($nodesObj.items)
    $podNode = [string]$podObj.spec.nodeName
    Write-Log "Target pod: $TestNamespace/$TestPod; phase=$($podObj.status.phase); schedulerName=$($podObj.spec.schedulerName); assignedNode='$podNode'"
    Write-Log "Pod GPU request=$($podObj.spec.containers[0].resources.requests.'nvidia.com/gpu'); limit=$($podObj.spec.containers[0].resources.limits.'nvidia.com/gpu')"
    foreach ($n in $nodeItems) {
        $gpu = $n.status.allocatable.'nvidia.com/gpu'
        $taints = @($n.spec.taints | ForEach-Object { "$($_.key)=$($_.value):$($_.effect)" }) -join ';'
        Write-Log "NODE name=$($n.metadata.name) ready=$((@($n.status.conditions | Where-Object {$_.type -eq 'Ready'} | Select-Object -First 1).status)) gpuAllocatable='$gpu' taints='$taints'"
    }

    Write-Log '--- LIVE SCHEDULER / CHRONO CONFIGURATION ---'
    (Invoke-Kubectl @('get','pod','-n','kube-system','-l','component=kube-scheduler','-o','wide') -AllowFailure).Text -split "`n" | ForEach-Object { Write-Log $_ }
    (Invoke-Kubectl @('get','deployment',$ChronoService,'-n',$ChronoNamespace,'-o','wide') -AllowFailure).Text -split "`n" | ForEach-Object { Write-Log $_ }
    (Invoke-Kubectl @('get','service',$ChronoService,'-n',$ChronoNamespace,'-o','wide') -AllowFailure).Text -split "`n" | ForEach-Object { Write-Log $_ }
    (Invoke-Kubectl @('get','endpointslice','-n',$ChronoNamespace,'-l',"kubernetes.io/service-name=$ChronoService",'-o','wide') -AllowFailure).Text -split "`n" | ForEach-Object { Write-Log $_ }
    (Invoke-Kubectl @('get','events','-n',$TestNamespace,'--sort-by=.lastTimestamp') -AllowFailure).Text -split "`n" | ForEach-Object { Write-Log $_ }
    $schedPods = Get-KubeJson @('get','pods','-n','kube-system','-l','component=kube-scheduler','-o','json')
    foreach ($sp in @($schedPods.items)) {
        Write-Log "SCHEDULER_POD=$($sp.metadata.name) node=$($sp.spec.nodeName) phase=$($sp.status.phase)"
        $sl = Invoke-Kubectl @('logs',$sp.metadata.name,'-n','kube-system','--tail=250') -AllowFailure
        Write-Log 'SCHEDULER CURRENT LOGS:'; $sl.Text -split "`n" | ForEach-Object { Write-Log $_ }
    }
    $chronoPods = Get-KubeJson @('get','pods','-n',$ChronoNamespace,'-l','app.kubernetes.io/name=placement-webhook','-o','json')
    if (@($chronoPods.items).Count -gt 0) {
        $chronoPodName = [string]$chronoPods.items[0].metadata.name
        Write-Log "CHRONO_POD=$chronoPodName"
        $cl = Invoke-Kubectl @('logs',$chronoPodName,'-n',$ChronoNamespace,'--tail=300') -AllowFailure
        Write-Log "CHRONO LOGS (exit=$($cl.ExitCode)):"
        $cl.Text -split "`n" | ForEach-Object { Write-Log $_ }
    } else {
        Write-Log 'CHRONO_POD_NOT_FOUND; skipped logs.'
    }

    Write-Log '--- PORT-FORWARD TO LIVE CHRONO SERVICE ---'
    $pfOut = Join-Path $evidenceDir "chrono-portforward-$stamp.out.log"
    $pfErr = Join-Path $evidenceDir "chrono-portforward-$stamp.err.log"
    $pf = Start-Process -FilePath 'kubectl.exe' -ArgumentList @('--context',$Context,'-n',$ChronoNamespace,'port-forward','service/'+$ChronoService,($LocalPort.ToString()+':8888')) -PassThru -WindowStyle Hidden -RedirectStandardOutput $pfOut -RedirectStandardError $pfErr
    $ready = $false
    for ($i=0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 500
        if ($pf.HasExited) { break }
        try { $null = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$LocalPort/healthz" -TimeoutSec 2; $ready = $true; break } catch {}
    }
    if (-not $ready) {
        $pfText = ''
        if (Test-Path $pfOut) { $pfText += (Get-Content $pfOut -Raw) }
        if (Test-Path $pfErr) { $pfText += (Get-Content $pfErr -Raw) }
        throw "Could not establish local port-forward to Chrono. $pfText"
    }
    Write-Log "Port-forward ready at 127.0.0.1:$LocalPort"

    Write-Log '--- EXACT EXTENDER API CONTRACT TEST USING LIVE POD + LIVE NODE OBJECTS ---'
    $payload = [ordered]@{ Pod = $podObj; Nodes = [ordered]@{ items = $nodeItems } }
    $body = $payload | ConvertTo-Json -Depth 100 -Compress
    Write-Log "Request bytes=$([Text.Encoding]::UTF8.GetByteCount($body)); nodes=$($nodeItems.Count); pod=$TestNamespace/$TestPod"
    $filter = Invoke-HttpPost "http://127.0.0.1:$LocalPort/filter" $body
    Write-Log "FILTER HTTP=$($filter.Status) RAW=$($filter.Content)"
    if ($filter.Status -ne 200) { Add-Failure "Filter endpoint returned HTTP $($filter.Status)." }
    else {
        try {
            $f = $filter.Content | ConvertFrom-Json -ErrorAction Stop
            $returnedNames = @($f.NodeNames)
            $failedNames = @(); if ($f.FailedNodes) { $failedNames = @($f.FailedNodes.PSObject.Properties.Name) }
            $workerNames = @($nodeItems | Where-Object { $_.metadata.name -notmatch 'control-plane' } | ForEach-Object { [string]$_.metadata.name })
            Write-Log "FILTER parsed NodeNames=[$($returnedNames -join ',')] FailedNodes=[$($failedNames -join ',')] Error='$($f.Error)'"
            Write-Log "Expected worker candidates=[$($workerNames -join ',')]"
            if ($f.Error) { Add-Failure "Filter response Error field is not empty: $($f.Error)" }
            if ($returnedNames.Count -eq 0) { Add-Failure 'Filter response returned zero NodeNames.' }
            foreach ($name in $returnedNames) { if ($workerNames -notcontains [string]$name) { Add-Failure "Filter returned unexpected node '$name'." } }
            foreach ($name in $workerNames) { if ($returnedNames -notcontains $name) { Write-Log "NOTE: worker '$name' excluded by filter; inspect GPU allocatable and candidate payload." } }
            if ($f.PSObject.Properties.Name -notcontains 'NodeNames') { Add-Failure 'Filter response is missing NodeNames property.' }
        } catch { Add-Failure "Filter response is not valid expected JSON: $($_.Exception.Message)" }
    }

    $priority = Invoke-HttpPost "http://127.0.0.1:$LocalPort/prioritize" $body
    Write-Log "PRIORITIZE HTTP=$($priority.Status) RAW=$($priority.Content)"
    if ($priority.Status -ne 200) { Add-Failure "Prioritize endpoint returned HTTP $($priority.Status)." }
    else {
        try {
            $scores = @($priority.Content | ConvertFrom-Json -ErrorAction Stop)
            Write-Log "PRIORITIZE entries=$($scores.Count)"
            foreach ($s in $scores) { Write-Log "SCORE Host='$($s.Host)' Score='$($s.Score)'" }
            if ($scores.Count -eq 0) { Add-Failure 'Prioritize response returned an empty score list.' }
            foreach ($s in $scores) {
                if (-not $s.Host -or $null -eq $s.Score) { Add-Failure 'Prioritize response entry is missing Host or Score.' }
                if ([int]$s.Score -lt 0 -or [int]$s.Score -gt 10) { Add-Failure "Out-of-range score for '$($s.Host)': $($s.Score)" }
            }
        } catch { Add-Failure "Prioritize response is not valid expected JSON: $($_.Exception.Message)" }
    }

    Write-Log '--- STATIC SCHEDULER CONFIG / PROCESS ARGUMENTS ---'
    $configPath = Join-Path (Get-Location) 'dist\chrono-1.0.0\config\kube-scheduler-config.yaml'
    if (Test-Path $configPath) { Write-Log "HOST_CONFIG=$configPath"; Get-Content $configPath | ForEach-Object { Write-Log $_ } }
    else { Write-Log "HOST_CONFIG_NOT_FOUND=$configPath" }
    if (@($schedPods.items).Count -gt 0) {
        $schedulerPodName = [string]$schedPods.items[0].metadata.name
        $manifest = Invoke-Kubectl @('get','pod',$schedulerPodName,'-n','kube-system','-o','json') -AllowFailure
        if ($manifest.ExitCode -eq 0) {
            $sobj = $manifest.Text | ConvertFrom-Json
            foreach ($c in $sobj.spec.containers) { Write-Log "SCHEDULER_CONTAINER=$($c.name) COMMAND=$($c.command -join ' ') ARGS=$($c.args -join ' ')" }
        }
    } else { Write-Log 'SCHEDULER_POD_NOT_FOUND; skipped process args.' }

    Write-Log '--- DIAGNOSTIC CONCLUSION ---'
    if ($script:Failures.Count -eq 0) { Write-Log 'DIRECT CONTRACT CHECKS: PASS. Compare this successful raw endpoint response with scheduler events/logs; handoff failure is likely scheduler-side or candidate-set related, not Chrono HTTP contract.' }
    else { Write-Log "DIRECT CONTRACT CHECKS: FAILURES=$($script:Failures.Count)"; foreach ($x in $script:Failures) { Write-Log "FAILURE: $x" } }
    Write-Log "TARGET_POD_ASSIGNED_NODE='$podNode' (empty means still Pending)"
    Write-Log 'No Kubernetes objects were created, patched, deleted, or restarted by this script.'
}
catch {
    Add-Failure $_.Exception.Message
}
finally {
    if ($pf -and -not $pf.HasExited) { Stop-Process -Id $pf.Id -Force -ErrorAction SilentlyContinue; Write-Log 'Stopped local port-forward process.' }
    Write-Log "Evidence saved: $logPath"
    $script:LogLines | Set-Content -Path $logPath -Encoding UTF8
}

if ($script:Failures.Count -gt 0) { exit 2 } else { exit 0 }
