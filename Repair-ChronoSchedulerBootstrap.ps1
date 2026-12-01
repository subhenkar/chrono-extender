<#
.SYNOPSIS
  Recovers the kind scheduler bootstrap deadlock and activates Chrono without rebuilding the image or cluster.
.DESCRIPTION
  Updates the Windows-host scheduler config that Docker bind-mounts read-only into the kind node.
  Restarts kube-scheduler through containerd (crictl), not by trying to write into the read-only mount.
#>
[CmdletBinding()]
param(
    [string]$BundlePath = (Join-Path $PSScriptRoot 'dist\chrono-1.0.0'),
    [string]$ClusterName = 'chrono-part3',
    [string]$Namespace = 'chrono-system',
    [string]$ReleaseName = 'chrono',
    [int]$RegistryPort = 5001
)

$ErrorActionPreference = 'Stop'
$RepoRoot = $PSScriptRoot
$Context = "kind-$ClusterName"

function Invoke-Captured {
    param(
        [Parameter(Mandatory=$true)][string]$FilePath,
        [Parameter(Mandatory=$true)][string[]]$Arguments,
        [switch]$AllowFailure
    )
    $outFile = [IO.Path]::GetTempFileName()
    $errFile = [IO.Path]::GetTempFileName()
    try {
        $quoted = ($Arguments | ForEach-Object { '"' + ([string]$_).Replace('"','\"') + '"' }) -join ' '
        $proc = Start-Process -FilePath $FilePath -ArgumentList $quoted -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        $stdout = if (Test-Path $outFile) { Get-Content $outFile -Raw } else { '' }
        $stderr = if (Test-Path $errFile) { Get-Content $errFile -Raw } else { '' }
        if (-not $AllowFailure -and $proc.ExitCode -ne 0) {
            throw "$([IO.Path]::GetFileName($FilePath)) $($Arguments -join ' ') failed (exit $($proc.ExitCode)).`n$stderr`n$stdout"
        }
        return [pscustomobject]@{ ExitCode=$proc.ExitCode; StdOut=$stdout; StdErr=$stderr }
    }
    finally {
        Remove-Item $outFile,$errFile -Force -ErrorAction SilentlyContinue
    }
}

