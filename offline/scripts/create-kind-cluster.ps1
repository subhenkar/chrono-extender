<#
.SYNOPSIS
    Creates or validates the local kind cluster with Chrono kube-scheduler configuration and local registry wiring.
#>

[CmdletBinding()]
param(
    [string]$BundlePath = (Split-Path -Parent $PSScriptRoot),
    [string]$ClusterName = "chrono-part3",
    [string]$RegistryName = "chrono-registry",
    [int]$RegistryPort = 5001
)

$ErrorActionPreference = "Stop"

try {
    $ResolvedRoot = (Resolve-Path $BundlePath).Path
    $KindConfigSrc = Join-Path $ResolvedRoot "config\kind-config.yaml"
    $SchedulerCfgSrc = Join-Path $ResolvedRoot "config\kube-scheduler-config.yaml"

    if (-not (Get-Command kind -ErrorAction SilentlyContinue)) { throw "kind CLI is not installed or not on PATH." }
    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { throw "kubectl CLI is not installed or not on PATH." }

    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $ExistingClusters = & kind get clusters 2>$null
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }

    if ($ExistingClusters -contains $ClusterName) {
        Write-Host "Reusing existing kind cluster '$ClusterName'..."
    }
    else {
        $TempConfig = [System.IO.Path]::GetTempFileName()
        try {
            $HostSchedPath = $SchedulerCfgSrc.Replace("\", "/")
            $BaseYaml = Get-Content -Path $KindConfigSrc -Raw
            $PatchedYaml = $BaseYaml -replace "  - role: control-plane", @"
  - role: control-plane
    extraMounts:
      - hostPath: "$HostSchedPath"
        containerPath: /etc/kubernetes/chrono-scheduler-config.yaml
        readOnly: true
"@
            Set-Content -Path $TempConfig -Value $PatchedYaml -Encoding utf8
            Write-Host "Creating kind cluster '$ClusterName'..."
            $PrevEAP = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            try {
                & kind create cluster --name $ClusterName --config $TempConfig
                $KindRc = $LASTEXITCODE
            }
            finally {
                $ErrorActionPreference = $PrevEAP
            }
            if ($KindRc -ne 0) { throw "kind create cluster failed." }
        }
        finally {
            if (Test-Path $TempConfig) { Remove-Item $TempConfig -Force -ErrorAction SilentlyContinue }
        }
    }

    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $RegNetworks = & docker inspect -f "{{json .NetworkSettings.Networks}}" $RegistryName 2>$null
        if ($LASTEXITCODE -eq 0 -and ($RegNetworks -notmatch '"kind"')) {
            & docker network connect kind $RegistryName | Out-Null
        }

        $Nodes = & kind get nodes --name $ClusterName
        foreach ($Node in $Nodes) {
            $HostsDir = "/etc/containerd/certs.d/localhost:${RegistryPort}"
            & docker exec $Node mkdir -p $HostsDir
            $HostsToml = "server = `"http://${RegistryName}:5000`"`n[host.`"http://${RegistryName}:5000`"]`n  capabilities = [`"pull`", `"resolve`"]`n"
            $HostsToml | & docker exec -i $Node tee "$HostsDir/hosts.toml" | Out-Null
        }

        & kubectl config use-context "kind-$ClusterName" | Out-Null
        $CtxRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($CtxRc -ne 0) { throw "Failed to switch kubectl context to kind-$ClusterName." }

    Write-Host "Waiting for nodes and kube-scheduler to be ready..."
    & kubectl wait --for=condition=Ready nodes --all --timeout=120s
    if ($LASTEXITCODE -ne 0) { throw "kind nodes did not become Ready." }

    $SchedArgs = & kubectl get pod "kube-scheduler-${ClusterName}-control-plane" -n kube-system -o jsonpath="{.spec.containers[0].command}"
    if ($SchedArgs -notmatch "--config=/etc/kubernetes/chrono-scheduler-config.yaml") {
        throw "kube-scheduler is not running with --config=/etc/kubernetes/chrono-scheduler-config.yaml: $SchedArgs"
    }

    Write-Host "PASS: kind cluster '$ClusterName' is ready with Chrono kube-scheduler configuration."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
