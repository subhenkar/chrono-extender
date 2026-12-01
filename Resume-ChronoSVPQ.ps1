<#
.SYNOPSIS
    Resumes Chrono SVPQ from an already-built offline bundle without rebuilding the image or rerunning the full pipeline.
.DESCRIPTION
    Verifies the existing bundle, ensures the bundled image is available in the local registry,
    creates or validates the kind cluster, configures registry access, and deploys Chrono.
#>
[CmdletBinding()]
param(
    [string]$BundlePath = (Join-Path $PSScriptRoot "dist\chrono-1.0.0"),
    [string]$ClusterName = "chrono-part3",
    [string]$RegistryName = "chrono-registry",
    [int]$RegistryPort = 5001
)

$ErrorActionPreference = "Stop"
$RepoRoot = $PSScriptRoot
$TempFiles = New-Object System.Collections.Generic.List[string]

function Invoke-CapturedProcess {
    param(
        [Parameter(Mandatory=$true)][string]$FilePath,
        [Parameter(Mandatory=$true)][string[]]$ArgumentList,
        [switch]$AllowNonZero
    )
    $stdout = [System.IO.Path]::GetTempFileName()
    $stderr = [System.IO.Path]::GetTempFileName()
    $TempFiles.Add($stdout)
    $TempFiles.Add($stderr)
    $quotedArguments = ($ArgumentList | ForEach-Object {
        '"' + ([string]$_).Replace('"','\\"') + '"'
    }) -join ' '
    $p = Start-Process -FilePath $FilePath -ArgumentList $quotedArguments -NoNewWindow -Wait -PassThru `
        -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    $outText = if (Test-Path $stdout) { Get-Content $stdout -Raw } else { "" }
    $errText = if (Test-Path $stderr) { Get-Content $stderr -Raw } else { "" }
    if (-not $AllowNonZero -and $p.ExitCode -ne 0) {
        throw "$([System.IO.Path]::GetFileName($FilePath)) $($ArgumentList -join ' ') failed (exit $($p.ExitCode)).`n$errText`n$outText"
    }
    return [pscustomobject]@{ ExitCode=$p.ExitCode; StdOut=$outText; StdErr=$errText }
}

try {
    Set-Location $RepoRoot

function Update-ChronoSchedulerConfig {
    param([Parameter(Mandatory=$true)][string]$Path)

    $requiredLine = "clientConnection:"
    $kubeconfigLine = "  kubeconfig: /etc/kubernetes/scheduler.conf"
    $content = Get-Content -Path $Path -Raw
    if ($content -match '(?m)^\s*clientConnection\s*:') {
        if ($content -notmatch '(?m)^\s*kubeconfig\s*:\s*/etc/kubernetes/scheduler\.conf\s*$') {
            throw "Scheduler config already has clientConnection but does not point to /etc/kubernetes/scheduler.conf: $Path"
        }
    }
    else {
        $content = $content -replace '(?m)^(kind:\s*KubeSchedulerConfiguration\s*)$', "`$1`r`n$requiredLine`r`n$kubeconfigLine"
        if ($content -notmatch '(?m)^clientConnection:') {
            throw "Could not insert clientConnection into scheduler config: $Path"
        }
        Set-Content -Path $Path -Value $content -Encoding utf8
    }
}

