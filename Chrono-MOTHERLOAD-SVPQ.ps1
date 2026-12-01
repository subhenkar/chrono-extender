# Chrono SVPQ MOTHERLOAD diagnostic collector
# PowerShell 5.1 compatible. READ-ONLY: does not patch, restart, delete, apply, or mutate cluster resources.
[CmdletBinding()]
param(
    [string]$Context = 'kind-chrono-part3',
    [string]$ClusterName = 'chrono-part3',
    [string]$Namespace = 'chrono-test',
    [string]$Pod = 'chrono-gpu-smoke-pod',
    [string]$ChronoNamespace = 'chrono-system',
    [string]$ChronoDeployment = 'chrono-placement-webhook',
    [string]$OutputDirectory = '.\evidence\diagnostics'
)

$ErrorActionPreference = 'Continue'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$repo = (Get-Location).Path
$outDir = Join-Path $repo $OutputDirectory
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$log = Join-Path $outDir "CHRONO-MOTHERLOAD-$stamp.log"
$script:LogWriter = New-Object System.IO.StreamWriter($log, $false, (New-Object System.Text.UTF8Encoding($true)))
$script:LogWriter.AutoFlush = $true

function Write-Line([string]$Text = '') { $script:LogWriter.WriteLine($Text) }
function Section([string]$Name) { Write-Line ''; Write-Line ('=' * 100); Write-Line(" $Name"); Write-Line(('=' * 100)) }
function Run-Cmd([string]$Name, [string]$Exe, [string[]]$Args) {
    Section $Name
    Write-Line ("> $Exe " + ($Args -join ' '))
    try {
        $result = & $Exe @Args 2>&1
        $code = $LASTEXITCODE
        foreach ($line in $result) { Write-Line ([string]$line) }
        Write-Line "[EXIT CODE: $code]"
    } catch { Write-Line "[COMMAND EXCEPTION] $($_.Exception.Message)" }
}
function Run-DockerExec([string]$Name, [string[]]$Args) {
    Run-Cmd $Name $dockerPath (@('exec', $controlPlane) + $Args)
}

