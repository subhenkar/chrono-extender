[CmdletBinding()]
param(
    [string]$ClusterName = "chrono-part3",
    [int]$SamplesPerEndpoint = 30
)

$ErrorActionPreference = "Stop"
$Context = "kind-$ClusterName"
$Stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$EvidenceDir = Join-Path (Get-Location) "validation\svpq\performance-security"
New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null
$TranscriptPath = Join-Path $EvidenceDir "performance-security-$Stamp.log"
$PyPath = Join-Path $env:TEMP "chrono-perf-$Stamp.py"
$RemotePyPath = "/tmp/chrono-perf-$Stamp.py"
$TranscriptStarted = $false
$ControlPlaneContainer = $null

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
    $outText = ($output | ForEach-Object { "$_" }) -join "`n"
    if (-not $AllowFailure -and $code -ne 0) {
        throw "kubectl $($KubectlArguments -join ' ') failed ($code): $outText"
    }
    return [pscustomobject]@{ ExitCode = $code; Output = $outText }
}
function Invoke-Docker {
    param([string[]]$DockerArguments, [switch]$AllowFailure)
    $stdout = Join-Path $env:TEMP ("chrono-docker-out-" + [guid]::NewGuid().ToString("N") + ".txt")
    $stderr = Join-Path $env:TEMP ("chrono-docker-err-" + [guid]::NewGuid().ToString("N") + ".txt")
    try {
        $quoted = @()
        foreach ($arg in $DockerArguments) {
            $v = [string]$arg
            $v = $v.Replace('"','\"')
            $quoted += ('"' + $v + '"')
        }
        $proc = Start-Process -FilePath "docker.exe" -ArgumentList ($quoted -join " ") -NoNewWindow -Wait -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        $outText = ""
        $errText = ""
        if (Test-Path $stdout) { $outText = Get-Content $stdout -Raw }
        if (Test-Path $stderr) { $errText = Get-Content $stderr -Raw }
        $combined = ($outText + "`n" + $errText).Trim()
        if (-not $AllowFailure -and $proc.ExitCode -ne 0) {
            throw "docker $($DockerArguments -join ' ') failed ($($proc.ExitCode)): $combined"
        }
        return [pscustomobject]@{ ExitCode = [int]$proc.ExitCode; Output = $combined }
    }
    finally {
        Remove-Item $stdout,$stderr -Force -ErrorAction SilentlyContinue
    }
}

