[CmdletBinding()]
param(
    [string]$BundlePath = (Join-Path $PSScriptRoot 'dist\chrono-1.0.0'),
    [string]$ClusterName = 'chrono-part3',
    [string]$Namespace = 'chrono-system',
    [string]$ReleaseName = 'chrono'
)

$ErrorActionPreference = 'Stop'
$RepoRoot = $PSScriptRoot
$Context = "kind-$ClusterName"

function Require-Command([string]$Name) {
    $c = Get-Command $Name -ErrorAction SilentlyContinue
    if (-not $c) { throw "Required command '$Name' is not available." }
    if ($c.Path) { return $c.Path }; if ($c.Source) { return $c.Source }; throw "Could not resolve executable path for '$Name'."
}
function Invoke-Checked([string]$Exe, [string[]]$CliArguments, [switch]$AllowFailure) {
    $o = [IO.Path]::GetTempFileName()
    $e = [IO.Path]::GetTempFileName()
    try {
        if (-not $CliArguments -or $CliArguments.Count -eq 0) { throw "Invoke-Checked received no command arguments for '$Exe'." }
        $argLine = ($CliArguments | ForEach-Object { '"' + ([string]$_).Replace('"','\"') + '"' }) -join ' '
        $pr = Start-Process -FilePath $Exe -ArgumentList $argLine -NoNewWindow -Wait -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
        $out = if (Test-Path $o) { Get-Content $o -Raw } else { '' }
        $err = if (Test-Path $e) { Get-Content $e -Raw } else { '' }
        if ($pr.ExitCode -ne 0 -and -not $AllowFailure) { throw "$([IO.Path]::GetFileName($Exe)) $($CliArguments -join ' ') failed (exit $($pr.ExitCode)).`n$err`n$out" }
        return [pscustomobject]@{ ExitCode=$pr.ExitCode; StdOut=$out; StdErr=$err }
    } finally { Remove-Item $o,$e -Force -ErrorAction SilentlyContinue }
}
function Write-FinalSchedulerConfig([string]$Path, [string]$ServiceIP, [int]$ServicePort) {
    if ($ServiceIP -notmatch '^(?:\d{1,3}\.){3}\d{1,3}$') { throw "Chrono Service ClusterIP is not a valid IPv4 address: $ServiceIP" }
    foreach ($octet in $ServiceIP.Split('.')) { if ([int]$octet -gt 255) { throw "Chrono Service ClusterIP is invalid: $ServiceIP" } }
    if ($ServicePort -lt 1 -or $ServicePort -gt 65535) { throw "Chrono Service port is invalid: $ServicePort" }
    $yaml = @"
apiVersion: kubescheduler.config.k8s.io/v1
kind: KubeSchedulerConfiguration
clientConnection:
  kubeconfig: /etc/kubernetes/scheduler.conf
profiles:
  - schedulerName: "default-scheduler"
  - schedulerName: "gpu-scheduler"
extenders:
  - urlPrefix: "http://${ServiceIP}:${ServicePort}"
    filterVerb: filter
    prioritizeVerb: prioritize
    weight: 5
    httpTimeout: 5s
    nodeCacheCapable: false
    ignorable: false
    managedResources:
      - name: "nvidia.com/gpu"
        ignoredByScheduler: false
"@
    [IO.File]::WriteAllText($Path, $yaml, (New-Object System.Text.UTF8Encoding($false)))
}
function Update-BundleIntegrity([string]$Root) {
    $manifestPath = Join-Path $Root 'bundle-manifest.json'
    $sumsPath = Join-Path $Root 'SHA256SUMS'
    $manifest = Get-Content $manifestPath -Raw | ConvertFrom-Json
    foreach ($entry in $manifest.files) {
        $rel = ([string]$entry.path).Replace('\','/')
        $full = Join-Path $Root $rel
        if (-not (Test-Path $full -PathType Leaf)) { throw "Manifest file missing: $rel" }
        $entry.size_bytes = (Get-Item $full).Length
        $entry.sha256 = (Get-FileHash $full -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $json = $manifest | ConvertTo-Json -Depth 40
    [IO.File]::WriteAllText($manifestPath, $json, (New-Object System.Text.UTF8Encoding($false)))
    $lines = @()
    foreach ($entry in $manifest.files) {
        $rel = ([string]$entry.path).Replace('\','/')
        $lines += "$($entry.sha256)  $rel"
    }
    $mh = (Get-FileHash $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $lines += "$mh  bundle-manifest.json"
    [IO.File]::WriteAllLines($sumsPath, [string[]]($lines | Sort-Object), (New-Object System.Text.UTF8Encoding($false)))
}
function Restart-Scheduler([string]$DockerExe, [string]$KubectlExe, [string]$PodName) {
    $node = "${ClusterName}-control-plane"
    $old = (Invoke-Checked $KubectlExe @('--context',$Context,'get','pod',$PodName,'-n','kube-system','-o','jsonpath={.status.containerStatuses[0].containerID}')).StdOut.Trim()
    if (-not $old) { throw "Cannot read current scheduler container ID for $PodName." }
    $id = (Invoke-Checked $DockerExe @('exec',$node,'crictl','ps','--name','kube-scheduler','-q')).StdOut.Trim().Split("`n")[0].Trim()
    if (-not $id) { throw 'Cannot find kube-scheduler container with crictl.' }
    Write-Host "Restarting kube-scheduler ($id) to load final configuration..."
    $null = Invoke-Checked $DockerExe @('exec',$node,'crictl','stop',$id)
    $deadline = (Get-Date).AddSeconds(120)
    do {
        Start-Sleep -Seconds 3
        $r = Invoke-Checked $KubectlExe @('--context',$Context,'get','pod',$PodName,'-n','kube-system','-o','jsonpath={.status.containerStatuses[0].containerID}|{.status.containerStatuses[0].ready}') -AllowFailure
        $v = $r.StdOut.Trim().Split('|')
        if ($v.Count -ge 2 -and $v[0] -and $v[0] -ne $old -and $v[1] -eq 'true') {
            Write-Host 'PASS: kube-scheduler restarted and is Ready.'
            return
        }
    } while ((Get-Date) -lt $deadline)
    throw 'kube-scheduler did not restart to Ready within 120 seconds.'
}

try {
    Set-Location $RepoRoot
    $bundle = (Resolve-Path $BundlePath).Path
    $sourceChart = Join-Path $RepoRoot 'helm\placement-webhook'
    $template = Join-Path $sourceChart 'templates\deployment.yaml'
    $bundleConfig = Join-Path $bundle 'config\kube-scheduler-config.yaml'
    $manifestPath = Join-Path $bundle 'bundle-manifest.json'
    $sumsPath = Join-Path $bundle 'SHA256SUMS'
    foreach ($f in @($template,$bundleConfig,$manifestPath,$sumsPath,(Join-Path $bundle 'scripts\deploy-chrono-offline.ps1'),(Join-Path $bundle 'scripts\verify-bundle.ps1'))) {
        if (-not (Test-Path $f)) { throw "Required file not found: $f" }
    }

    $kubectl = Require-Command 'kubectl'
    $docker = Require-Command 'docker'
    $helm = Require-Command 'helm'
    $ctx = (Invoke-Checked $kubectl @('config','current-context')).StdOut.Trim()
    if ($ctx -ne $Context) { throw "Current context is '$ctx', expected '$Context'. Refusing to modify another cluster." }

    Write-Host '[1/6] Permanently fix Helm integer rendering.'
    $src = Get-Content $template -Raw
    $bad = 'value: {{ .Values.extender.maxRequestBytes | quote }}'
    $good = 'value: {{ printf "%d" .Values.extender.maxRequestBytes | quote }}'
    if ($src.Contains($bad)) {
        $src = $src.Replace($bad,$good)
        [IO.File]::WriteAllText($template,$src,(New-Object System.Text.UTF8Encoding($false)))
    } elseif (-not $src.Contains($good)) {
        throw 'Could not locate CHRONO_MAX_REQUEST_BYTES template expression; no speculative edit made.'
    }
    $archive = Join-Path $bundle 'charts\placement-webhook-1.0.0.tgz'
    if (-not (Test-Path (Split-Path $archive -Parent))) { throw 'Offline bundle charts directory is missing.' }
    $null = Invoke-Checked $helm @('package',$sourceChart,'--destination',(Split-Path $archive -Parent))
    if (-not (Test-Path $archive)) { throw "Helm did not produce expected chart archive: $archive" }
    Write-Host 'PASS: Chart archive rebuilt with integer-safe environment rendering.'

    Write-Host '[2/6] Resolve Chrono Service and write final scheduler configuration to the Windows bind-mount source.'
    $serviceIP = (Invoke-Checked $kubectl @('--context',$Context,'-n',$Namespace,'get','service',"$ReleaseName-placement-webhook",'-o','jsonpath={.spec.clusterIP}')).StdOut.Trim()
    if (-not $serviceIP -or $serviceIP -eq 'None') { throw "Chrono Service '$ReleaseName-placement-webhook' has no ClusterIP." }
    $servicePortText = (Invoke-Checked $kubectl @('--context',$Context,'-n',$Namespace,'get','service',"$ReleaseName-placement-webhook",'-o','jsonpath={.spec.ports[0].port}')).StdOut.Trim()
    if (-not $servicePortText) { throw "Chrono Service '$ReleaseName-placement-webhook' has no named http port." }
    $servicePort = 0
    if (-not [int]::TryParse($servicePortText,[ref]$servicePort)) { throw "Chrono Service returned invalid port '$servicePortText'." }
    $readyEndpoints = (Invoke-Checked $kubectl @('--context',$Context,'-n',$Namespace,'get','endpoints',"$ReleaseName-placement-webhook",'-o','jsonpath={.subsets[*].addresses[*].ip}')).StdOut.Trim()
    if (-not $readyEndpoints) { throw "Chrono Service '$ReleaseName-placement-webhook' has no ready endpoints; refusing to point kube-scheduler at an unavailable extender." }
    Write-Host "PASS: Chrono Service ClusterIP $serviceIP`:$servicePort; ready endpoint(s): $readyEndpoints"
    $backup = "$bundleConfig.pre-final-activation.bak"
    if (-not (Test-Path $backup)) { Copy-Item $bundleConfig $backup }
    Write-FinalSchedulerConfig -Path $bundleConfig -ServiceIP $serviceIP -ServicePort $servicePort

    # Keep checked-in scheduler config sources aligned with the bundle.
    foreach ($relative in @('scheduler\kube-scheduler-config.yaml','offline\config\kube-scheduler-config.yaml')) {
        $target = Join-Path $RepoRoot $relative
        if (Test-Path $target) { Copy-Item $bundleConfig $target -Force }
    }

    Write-Host '[3/6] Refresh and verify all offline bundle checksums.'
    Update-BundleIntegrity $bundle
    $verify = Join-Path $bundle 'scripts\verify-bundle.ps1'
    & $verify -BundlePath $bundle
    if ($LASTEXITCODE -ne 0) { throw 'Offline bundle verification failed.' }

    Write-Host '[4/6] Preserve the healthy live Chrono deployment; verify corrected runtime configuration.'
    # The live Deployment was already repaired with kubectl set env. Helm 4 server-side
    # apply now reports field ownership conflict with manager "kubectl-set". Do not
    # force ownership or replace a healthy pod just to reconcile an unchanged value.
    $liveEnvBefore = (Invoke-Checked $kubectl @('--context',$Context,'-n',$Namespace,'get','deployment','chrono-placement-webhook','-o','jsonpath={.spec.template.spec.containers[0].env[?(@.name=="CHRONO_MAX_REQUEST_BYTES")].value}')).StdOut.Trim()
    if ($liveEnvBefore -ne '1048576') { throw "Live deployment has CHRONO_MAX_REQUEST_BYTES='$liveEnvBefore'; expected 1048576. Refusing to proceed." }
    $null = Invoke-Checked $kubectl @('--context',$Context,'-n',$Namespace,'rollout','status','deployment/chrono-placement-webhook','--timeout=120s')
    Write-Host 'PASS: Existing Chrono Deployment is Ready with CHRONO_MAX_REQUEST_BYTES=1048576. Helm chart archive is permanently corrected; no live Helm replacement required.'

    Write-Host '[5/6] Restart scheduler and verify cluster readiness.'
    $pod = "kube-scheduler-${ClusterName}-control-plane"
    Restart-Scheduler -DockerExe $docker -KubectlExe $kubectl -PodName $pod
    $null = Invoke-Checked $kubectl @('--context',$Context,'wait','--for=condition=Ready','nodes','--all','--timeout=180s')
    $null = Invoke-Checked $kubectl @('--context',$Context,'-n',$Namespace,'rollout','status','deployment/chrono-placement-webhook','--timeout=120s')
    $liveEnv = (Invoke-Checked $kubectl @('--context',$Context,'-n',$Namespace,'get','deployment','chrono-placement-webhook','-o','jsonpath={.spec.template.spec.containers[0].env[?(@.name=="CHRONO_MAX_REQUEST_BYTES")].value}')).StdOut.Trim()
    if ($liveEnv -ne '1048576') { throw "Live deployment still has unexpected CHRONO_MAX_REQUEST_BYTES='$liveEnv'." }
    Write-Host 'PASS: All nodes Ready; Chrono rollout Ready; CHRONO_MAX_REQUEST_BYTES=1048576.'

    Write-Host '[6/6] Prove real kube-scheduler -> Chrono -> synthetic GPU pod binding.'
    $integrationScripts = Join-Path $RepoRoot 'tests\integration\scripts'
    $manifests = Join-Path $RepoRoot 'tests\integration\manifests'
    foreach ($f in @((Join-Path $integrationScripts 'prepare-synthetic-gpu-capacity.ps1'),(Join-Path $integrationScripts 'assert-scheduling-result.ps1'),(Join-Path $integrationScripts 'assert-extender-invocation.ps1'),(Join-Path $manifests 'test-namespace.yaml'),(Join-Path $manifests 'gpu-workload.yaml'))) {
        if (-not (Test-Path $f)) { throw "Integration validation file missing: $f" }
    }
    & (Join-Path $integrationScripts 'prepare-synthetic-gpu-capacity.ps1') -ClusterName $ClusterName
    if ($LASTEXITCODE -ne 0) { throw 'Synthetic GPU capacity preparation failed.' }
    & $kubectl --context $Context apply -f (Join-Path $manifests 'test-namespace.yaml')
    if ($LASTEXITCODE -ne 0) { throw 'Could not create chrono-test namespace.' }
    & $kubectl --context $Context delete pod chrono-gpu-smoke-pod -n chrono-test --ignore-not-found=true | Out-Null
    & $kubectl --context $Context apply -f (Join-Path $manifests 'gpu-workload.yaml')
    if ($LASTEXITCODE -ne 0) { throw 'Could not submit synthetic GPU test pod.' }
    & (Join-Path $integrationScripts 'assert-scheduling-result.ps1') -Namespace 'chrono-test' -PodName 'chrono-gpu-smoke-pod' -ExpectedNode "${ClusterName}-worker" -TimeoutSeconds 90
    if ($LASTEXITCODE -ne 0) { throw 'GPU pod did not bind to the expected synthetic GPU node.' }
    & (Join-Path $integrationScripts 'assert-extender-invocation.ps1') -Namespace $Namespace
    if ($LASTEXITCODE -ne 0) { throw 'Chrono /filter and /prioritize invocation evidence was not found.' }

    Write-Host ''
    Write-Host 'PASS: Final scheduler config active; Helm integer defect fixed; offline bundle verified; existing Chrono Deployment Ready; synthetic GPU pod bound; Chrono /filter and /prioritize confirmed.'
    Write-Host 'SCOPE: This proves scheduler placement and pod binding only, not physical NVIDIA GPU execution or CUDA workload operation.'
    Write-Host "Backup: $backup"
    exit 0
}
catch {
    Write-Error "CHRONO FINAL ACTIVATION FAILED: $_"
    exit 1
}
