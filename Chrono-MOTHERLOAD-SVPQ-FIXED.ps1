# Chrono SVPQ - Read-only scheduler-stage motherload diagnostics
# PowerShell 5.1 compatible. This script does NOT mutate the cluster.
[CmdletBinding()]
param(
    [string]$Context = "kind-chrono-part3",
    [string]$ClusterName = "chrono-part3",
    [string]$TestNamespace = "chrono-test",
    [string]$TestPod = "chrono-gpu-smoke-pod",
    [string]$ChronoNamespace = "chrono-system",
    [string]$ChronoDeployment = "chrono-placement-webhook"
)

$ErrorActionPreference = "Continue"
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$root = (Get-Location).Path
$outDir = Join-Path $root "evidence\diagnostics"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$LogPath = Join-Path $outDir "CHRONO-MOTHERLOAD-FIXED-$stamp.log"

function Write-Log {
    param([AllowEmptyString()][string]$Message = "")
    Add-Content -LiteralPath $LogPath -Value $Message -Encoding UTF8
}

function Section {
    param([string]$Name)
    Write-Log ""
    Write-Log ("=" * 88)
    Write-Log $Name
    Write-Log ("=" * 88)
}

function Invoke-Native {
    param(
        [Parameter(Mandatory=$true)][string]$Exe,
        [Parameter(Mandatory=$true)][string[]]$Arguments,
        [string]$Label = ""
    )
    if ($Label) { Write-Log "`n--- $Label ---" }
    $displayArgs = ($Arguments | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"','\"') + '"' } else { $_ }
    }) -join ' '
    Write-Log ("> " + $Exe + " " + $displayArgs)
    try {
        # Critical: splat the argument array. Do not invoke the executable path alone.
        $result = @(& $Exe @Arguments 2>&1)
        $code = $LASTEXITCODE
        if ($null -eq $code) { $code = 0 }
        foreach ($line in $result) { Write-Log ([string]$line) }
        Write-Log "[EXIT CODE: $code]"
        return [pscustomobject]@{ ExitCode=[int]$code; Output=($result -join "`n") }
    }
    catch {
        Write-Log ("[INVOCATION EXCEPTION] " + $_.Exception.Message)
        return [pscustomobject]@{ ExitCode=999; Output=$_.Exception.Message }
    }
}

function Invoke-Kubectl {
    param([string[]]$Arguments, [string]$Label = "")
    return Invoke-Native -Exe $script:Kubectl -Arguments $Arguments -Label $Label
}

function Invoke-Docker {
    param([string[]]$Arguments, [string]$Label = "")
    return Invoke-Native -Exe $script:Docker -Arguments $Arguments -Label $Label
}

Write-Log "CHRONO SVPQ READ-ONLY MOTHERLOAD"
Write-Log "Timestamp: $(Get-Date -Format o)"
Write-Log "Working directory: $root"
Write-Log "Context requested: $Context"
Write-Log "Cluster: $ClusterName"
Write-Log "PowerShell: $($PSVersionTable.PSVersion)"
Write-Log "Log: $LogPath"

$script:Kubectl = (Get-Command kubectl.exe -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source)
if (-not $script:Kubectl) { $script:Kubectl = (Get-Command kubectl -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source) }
$script:Docker = (Get-Command docker.exe -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source)
if (-not $script:Docker) { $script:Docker = (Get-Command docker -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source) }

if (-not $script:Kubectl -or -not (Test-Path -LiteralPath $script:Kubectl)) {
    Write-Log "FATAL: kubectl executable not found."
    Write-Output "FATAL: kubectl executable not found. Log: $LogPath"
    exit 2
}
if (-not $script:Docker -or -not (Test-Path -LiteralPath $script:Docker)) {
    Write-Log "FATAL: docker executable not found."
    Write-Output "FATAL: docker executable not found. Log: $LogPath"
    exit 2
}
Write-Log "kubectl executable: $script:Kubectl"
Write-Log "docker executable: $script:Docker"