try {
    Start-Transcript -Path $TranscriptPath -Force | Out-Null
    $TranscriptStarted = $true
    Write-Host "===== Chrono performance/security baseline =====" -ForegroundColor Cyan

    $ctx = Invoke-Kubectl @("config","current-context")
    if ($ctx.Output.Trim() -ne $Context) { throw "Wrong context: $($ctx.Output.Trim())" }
    $kindNodes = @(& kind.exe get nodes --name $ClusterName 2>&1)
    $kindExit = $LASTEXITCODE
    if ($kindExit -ne 0) { throw "kind get nodes failed: $($kindNodes -join "`n")" }
    $ControlPlaneContainer = [string](@($kindNodes | ForEach-Object { "$_" } | Where-Object { $_ -match 'control-plane' } | Select-Object -First 1)[0])
    if (-not $ControlPlaneContainer) { throw "Could not discover kind control-plane container for cluster '$ClusterName'." }
    $dockerInspect = Invoke-Docker @("inspect","--format","{{.State.Running}}",$ControlPlaneContainer) -AllowFailure
    if ($dockerInspect.ExitCode -ne 0 -or $dockerInspect.Output -notmatch "true") {
        throw "Discovered kind control-plane container is not running: $ControlPlaneContainer ($($dockerInspect.Output))"
    }
    Write-Host "Kind control-plane container: $ControlPlaneContainer"

    $nodesResult = Invoke-Kubectl @("get","nodes","-o","json")
    $nodesObj = $nodesResult.Output | ConvertFrom-Json
    $nodeList = @($nodesObj.items)
    if ($nodeList.Count -lt 2) { throw "Expected at least two cluster nodes; found $($nodeList.Count)." }
    foreach ($n in $nodeList) {
        $ready = @($n.status.conditions | Where-Object { $_.type -eq "Ready" -and $_.status -eq "True" }).Count -gt 0
        if (-not $ready) { throw "Node $($n.metadata.name) is not Ready." }
    }

    $depResult = Invoke-Kubectl @("-n","chrono-system","get","deployment","chrono-placement-webhook","-o","json")
    $dep = $depResult.Output | ConvertFrom-Json
    $container = $dep.spec.template.spec.containers[0]
    $image = [string]$container.image
    if ($image -notmatch "contractfix1") { throw "Unexpected Chrono image: $image" }
    $podSecurity = $dep.spec.template.spec.securityContext
    $security = $container.securityContext
    $svcResult = Invoke-Kubectl @("-n","chrono-system","get","service","chrono-placement-webhook","-o","json")
    $svc = $svcResult.Output | ConvertFrom-Json
    $serviceIp = [string]$svc.spec.clusterIP
    $servicePort = [int]$svc.spec.ports[0].port
    if (-not $serviceIp -or $serviceIp -eq "None") { throw "Chrono Service has no ClusterIP." }

    Write-Host "Context: $Context"
    Write-Host "Chrono image: $image"
    Write-Host "Ready nodes: $($nodeList.Count)"
    Write-Host "Service: $serviceIp`:$servicePort"

    Write-Host "`n===== Security posture inspection (read-only) =====" -ForegroundColor Cyan
    $checks = @(
        [pscustomobject]@{Name="runAsNonRoot";Pass=($security.runAsNonRoot -eq $true);Value=$security.runAsNonRoot},
        [pscustomobject]@{Name="runAsUser";Pass=($security.runAsUser -eq 10001);Value=$security.runAsUser},
        [pscustomobject]@{Name="allowPrivilegeEscalation=false";Pass=($security.allowPrivilegeEscalation -eq $false);Value=$security.allowPrivilegeEscalation},
        [pscustomobject]@{Name="readOnlyRootFilesystem";Pass=($security.readOnlyRootFilesystem -eq $true);Value=$security.readOnlyRootFilesystem},
        [pscustomobject]@{Name="capabilities.drop ALL";Pass=(@($security.capabilities.drop) -contains "ALL");Value=(@($security.capabilities.drop) -join ",")},
        [pscustomobject]@{Name="seccomp RuntimeDefault";Pass=($podSecurity.seccompProfile.type -eq "RuntimeDefault");Value=$podSecurity.seccompProfile.type},
        [pscustomobject]@{Name="automountServiceAccountToken=false";Pass=($dep.spec.template.spec.automountServiceAccountToken -eq $false);Value=$dep.spec.template.spec.automountServiceAccountToken},
        [pscustomobject]@{Name="CPU request configured";Pass=($null -ne $container.resources.requests.cpu);Value=$container.resources.requests.cpu},
        [pscustomobject]@{Name="Memory request configured";Pass=($null -ne $container.resources.requests.memory);Value=$container.resources.requests.memory},
        [pscustomobject]@{Name="CPU limit configured";Pass=($null -ne $container.resources.limits.cpu);Value=$container.resources.limits.cpu},
        [pscustomobject]@{Name="Memory limit configured";Pass=($null -ne $container.resources.limits.memory);Value=$container.resources.limits.memory}
    )
    foreach ($c in $checks) {
        $status = "PASS"
        if (-not $c.Pass) { $status = "REVIEW" }
        Write-Host ("{0,-42} {1,-8} {2}" -f $c.Name,$status,$c.Value)
    }
    $sa = [string]$dep.spec.template.spec.serviceAccountName
    if (-not $sa) { $sa = "default" }
    $rbac = Invoke-Kubectl @("auth","can-i","--as=system:serviceaccount:chrono-system:$sa","--list","-n","chrono-system") -AllowFailure
    Write-Host "ServiceAccount: $sa"
    Write-Host "RBAC permission listing (inspect below; expected no granted permissions):"
    Write-Host $rbac.Output
    $netpol = Invoke-Kubectl @("-n","chrono-system","get","networkpolicy","-o","wide") -AllowFailure
    Write-Host "NetworkPolicies in chrono-system:"
    Write-Host $netpol.Output
    $selectorParts = @()
    foreach ($prop in $dep.spec.selector.matchLabels.PSObject.Properties) {
        $selectorParts += ($prop.Name + "=" + $prop.Value)
    }
    $podSelector = $selectorParts -join ","
    $top = Invoke-Kubectl @("-n","chrono-system","top","pod","-l",$podSelector,"--no-headers") -AllowFailure
    if ($top.ExitCode -eq 0) { Write-Host "Current pod usage:`n$($top.Output)" }
    else { Write-Host "Pod CPU/memory metrics unavailable (metrics-server not installed or selector mismatch): $($top.Output)" }

    Write-Host "`n===== Kubernetes compatibility evidence =====" -ForegroundColor Cyan
    $versionJson = (Invoke-Kubectl @("version","-o","json")).Output | ConvertFrom-Json
    Write-Host "Client: $($versionJson.clientVersion.gitVersion)"
    Write-Host "Server: $($versionJson.serverVersion.gitVersion)"
    Write-Host "Compatibility claim from this run is limited to the server version above."

    $benchNodes = @()
    foreach ($node in $nodeList) {
        $alloc = @{}
        if ($node.status.allocatable) {
            foreach ($prop in $node.status.allocatable.PSObject.Properties) {
                $alloc[$prop.Name] = [string]$prop.Value
            }
        }
        $benchNodes += [pscustomobject]@{
            metadata = [pscustomobject]@{ name = [string]$node.metadata.name }
            status = [pscustomobject]@{ allocatable = $alloc }
        }
    }
    $nodesJson = ConvertTo-Json -InputObject @($benchNodes) -Depth 20 -Compress
    $nodesB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($nodesJson))
    $pythonLines = @(
'import base64,json,sys,time,urllib.request,urllib.error,statistics',
'service_ip=sys.argv[1]; port=int(sys.argv[2]); samples=int(sys.argv[3]); nodes=json.loads(base64.b64decode(sys.argv[4]).decode("utf-8"))',
'pod={"metadata":{"name":"chrono-perf-probe","namespace":"chrono-test"},"spec":{"containers":[{"name":"probe","resources":{"requests":{"nvidia.com/gpu":"1"},"limits":{"nvidia.com/gpu":"1"}}}]}}',
'base=[]',
'for n in nodes:',
'    base.append({"metadata":{"name":n.get("metadata",{}).get("name","node")},"status":{"allocatable":n.get("status",{}).get("allocatable",{})}})',
'if not base: raise SystemExit("No Node objects supplied")',
'def percentile(xs,p):',
'    ys=sorted(xs); return round(ys[min(len(ys)-1,max(0,int((len(ys)-1)*p)))],3)',
'def send(path,payload):',
'    raw=json.dumps(payload,separators=(",",":")).encode()',
'    req=urllib.request.Request("http://%s:%d%s"%(service_ip,port,path),data=raw,headers={"Content-Type":"application/json"},method="POST")',
'    t=time.perf_counter()',
'    try:',
'        with urllib.request.urlopen(req,timeout=8) as r: data=r.read(); code=r.status',
'        return (time.perf_counter()-t)*1000,code,data',
'    except Exception as e: return (time.perf_counter()-t)*1000,0,str(e).encode()',
'results=[]',
'for count in [2,4,8,16,32,64,128]:',
'    candidates=[]',
'    for i in range(count):',
'        source=base[i%len(base)]',
'        item=json.loads(json.dumps(source))',
'        item.setdefault("metadata",{})["name"]="chrono-bench-node-%03d"%i',
'        candidates.append(item)',
'    payload={"Pod":pod,"Nodes":{"items":candidates}}',
'    payload_bytes=len(json.dumps(payload,separators=(",",":")).encode())',
'    for path in ["/filter","/prioritize"]:',
'        for _ in range(5):',
'            _,code,_=send(path,payload)',
'            if code!=200: raise SystemExit("Warmup failed path=%s HTTP=%s"%(path,code))',
'        timings=[]; errors=[]',
'        for _ in range(samples):',
'            elapsed,code,body=send(path,payload)',
'            if code!=200: errors.append({"status":code,"body":body[:300].decode(errors="replace")})',
'            else: timings.append(elapsed)',
'        if errors: raise SystemExit("Benchmark request failures: "+json.dumps(errors[:3]))',
'        results.append({"nodes":count,"endpoint":path,"samples":len(timings),"payload_bytes":payload_bytes,"p50_ms":percentile(timings,.50),"p95_ms":percentile(timings,.95),"mean_ms":round(statistics.mean(timings),3),"max_ms":round(max(timings),3)})',
'print(json.dumps({"benchmark":"serial-http-roundtrip-from-kind-control-plane","service":service_ip,"port":port,"results":results},indent=2))'
    )
    $python = $pythonLines -join "`n"
    $pyB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($python))
    $bootstrap = "import base64,sys; code=base64.b64decode(sys.argv.pop(1)); exec(compile(code,'chrono-perf.py','exec'))"
    Write-Host "`n===== Serial endpoint latency baseline =====" -ForegroundColor Cyan
    $bench = Invoke-Docker @("exec",$ControlPlaneContainer,"python3","-c",$bootstrap,$pyB64,$serviceIp,[string]$servicePort,[string]$SamplesPerEndpoint,$nodesB64)
    Write-Host $bench.Output
    $jsonStart = $bench.Output.IndexOf("{")
    if ($jsonStart -lt 0) { throw "Benchmark did not return JSON output." }
    $benchJson = $bench.Output.Substring($jsonStart) | ConvertFrom-Json
    $jsonPath = Join-Path $EvidenceDir "performance-results-$Stamp.json"
    $benchJson | ConvertTo-Json -Depth 20 | Set-Content -Path $jsonPath -Encoding UTF8
    Write-Host "Machine-readable benchmark: $jsonPath"

    Write-Host "`n===== Qualification notes =====" -ForegroundColor Cyan
    Write-Host "Latency is serial HTTP round-trip from kind control-plane to Chrono ClusterIP; it includes network and JSON processing."
    Write-Host "This is a baseline characterization, not an SLO pass/fail or production-scale load test."
    Write-Host "Synthetic Node objects are used to scale candidate count; they do not represent additional real cluster nodes."
    Write-Host "TLS/mTLS, NetworkPolicy enforcement, image signing, SBOM and CVE scanning remain customer-policy/release checks."
    Write-Host "`n========== PERFORMANCE/SECURITY BASELINE CAPTURED ==========" -ForegroundColor Green
}
catch {
    Write-Host "`nPERFORMANCE/SECURITY BASELINE FAILED: $($_.Exception.Message)" -ForegroundColor Red
    throw
}
finally {
    if (Test-Path $PyPath) { Remove-Item $PyPath -Force -ErrorAction SilentlyContinue }
    if ($ControlPlaneContainer) { Invoke-Docker @("exec",$ControlPlaneContainer,"rm","-f",$RemotePyPath) -AllowFailure | Out-Null }
    if ($TranscriptStarted) {
        Stop-Transcript | Out-Null
        Write-Host "Evidence transcript: $TranscriptPath"
    }
}