function Repair-BundleIntegrity {
    param([Parameter(Mandatory=$true)][string]$Root)

    $manifestPath = Join-Path $Root "bundle-manifest.json"
    $sumsPath = Join-Path $Root "SHA256SUMS"
    $manifest = Get-Content -Path $manifestPath -Raw | ConvertFrom-Json
    $targetRel = "config/kube-scheduler-config.yaml"
    $entry = @($manifest.files | Where-Object { $_.path.Replace("\","/") -eq $targetRel }) | Select-Object -First 1
    if (-not $entry) { throw "Bundle manifest does not list $targetRel." }

    $targetPath = Join-Path $Root "config\kube-scheduler-config.yaml"
    $entry.size_bytes = (Get-Item $targetPath).Length
    $entry.sha256 = (Get-FileHash -Path $targetPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $manifest | ConvertTo-Json -Depth 20 | Set-Content -Path $manifestPath -Encoding utf8

    $sumLines = @()
    foreach ($fileEntry in $manifest.files) {
        $rel = $fileEntry.path.Replace("\","/")
        $sumLines += "$($fileEntry.sha256)  $rel"
    }
    $manifestHash = (Get-FileHash -Path $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $sumLines += "$manifestHash  bundle-manifest.json"
    $sumLines | Sort-Object | Set-Content -Path $sumsPath -Encoding utf8
}

    $envLoader = Join-Path $RepoRoot "Load-ChronoEnvironment.ps1"
    if (Test-Path $envLoader) {
        . $envLoader
    }
    $Bundle = (Resolve-Path $BundlePath).Path

    # Kubernetes v1.34 requires the scheduler clientConnection kubeconfig
    # when using KubeSchedulerConfiguration via --config.
    $bundleSchedulerConfig = Join-Path $Bundle "config\kube-scheduler-config.yaml"
    if (-not (Test-Path $bundleSchedulerConfig)) { throw "Missing scheduler config in bundle: $bundleSchedulerConfig" }
    Update-ChronoSchedulerConfig -Path $bundleSchedulerConfig
    $repoSchedulerConfigs = @(
        (Join-Path $RepoRoot "offline\config\kube-scheduler-config.yaml"),
        (Join-Path $RepoRoot "scheduler\kube-scheduler-config.yaml")
    )
    foreach ($repoConfig in $repoSchedulerConfigs) {
        if (Test-Path $repoConfig) { Update-ChronoSchedulerConfig -Path $repoConfig }
    }
    Repair-BundleIntegrity -Root $Bundle
    Write-Host "PASS: Scheduler client connection configured and offline bundle checksums refreshed."
    $BundleScripts = Join-Path $Bundle "scripts"
    foreach ($required in @("verify-bundle.ps1","load-image.ps1","deploy-chrono-offline.ps1")) {
        if (-not (Test-Path (Join-Path $BundleScripts $required))) {
            throw "Required offline bundle script is missing: $required"
        }
    }
    foreach ($tool in @("kind","kubectl","docker","helm")) {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
            throw "$tool is not available in this PowerShell session. Load the Chrono environment first."
        }
    }

    Write-Host "=== Chrono SVPQ resume: existing bundle ==="
    & (Join-Path $BundleScripts "verify-bundle.ps1") -BundlePath $Bundle
    if ($LASTEXITCODE -ne 0) { throw "Offline bundle verification failed." }

    Write-Host "=== Ensure local registry and image ==="
    & (Join-Path $BundleScripts "load-image.ps1") -BundlePath $Bundle -RegistryName $RegistryName -RegistryPort $RegistryPort
    if ($LASTEXITCODE -ne 0) { throw "Local registry/image import failed." }

    Write-Host "=== Detect or create kind cluster ==="
    $kindExe = (Get-Command kind).Source
    $clusterList = Invoke-CapturedProcess -FilePath $kindExe -ArgumentList @("get","clusters") -AllowNonZero
    $clusterNames = @($clusterList.StdOut -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($clusterList.ExitCode -ne 0) {
        $diagnostic = ($clusterList.StdErr + "`n" + $clusterList.StdOut)
        if ($diagnostic -notmatch "No kind clusters found") {
            throw "Unable to query kind clusters (exit $($clusterList.ExitCode)).`n$diagnostic"
        }
        $clusterNames = @()
    }

    $kindConfig = Join-Path $Bundle "config\kind-config.yaml"
    $schedulerConfig = Join-Path $Bundle "config\kube-scheduler-config.yaml"
    foreach ($file in @($kindConfig,$schedulerConfig)) {
        if (-not (Test-Path $file)) { throw "Bundle configuration file missing: $file" }
    }

    if ($clusterNames -contains $ClusterName) {
        Write-Host "Found existing kind cluster '$ClusterName'; validating it."
    }
    else {
        $tempConfig = [System.IO.Path]::GetTempFileName()
        $TempFiles.Add($tempConfig)
        $hostSchedulerPath = $schedulerConfig.Replace("\","/")
        $baseYaml = Get-Content -Path $kindConfig -Raw
        if ($baseYaml -match "(?m)^\s*extraMounts:") {
            throw "The bundle kind config already contains extraMounts; refusing to inject a duplicate host mount."
        }
        $mountBlock = @"
  - role: control-plane
    extraMounts:
      - hostPath: "$hostSchedulerPath"
        containerPath: /etc/kubernetes/chrono-scheduler-config.yaml
        readOnly: true
"@
        $patchedYaml = $baseYaml -replace "(?m)^  - role: control-plane\s*$", $mountBlock.TrimEnd()
        if ($patchedYaml -eq $baseYaml) { throw "Could not locate the control-plane node in kind-config.yaml." }
        Set-Content -Path $tempConfig -Value $patchedYaml -Encoding utf8
        Write-Host "Creating kind cluster '$ClusterName'..."
        $create = Invoke-CapturedProcess -FilePath $kindExe -ArgumentList @("create","cluster","--name",$ClusterName,"--config",$tempConfig)
        Write-Host $create.StdOut
        if ($create.StdErr) { Write-Host $create.StdErr }
    }

    Write-Host "=== Configure local registry access ==="
    $registryState = Invoke-CapturedProcess -FilePath (Get-Command docker).Source -ArgumentList @("inspect","-f","{{.State.Running}}",$RegistryName) -AllowNonZero
    if ($registryState.ExitCode -ne 0 -or $registryState.StdOut.Trim() -ne "true") {
        throw "Local registry '$RegistryName' is not running after image import."
    }
    $networkState = Invoke-CapturedProcess -FilePath (Get-Command docker).Source -ArgumentList @("inspect","-f","{{json .NetworkSettings.Networks}}",$RegistryName)
    if ($networkState.StdOut -notmatch '"kind"') {
        $null = Invoke-CapturedProcess -FilePath (Get-Command docker).Source -ArgumentList @("network","connect","kind",$RegistryName) -AllowNonZero
        $checkNetwork = Invoke-CapturedProcess -FilePath (Get-Command docker).Source -ArgumentList @("inspect","-f","{{json .NetworkSettings.Networks}}",$RegistryName)
        if ($checkNetwork.StdOut -notmatch '"kind"') { throw "Could not connect registry '$RegistryName' to the kind network." }
    }

    $nodesResult = Invoke-CapturedProcess -FilePath $kindExe -ArgumentList @("get","nodes","--name",$ClusterName)
    $nodes = @($nodesResult.StdOut -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($nodes.Count -lt 1) { throw "kind cluster '$ClusterName' exists but returned no nodes." }

    foreach ($node in $nodes) {
        $hostsDir = "/etc/containerd/certs.d/localhost:$RegistryPort"
        $null = Invoke-CapturedProcess -FilePath (Get-Command docker).Source -ArgumentList @("exec",$node,"mkdir","-p",$hostsDir)
        $hostsToml = "server = `"http://${RegistryName}:5000`"`n[host.`"http://${RegistryName}:5000`"]`n  capabilities = [`"pull`", `"resolve`"]`n"
        $hostsFile = [System.IO.Path]::GetTempFileName()
        $TempFiles.Add($hostsFile)
        Set-Content -Path $hostsFile -Value $hostsToml -Encoding ascii
        # Copy the prepared hosts.toml directly into the node; no interactive stdin is required.
        $null = Invoke-CapturedProcess -FilePath (Get-Command docker).Source -ArgumentList @("cp",$hostsFile,"${node}:$hostsDir/hosts.toml")
    }

    Write-Host "=== Validate Kubernetes and scheduler configuration ==="
    $kubectlExe = (Get-Command kubectl).Source
    $null = Invoke-CapturedProcess -FilePath $kubectlExe -ArgumentList @("config","use-context","kind-$ClusterName")
    $wait = Invoke-CapturedProcess -FilePath $kubectlExe -ArgumentList @("wait","--for=condition=Ready","nodes","--all","--timeout=180s")
    Write-Host $wait.StdOut
    $sched = Invoke-CapturedProcess -FilePath $kubectlExe -ArgumentList @("get","pod","kube-scheduler-${ClusterName}-control-plane","-n","kube-system","-o","jsonpath={.spec.containers[0].command}")
    if ($sched.StdOut -notmatch "--config=/etc/kubernetes/chrono-scheduler-config.yaml") {
        throw "The kube-scheduler process is not using Chrono's scheduler configuration. Actual command: $($sched.StdOut)"
    }

    Write-Host "=== Deploy Chrono from the existing offline bundle ==="
    & (Join-Path $BundleScripts "deploy-chrono-offline.ps1") -BundlePath $Bundle
    if ($LASTEXITCODE -ne 0) { throw "Chrono Helm deployment failed." }

    Write-Host "PASS: Cluster bootstrap and Chrono offline deployment completed."
    exit 0
}
catch {
    Write-Error "CHRONO SVPQ RESUME FAILED: $_"
    exit 1
}
finally {
    foreach ($file in $TempFiles) {
        if ($file -and (Test-Path $file)) { Remove-Item $file -Force -ErrorAction SilentlyContinue }
    }
}