Section "0. ARGUMENT-PASSING SELF-CHECK"
$kcheck = Invoke-Kubectl -Arguments @("version","--client","--output=yaml") -Label "kubectl version"
$dcheck = Invoke-Docker -Arguments @("version","--format","{{.Client.Version}}") -Label "docker client version"
if ($kcheck.Output -match '(?i)kubectl controls the Kubernetes cluster manager|^Usage: kubectl' -or
    $dcheck.Output -match '(?i)^Usage: docker') {
    Write-Log "FATAL: native command returned generic help. Argument passing is still broken; aborting."
    Write-Output "FAIL: command argument self-check failed. No cluster diagnostics attempted. Log: $LogPath"
    exit 3
}
if ($kcheck.ExitCode -ne 0 -or $dcheck.ExitCode -ne 0) {
    Write-Log "FATAL: kubectl/docker self-check returned non-zero exit code."
    Write-Output "FAIL: command self-check failed. Log: $LogPath"
    exit 4
}

Section "1. ACTIVE KUBERNETES CONTEXT"
$ctx = Invoke-Kubectl -Arguments @("config","current-context") -Label "Current context"
if ($ctx.Output.Trim() -ne $Context) {
    Write-Log "FATAL: active context does not match requested context. No further commands run."
    Write-Output "STOP: active context is '$($ctx.Output.Trim())', expected '$Context'. Log: $LogPath"
    exit 5
}
Invoke-Kubectl -Arguments @("version","--output=yaml") -Label "Client/server version"
Invoke-Kubectl -Arguments @("cluster-info") -Label "Cluster info"
Invoke-Kubectl -Arguments @("get","--raw=/readyz?verbose") -Label "API server readiness"

Section "2. NODES, PODS, AND EVENTS"
Invoke-Kubectl -Arguments @("get","nodes","-o","wide") -Label "Nodes wide"
Invoke-Kubectl -Arguments @("get","nodes","-o","yaml") -Label "Nodes YAML"
Invoke-Kubectl -Arguments @("get","pods","-A","-o","wide") -Label "All pods"
Invoke-Kubectl -Arguments @("get","events","-A","--sort-by=.lastTimestamp") -Label "All events chronological"

Section "3. TARGET GPU POD"
Invoke-Kubectl -Arguments @("-n",$TestNamespace,"get","pod",$TestPod,"-o","yaml") -Label "Target pod YAML"
Invoke-Kubectl -Arguments @("-n",$TestNamespace,"describe","pod",$TestPod) -Label "Target pod describe"
Invoke-Kubectl -Arguments @("-n",$TestNamespace,"get","pod",$TestPod,"-o","jsonpath={.status.phase}{'\n'}{.spec.schedulerName}{'\n'}{.spec.nodeName}{'\n'}") -Label "Target pod phase scheduler node"
Invoke-Kubectl -Arguments @("-n",$TestNamespace,"get","pod",$TestPod,"-o","jsonpath={range .status.conditions[*]}{.type}{'='}{.status}{': '}{.reason}{' '}{.message}{'\n'}{end}") -Label "Target pod conditions"
Invoke-Kubectl -Arguments @("-n",$TestNamespace,"logs",$TestPod,"--all-containers=true","--tail=300") -Label "Target pod logs"