try {
    $kubectlCmd = Get-Command kubectl -ErrorAction Stop
    $dockerCmd = Get-Command docker -ErrorAction Stop
    $kubectlPath = $kubectlCmd.Source
    $dockerPath = $dockerCmd.Source
    $controlPlane = "$ClusterName-control-plane"

    Section 'COLLECTOR / HOST / TIME'
    Write-Line "Timestamp local: $(Get-Date -Format o)"
    Write-Line "Computer: $env:COMPUTERNAME"
    Write-Line "User: $env:USERNAME"
    Write-Line "Working directory: $repo"
    Write-Line "PowerShell: $($PSVersionTable.PSVersion)"
    Write-Line "kubectl: $kubectlPath"
    Write-Line "docker: $dockerPath"
    Write-Line "Context required: $Context"
    Write-Line "Cluster control-plane container: $controlPlane"
    Write-Line "Output: $log"

    $current = (& $kubectlPath config current-context 2>&1 | Out-String).Trim()
    Write-Line "Current kubectl context: $current"
    if ($current -ne $Context) {
        Write-Line "SAFETY STOP: context mismatch. No cluster diagnostics were run against another context."
        return
    }

    Run-Cmd 'KUBECTL CLIENT / CONTEXT / CLUSTER INFO' $kubectlPath @('version','--client','-o','yaml')
    Run-Cmd 'KUBECTL CONFIG CURRENT CONTEXT (REDACTED)' $kubectlPath @('config','view','--minify')
    Run-Cmd 'CLUSTER INFO' $kubectlPath @('cluster-info')
    Run-Cmd 'API SERVER DISCOVERY' $kubectlPath @('get','--raw','/readyz?verbose')
    Run-Cmd 'ALL NODES SUMMARY' $kubectlPath @('--context',$Context,'get','nodes','-o','wide')
    Run-Cmd 'ALL NODES FULL JSON' $kubectlPath @('--context',$Context,'get','nodes','-o','json')
    Run-Cmd 'ALL NODES DESCRIBE' $kubectlPath @('--context',$Context,'describe','nodes')
    Run-Cmd 'ALL NAMESPACES / PODS / SERVICES' $kubectlPath @('--context',$Context,'get','ns,pods,svc','-A','-o','wide')
    Run-Cmd 'ALL CLUSTER EVENTS CHRONOLOGICAL' $kubectlPath @('--context',$Context,'get','events','-A','--sort-by=.metadata.creationTimestamp','-o','wide')

    Run-Cmd 'TARGET POD JSON' $kubectlPath @('--context',$Context,'-n',$Namespace,'get','pod',$Pod,'-o','json')
    Run-Cmd 'TARGET POD YAML' $kubectlPath @('--context',$Context,'-n',$Namespace,'get','pod',$Pod,'-o','yaml')
    Run-Cmd 'TARGET POD DESCRIBE' $kubectlPath @('--context',$Context,'-n',$Namespace,'describe','pod',$Pod)
    Run-Cmd 'TARGET NAMESPACE EVENTS' $kubectlPath @('--context',$Context,'-n',$Namespace,'get','events','--sort-by=.metadata.creationTimestamp','-o','wide')
    Run-Cmd 'TARGET NAMESPACE ALL RESOURCES' $kubectlPath @('--context',$Context,'-n',$Namespace,'get','all','-o','wide')
    Run-Cmd 'TARGET POD LOGS IF ANY' $kubectlPath @('--context',$Context,'-n',$Namespace,'logs',$Pod,'--all-containers=true','--timestamps=true')
    Run-Cmd 'TARGET POD PREVIOUS LOGS IF ANY' $kubectlPath @('--context',$Context,'-n',$Namespace,'logs',$Pod,'--all-containers=true','--previous=true','--timestamps=true')

    Run-Cmd 'CHRONO NAMESPACE RESOURCES' $kubectlPath @('--context',$Context,'-n',$ChronoNamespace,'get','all,cm,sa','-o','wide')
    Run-Cmd 'CHRONO DEPLOYMENT YAML' $kubectlPath @('--context',$Context,'-n',$ChronoNamespace,'get','deployment',$ChronoDeployment,'-o','yaml')
    Run-Cmd 'CHRONO DEPLOYMENT DESCRIBE' $kubectlPath @('--context',$Context,'-n',$ChronoNamespace,'describe','deployment',$ChronoDeployment)
    Run-Cmd 'CHRONO SERVICE JSON' $kubectlPath @('--context',$Context,'-n',$ChronoNamespace,'get','service','chrono-placement-webhook','-o','json')
    Run-Cmd 'CHRONO ENDPOINTS' $kubectlPath @('--context',$Context,'-n',$ChronoNamespace,'get','endpoints','chrono-placement-webhook','-o','yaml')
    Run-Cmd 'CHRONO ENDPOINT SLICES' $kubectlPath @('--context',$Context,'-n',$ChronoNamespace,'get','endpointslices','-l','kubernetes.io/service-name=chrono-placement-webhook','-o','yaml')
    Run-Cmd 'CHRONO PODS' $kubectlPath @('--context',$Context,'-n',$ChronoNamespace,'get','pods','-o','wide')
    Run-Cmd 'CHRONO POD DESCRIBE' $kubectlPath @('--context',$Context,'-n',$ChronoNamespace,'describe','pods','-l','app.kubernetes.io/name=placement-webhook')
    Run-Cmd 'CHRONO CURRENT LOGS LAST 2000 LINES' $kubectlPath @('--context',$Context,'-n',$ChronoNamespace,'logs','-l','app.kubernetes.io/name=placement-webhook','--all-containers=true','--prefix=true','--timestamps=true','--tail=2000')

    Run-Cmd 'SCHEDULER POD AND MANIFEST' $kubectlPath @('--context',$Context,'-n','kube-system','get','pod','kube-scheduler-'+$ClusterName+'-control-plane','-o','yaml')
    Run-Cmd 'SCHEDULER STATIC POD MANIFEST ON HOST' $dockerPath @('exec',$controlPlane,'sh','-c','cat /etc/kubernetes/manifests/kube-scheduler.yaml')
    Run-Cmd 'SCHEDULER CONFIG MOUNTED FILE' $dockerPath @('exec',$controlPlane,'sh','-c','cat /etc/kubernetes/chrono-scheduler-config.yaml')
    Run-Cmd 'SCHEDULER KUBECONFIG FILE METADATA ONLY' $dockerPath @('exec',$controlPlane,'sh','-c','ls -l /etc/kubernetes/scheduler.conf /etc/kubernetes/chrono-scheduler-config.yaml')
    Run-Cmd 'SCHEDULER PROCESS ARGS' $dockerPath @('exec',$controlPlane,'sh','-c','ps -ef | grep [k]ube-scheduler')
    Run-Cmd 'SCHEDULER STATIC POD STATUS' $dockerPath @('exec',$controlPlane,'sh','-c','crictl ps -a --name kube-scheduler')
    Run-Cmd 'SCHEDULER LOG CURRENT CONTAINER' $dockerPath @('exec',$controlPlane,'sh','-c','id=$(crictl ps -q --name kube-scheduler | head -n 1); echo CURRENT_CONTAINER=$id; if [ -n "$id" ]; then crictl logs --timestamps "$id" 2>&1; fi')
    Run-Cmd 'SCHEDULER LOG PREVIOUS CONTAINER' $dockerPath @('exec',$controlPlane,'sh','-c','id=$(crictl ps -a -q --name kube-scheduler | sed -n "2p"); echo PREVIOUS_CONTAINER=$id; if [ -n "$id" ]; then crictl logs --timestamps "$id" 2>&1; fi')
    Run-Cmd 'SCHEDULER CONFIG FILE MOUNT DETAILS' $dockerPath @('inspect',$controlPlane,'--format','{{json .Mounts}}')
    Run-Cmd 'SCHEDULER NODE RESOLVER / HOSTS' $dockerPath @('exec',$controlPlane,'sh','-c','cat /etc/resolv.conf; echo ---HOSTS---; cat /etc/hosts')
    Run-Cmd 'SCHEDULER DNS / SERVICE CONNECTIVITY' $dockerPath @('exec',$controlPlane,'sh','-c','(getent hosts chrono-placement-webhook.chrono-system.svc || true); (curl -sS -m 4 http://10.96.201.242:8888/readyz || true)')

    Run-Cmd 'KUBERNETES SCHEDULER CONFIGMAPS' $kubectlPath @('--context',$Context,'-n','kube-system','get','configmaps','-o','yaml')
    Run-Cmd 'SCHEDULER RBAC BINDINGS' $kubectlPath @('--context',$Context,'get','clusterrolebinding','system:kube-scheduler','-o','yaml')
    Run-Cmd 'SCHEDULER EXTENSION AUTH READER ROLEBINDING' $kubectlPath @('--context',$Context,'-n','kube-system','get','rolebinding','extension-apiserver-authentication-reader','-o','yaml')
    Run-Cmd 'SCHEDULER AUTHORIZATION CHECKS' $kubectlPath @('--context',$Context,'auth','can-i','list','nodes','--as=system:kube-scheduler')
    Run-Cmd 'SCHEDULER AUTHORIZATION CHECK PODS' $kubectlPath @('--context',$Context,'auth','can-i','list','pods','--all-namespaces','--as=system:kube-scheduler')

    Run-Cmd 'KIND CLUSTER LIST' $dockerPath @('ps','--filter','name='+$ClusterName,'--format','table {{.Names}}`t{{.Status}}`t{{.Ports}}')
    Run-Cmd 'CONTROL PLANE CONTAINER INSPECT' $dockerPath @('inspect',$controlPlane,'--format','{{json .State}} {{json .Config.Cmd}} {{json .Mounts}}')
    Run-Cmd 'CONTROL PLANE NETWORKS' $dockerPath @('inspect',$controlPlane,'--format','{{json .NetworkSettings.Networks}}')
    Run-Cmd 'CONTROL PLANE CRI PODS' $dockerPath @('exec',$controlPlane,'sh','-c','crictl pods -a')
    Run-Cmd 'CONTROL PLANE KUBELET LOGS RECENT' $dockerPath @('exec',$controlPlane,'sh','-c','journalctl -u kubelet --no-pager -n 300 2>&1')

    Run-Cmd 'CHRONO CHART VALUES / RELEASE' $kubectlPath @('--context',$Context,'-n',$ChronoNamespace,'get','deploy',$ChronoDeployment,'-o','jsonpath={.metadata.labels.helm\.sh/chart}{"\n"}{.metadata.annotations.meta\.helm\.sh/release-name}{"\n"}{.spec.template.spec.containers[0].image}{"\n"}')
    Run-Cmd 'POD RESOURCEQUOTA / LIMITRANGE' $kubectlPath @('--context',$Context,'-n',$Namespace,'get','resourcequota,limitrange','-o','yaml')
    Run-Cmd 'POD PVC / STORAGE CLAIMS' $kubectlPath @('--context',$Context,'-n',$Namespace,'get','pvc','-o','yaml')
    Run-Cmd 'POD SCHEDULER EXTENDER REQUEST EVENT SEARCH' $kubectlPath @('--context',$Context,'get','events','-A','--sort-by=.metadata.creationTimestamp','-o','custom-columns=TIME:.lastTimestamp,NS:.metadata.namespace,REASON:.reason,FROM:.source.component,MESSAGE:.message')

    Section 'END OF MOTHERLOAD'
    Write-Line 'Collector completed. This script is read-only; it did not alter cluster resources.'
    Write-Line "Log file: $log"
} finally {
    if ($script:LogWriter) { $script:LogWriter.Flush(); $script:LogWriter.Dispose() }
}
Write-Host "MOTHERLOAD COMPLETE. No cluster resources were changed." -ForegroundColor Green
Write-Host "Log: $log" -ForegroundColor Cyan