function Update-BundleIntegrity {
    param([Parameter(Mandatory=$true)][string]$Root)
    $manifestPath = Join-Path $Root 'bundle-manifest.json'
    $sumsPath = Join-Path $Root 'SHA256SUMS'
    $manifest = Get-Content -Path $manifestPath -Raw | ConvertFrom-Json
    $relative = 'config/kube-scheduler-config.yaml'
    $entry = @($manifest.files | Where-Object { $_.path.Replace('\','/') -eq $relative }) | Select-Object -First 1
    if (-not $entry) { throw "Bundle manifest does not contain $relative" }
    $configPath = Join-Path $Root 'config\kube-scheduler-config.yaml'
    $entry.size_bytes = (Get-Item $configPath).Length
    $entry.sha256 = (Get-FileHash -Path $configPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $json = $manifest | ConvertTo-Json -Depth 30
    [IO.File]::WriteAllText($manifestPath, $json, (New-Object System.Text.UTF8Encoding($false)))
    $lines = @()
    foreach ($item in $manifest.files) {
        $rel = $item.path.Replace('\','/')
        $lines += "$($item.sha256)  $rel"
    }
    $manifestHash = (Get-FileHash -Path $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $lines += "$manifestHash  bundle-manifest.json"
    [IO.File]::WriteAllLines($sumsPath, [string[]]($lines | Sort-Object), (New-Object System.Text.UTF8Encoding($false)))
}

function Write-SchedulerConfig {
    param([Parameter(Mandatory=$true)][string]$Path, [ValidateSet('Bootstrap','Final')][string]$Mode)
    $yaml = @'
apiVersion: kubescheduler.config.k8s.io/v1
kind: KubeSchedulerConfiguration
clientConnection:
  kubeconfig: /etc/kubernetes/scheduler.conf
profiles:
  - schedulerName: "default-scheduler"
'@
    if ($Mode -eq 'Final') {
        $yaml += @'
  - schedulerName: "gpu-scheduler"
extenders:
  - urlPrefix: "http://chrono-placement-webhook.chrono-system.svc:8888"
    filterVerb: filter
    prioritizeVerb: prioritize
    weight: 5
    httpTimeout: 5s
    nodeCacheCapable: false
    ignorable: false
    managedResources:
      - name: "nvidia.com/gpu"
        ignoredByScheduler: false
'@
    }
    [IO.File]::WriteAllText($Path, ($yaml.Trim() + "`n"), (New-Object System.Text.UTF8Encoding($false)))
}

function Assert-ConfigBindMount {
    param([string]$DockerPath, [string]$ConfigPath)
    $raw = Invoke-Captured -FilePath $DockerPath -Arguments @('inspect','--format','{{json .Mounts}}',"${ClusterName}-control-plane")
    $mounts = $raw.StdOut.Trim() | ConvertFrom-Json
    $target = '/etc/kubernetes/chrono-scheduler-config.yaml'
    $mount = @($mounts | Where-Object { $_.Destination -eq $target }) | Select-Object -First 1
    if (-not $mount) { throw "Expected Docker bind mount at $target was not found." }
    $expected = [IO.Path]::GetFullPath($ConfigPath).Replace('\','/').ToLowerInvariant()
    $actual = ([string]$mount.Source).Replace('\','/').ToLowerInvariant()
    if ($actual -ne $expected) { throw "Mounted config source mismatch. Docker=$actual; expected=$expected" }
    if ($mount.RW -ne $false) { throw "Expected the scheduler config mount to be read-only inside the kind node; observed RW=$($mount.RW)." }
    Write-Host "PASS: Editing the Windows source file updates the mounted scheduler config: $ConfigPath"
}

function Restart-Scheduler {
    param([string]$DockerPath, [string]$KubectlPath, [string]$PodName)
    $node = "${ClusterName}-control-plane"
    $before = Invoke-Captured -FilePath $KubectlPath -Arguments @('--context',$Context,'get','pod',$PodName,'-n','kube-system','-o','jsonpath={.status.containerStatuses[0].containerID}')
    $oldId = $before.StdOut.Trim()
    if (-not $oldId) { throw "Cannot determine current scheduler container ID for $PodName." }

    $list = Invoke-Captured -FilePath $DockerPath -Arguments @('exec',$node,'crictl','ps','--name','kube-scheduler','-q')
    $containerId = ($list.StdOut -split '\s+' | Where-Object { $_ } | Select-Object -First 1)
    if (-not $containerId) { throw 'Could not find the running kube-scheduler container using crictl.' }

    Write-Host "Restarting kube-scheduler container $containerId so it reads the updated host-mounted file..."
    $null = Invoke-Captured -FilePath $DockerPath -Arguments @('exec',$node,'crictl','stop',$containerId)

    $deadline = (Get-Date).AddSeconds(120)
    do {
        Start-Sleep -Seconds 3
        $state = Invoke-Captured -FilePath $KubectlPath -Arguments @('--context',$Context,'get','pod',$PodName,'-n','kube-system','-o','jsonpath={.status.containerStatuses[0].containerID}|{.status.containerStatuses[0].ready}') -AllowFailure
        $parts = $state.StdOut.Trim() -split '\|'
        if ($parts.Count -ge 2 -and $parts[0] -and $parts[0] -ne $oldId -and $parts[1] -eq 'true') {
            Write-Host "PASS: kube-scheduler restarted and is Ready ($($parts[0]))."
            return
        }
    } while ((Get-Date) -lt $deadline)
    throw "kube-scheduler did not become Ready with a new container ID within 120 seconds. Inspect: kubectl --context $Context logs -n kube-system $PodName"
}

try {
    Set-Location $RepoRoot
    $loader = Join-Path $RepoRoot 'Load-ChronoEnvironment.ps1'
    if (Test-Path $loader) { . $loader }
    $resolvedBundle = (Resolve-Path $BundlePath).Path
    $configPath = Join-Path $resolvedBundle 'config\kube-scheduler-config.yaml'
    $deployScript = Join-Path $resolvedBundle 'scripts\deploy-chrono-offline.ps1'
    $verifyScript = Join-Path $resolvedBundle 'scripts\verify-bundle.ps1'
    foreach ($required in @($configPath,$deployScript,$verifyScript,(Join-Path $resolvedBundle 'bundle-manifest.json'),(Join-Path $resolvedBundle 'SHA256SUMS'))) {
        if (-not (Test-Path $required)) { throw "Required offline bundle file missing: $required" }
    }

    foreach ($tool in @('kubectl','docker','helm')) {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "$tool is not available in this PowerShell session." }
    }
    $kubectl = (Get-Command kubectl).Source
    $docker = (Get-Command docker).Source

    $current = Invoke-Captured -FilePath $kubectl -Arguments @('config','current-context')
    if ($current.StdOut.Trim() -ne $Context) { throw "Current kubectl context is '$($current.StdOut.Trim())'; expected '$Context'. Refusing to modify another cluster." }
    $nodeCheck = Invoke-Captured -FilePath $docker -Arguments @('inspect','-f','{{.State.Running}}',"${ClusterName}-control-plane")
    if ($nodeCheck.StdOut.Trim() -ne 'true') { throw "kind control-plane container '${ClusterName}-control-plane' is not running." }
    Assert-ConfigBindMount -DockerPath $docker -ConfigPath $configPath

    $backupPath = "$configPath.pre-bootstrap.bak"
    if (-not (Test-Path $backupPath)) { Copy-Item -Path $configPath -Destination $backupPath }

    $schedulerPod = "kube-scheduler-${ClusterName}-control-plane"

    Write-Host '[1/5] Restore default-scheduler profile only, allowing Kubernetes system pods to schedule.'
    Write-SchedulerConfig -Path $configPath -Mode Bootstrap
    Update-BundleIntegrity -Root $resolvedBundle
    & $verifyScript -BundlePath $resolvedBundle
    if ($LASTEXITCODE -ne 0) { throw 'Bundle verification failed after bootstrap configuration update.' }
    Restart-Scheduler -DockerPath $docker -KubectlPath $kubectl -PodName $schedulerPod

    Write-Host '[2/5] Wait for Kubernetes nodes and system pods.'
    $null = Invoke-Captured -FilePath $kubectl -Arguments @('--context',$Context,'wait','--for=condition=Ready','nodes','--all','--timeout=240s')
    $null = Invoke-Captured -FilePath $kubectl -Arguments @('--context',$Context,'wait','--for=condition=Ready','pods','--all','-n','kube-system','--timeout=240s')

    Write-Host '[3/5] Deploy Chrono from the existing offline bundle; no image rebuild or cluster recreation.'
    & $deployScript -BundlePath $resolvedBundle -Namespace $Namespace -ReleaseName $ReleaseName -RegistryPort $RegistryPort
    if ($LASTEXITCODE -ne 0) { throw 'Chrono offline deployment failed. Bootstrap scheduler config remains active so Kubernetes can continue scheduling.' }

    Write-Host '[4/5] Activate default-scheduler and gpu-scheduler profiles with the Chrono extender.'
    Write-SchedulerConfig -Path $configPath -Mode Final
    Update-BundleIntegrity -Root $resolvedBundle
    & $verifyScript -BundlePath $resolvedBundle
    if ($LASTEXITCODE -ne 0) { throw 'Final bundle verification failed.' }
    Restart-Scheduler -DockerPath $docker -KubectlPath $kubectl -PodName $schedulerPod

    Write-Host '[5/5] Verify final cluster readiness and scheduler configuration.'
    $null = Invoke-Captured -FilePath $kubectl -Arguments @('--context',$Context,'wait','--for=condition=Ready','nodes','--all','--timeout=180s')
    $pods = Invoke-Captured -FilePath $kubectl -Arguments @('--context',$Context,'get','pods','-n','kube-system','-o','wide')
    Write-Host $pods.StdOut
    $finalText = Get-Content -Path $configPath -Raw
    if ($finalText -notmatch 'schedulerName:\s*"default-scheduler"' -or $finalText -notmatch 'schedulerName:\s*"gpu-scheduler"' -or $finalText -notmatch 'urlPrefix:\s*"http://chrono-placement-webhook\.chrono-system\.svc:8888"') {
        throw 'Final scheduler config content validation failed.'
    }
    Write-Host 'PASS: Kubernetes bootstrap recovered; Chrono deployed offline; both scheduler profiles activated.'
    Write-Host 'NOTE: Kube-scheduler extenders are global to this scheduler configuration, so both profiles invoke Chrono. Non-GPU pods must be passed through by Chrono.'
    Write-Host "Backup of pre-repair scheduler config: $backupPath"
    exit 0
}
catch {
    Write-Error "CHRONO SCHEDULER BOOTSTRAP REPAIR FAILED: $_"
    exit 1
}