Section "4. CHRONO SERVICE AND EXTENDER"
Invoke-Kubectl -Arguments @("-n",$ChronoNamespace,"get","deployment",$ChronoDeployment,"-o","yaml") -Label "Chrono deployment YAML"
Invoke-Kubectl -Arguments @("-n",$ChronoNamespace,"describe","deployment",$ChronoDeployment) -Label "Chrono deployment describe"
Invoke-Kubectl -Arguments @("-n",$ChronoNamespace,"get","pods","-o","wide") -Label "Chrono pods"
Invoke-Kubectl -Arguments @("-n",$ChronoNamespace,"get","service","chrono-placement-webhook","-o","yaml") -Label "Chrono service"
Invoke-Kubectl -Arguments @("-n",$ChronoNamespace,"get","endpoints","chrono-placement-webhook","-o","yaml") -Label "Chrono endpoints"
Invoke-Kubectl -Arguments @("-n",$ChronoNamespace,"get","endpointslices","-l","kubernetes.io/service-name=chrono-placement-webhook","-o","yaml") -Label "Chrono EndpointSlices"
$chronoPods = Invoke-Kubectl -Arguments @("-n",$ChronoNamespace,"get","pods","-l","app.kubernetes.io/name=placement-webhook","-o","jsonpath={.items[*].metadata.name}") -Label "Chrono pod names"
if ($chronoPods.ExitCode -eq 0 -and $chronoPods.Output.Trim()) {
    foreach ($p in ($chronoPods.Output -split '\s+')) {
        Invoke-Kubectl -Arguments @("-n",$ChronoNamespace,"describe","pod",$p) -Label "Chrono pod describe $p"
        Invoke-Kubectl -Arguments @("-n",$ChronoNamespace,"logs",$p,"--all-containers=true","--tail=2000","--timestamps=true") -Label "Chrono pod logs $p"
        Invoke-Kubectl -Arguments @("-n",$ChronoNamespace,"logs",$p,"--all-containers=true","--previous","--tail=500","--timestamps=true") -Label "Chrono previous logs $p"
    }
}

Section "5. KUBE-SCHEDULER POD AND LOGS"
$sched = Invoke-Kubectl -Arguments @("-n","kube-system","get","pods","-l","component=kube-scheduler","-o","jsonpath={.items[*].metadata.name}") -Label "Scheduler pod names"
if ($sched.ExitCode -eq 0 -and $sched.Output.Trim()) {
    foreach ($p in ($sched.Output -split '\s+')) {
        Invoke-Kubectl -Arguments @("-n","kube-system","get","pod",$p,"-o","yaml") -Label "Scheduler pod YAML $p"
        Invoke-Kubectl -Arguments @("-n","kube-system","describe","pod",$p) -Label "Scheduler pod describe $p"
        Invoke-Kubectl -Arguments @("-n","kube-system","logs",$p,"-c","kube-scheduler","--tail=2500","--timestamps=true") -Label "Scheduler current logs $p"
        Invoke-Kubectl -Arguments @("-n","kube-system","logs",$p,"-c","kube-scheduler","--previous","--tail=1000","--timestamps=true") -Label "Scheduler previous logs $p"
    }
}
else {
    Invoke-Kubectl -Arguments @("-n","kube-system","get","pods","-o","wide") -Label "kube-system pods fallback"
}

Section "6. SCHEDULER CONFIGURATION FILES ON WINDOWS HOST"
$relativeConfig = Join-Path $root "dist\chrono-1.0.0\config\kube-scheduler-config.yaml"
if (Test-Path -LiteralPath $relativeConfig) {
    Write-Log "Host bind-mounted scheduler config: $relativeConfig"
    Get-Content -LiteralPath $relativeConfig | ForEach-Object { Write-Log $_ }
}
else {
    Write-Log "Expected host config not found: $relativeConfig"
}
$manifestCandidates = @(
    (Join-Path $root "dist\chrono-1.0.0\config\kube-scheduler.yaml"),
    (Join-Path $root "dist\chrono-1.0.0\manifests\kube-scheduler.yaml"),
    (Join-Path $root "kind\kube-scheduler.yaml")
)
foreach ($m in $manifestCandidates) {
    if (Test-Path -LiteralPath $m) {
        Write-Log "`n--- Host scheduler manifest: $m ---"
        Get-Content -LiteralPath $m | ForEach-Object { Write-Log $_ }
    }
}

Section "7. DOCKER/KIND CONTROL-PLANE DETAILS"
Invoke-Docker -Arguments @("ps","-a","--filter","name=$ClusterName","--no-trunc") -Label "Kind containers"
Invoke-Docker -Arguments @("inspect","$ClusterName-control-plane","--format","{{json .Mounts}}") -Label "Control-plane mounts"
Invoke-Docker -Arguments @("inspect","$ClusterName-control-plane","--format","{{json .State}}") -Label "Control-plane state"
Invoke-Docker -Arguments @("logs","--tail","300","$ClusterName-control-plane") -Label "Control-plane Docker logs"
Invoke-Docker -Arguments @("exec","$ClusterName-control-plane","crictl","ps","-a") -Label "CRI containers"
Invoke-Docker -Arguments @("exec","$ClusterName-control-plane","crictl","pods","-a") -Label "CRI pods"
Invoke-Docker -Arguments @("exec","$ClusterName-control-plane","sh","-c","grep -nE 'kube-scheduler|--config' /etc/kubernetes/manifests/kube-scheduler.yaml") -Label "Scheduler static pod args"
Invoke-Docker -Arguments @("exec","$ClusterName-control-plane","sh","-c","cat /etc/resolv.conf; echo '--- hosts ---'; cat /etc/hosts") -Label "Control-plane resolver and hosts"
Invoke-Docker -Arguments @("exec","$ClusterName-control-plane","sh","-c","wget -S -O- -T 3 http://10.96.201.242:8888/readyz 2>&1 || true") -Label "Control-plane direct ClusterIP probe"

Section "8. CRI SCHEDULER CONTAINER LOGS"
$cri = Invoke-Docker -Arguments @("exec","$ClusterName-control-plane","crictl","ps","-a","--name","kube-scheduler","-o","json") -Label "Scheduler CRI container JSON"
if ($cri.ExitCode -eq 0) {
    try {
        $obj = $cri.Output | ConvertFrom-Json
        $items = @()
        if ($obj.containers) { $items = @($obj.containers) }
        foreach ($item in $items) {
            if ($item.id) {
                Invoke-Docker -Arguments @("exec",$ClusterName+"-control-plane","crictl","logs","--tail=2500",$item.id) -Label "CRI scheduler logs $($item.id)"
            }
        }
    } catch {
        Write-Log ("Could not parse CRI JSON: " + $_.Exception.Message)
        Write-Log $cri.Output
    }
}

Section "9. RBAC AND SCHEDULER CONFIGMAP SNAPSHOT"
Invoke-Kubectl -Arguments @("get","clusterrolebinding","system:kube-scheduler","-o","yaml") -Label "Scheduler ClusterRoleBinding"
Invoke-Kubectl -Arguments @("get","rolebinding","extension-apiserver-authentication-reader","-n","kube-system","-o","yaml") -Label "Authentication config reader RoleBinding"
Invoke-Kubectl -Arguments @("auth","can-i","list","nodes","--as=system:kube-scheduler") -Label "Scheduler can list nodes"
Invoke-Kubectl -Arguments @("auth","can-i","list","pods","--all-namespaces","--as=system:kube-scheduler") -Label "Scheduler can list pods"
Invoke-Kubectl -Arguments @("auth","can-i","get","configmap/extension-apiserver-authentication","-n","kube-system","--as=system:kube-scheduler") -Label "Scheduler can read auth configmap"
Invoke-Kubectl -Arguments @("get","resourcequota","-A","-o","yaml") -Label "Resource quotas"
Invoke-Kubectl -Arguments @("get","limitrange","-A","-o","yaml") -Label "Limit ranges"

Section "10. AUTOMATED EVIDENCE CHECKS"
$all = Get-Content -LiteralPath $LogPath -Raw
$checks = [ordered]@{
    "kubectl command arguments visibly recorded" = ($all -match '> .+kubectl(\.exe)? version --client')
    "docker command arguments visibly recorded" = ($all -match '> .+docker(\.exe)? version')
    "Chrono filter request observed" = ($all -match 'POST /filter')
    "Chrono prioritize request observed" = ($all -match 'POST /prioritize')
    "GPU test pod Pending evidence present" = ($all -match 'Pending')
    "Scheduler extender configuration reference present" = ($all -match 'chrono-placement-webhook|filterVerb|prioritizeVerb')
}
foreach ($key in $checks.Keys) {
    Write-Log ("[CHECK] {0}: {1}" -f $key, $(if ($checks[$key]) { "FOUND" } else { "NOT FOUND" }))
}
Write-Log ""
Write-Log "END OF READ-ONLY COLLECTION"
Write-Log "No Kubernetes resources were created, patched, restarted, or deleted by this script."

Write-Output "Diagnostic collection complete: $LogPath"
Write-Output "This script was read-only. Review the log for command exit codes and the automated evidence checks."
