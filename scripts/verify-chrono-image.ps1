<#
.SYNOPSIS
    Verifies a locally built Chrono container image (non-root user, probes, filter, prioritize).
#>

[CmdletBinding()]
param(
    [string]$ImageRepository = "chrono/placement-webhook",
    [string]$ImageTag = "1.0.0"
)

$ErrorActionPreference = "Stop"

$ImageRef = "${ImageRepository}:${ImageTag}"
$ContainerId = $null

function Get-EphemeralPort {
    $Listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    try {
        $Listener.Start()
        return ([System.Net.IPEndPoint]$Listener.LocalEndpoint).Port
    }
    finally {
        $Listener.Stop()
    }
}

try {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        throw "Docker CLI is not installed or not on PATH."
    }

    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & docker image inspect $ImageRef 2>$null | Out-Null
        $InspectRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($InspectRc -ne 0) {
        throw "Local image $ImageRef not found. Run scripts/build-chrono-image.ps1 first."
    }

    $ConfiguredUser = (& docker image inspect $ImageRef --format "{{.Config.User}}").Trim()
    if ($ConfiguredUser -ne "10001:10001") {
        throw "Expected non-root user 10001:10001, got '$ConfiguredUser'."
    }

    $HostPort = Get-EphemeralPort
    $BaseUrl = "http://127.0.0.1:$HostPort"

    Write-Host "[1/3] Starting disposable container from $ImageRef on $BaseUrl..."
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $ContainerId = (& docker run -d --rm -p "127.0.0.1:${HostPort}:8888" --read-only $ImageRef)
        $RunRc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($RunRc -ne 0 -or [string]::IsNullOrWhiteSpace($ContainerId)) {
        throw "Failed to start container from $ImageRef."
    }
    $ContainerId = $ContainerId.Trim()

    $RunningUid = (& docker exec $ContainerId id -u).Trim()
    if ($RunningUid -ne "10001") {
        throw "Expected runtime UID 10001, got '$RunningUid'."
    }

    Write-Host "[2/3] Waiting for /healthz and /readyz..."
    $Deadline = (Get-Date).AddSeconds(15)
    $Ready = $false
    while ((Get-Date) -lt $Deadline) {
        try {
            $Health = Invoke-RestMethod -Method Get -Uri "$BaseUrl/healthz" -TimeoutSec 2
            $ReadyResp = Invoke-RestMethod -Method Get -Uri "$BaseUrl/readyz" -TimeoutSec 2
            if ($Health.status -eq "ok" -and $ReadyResp.status -eq "ready") {
                $Ready = $true
                break
            }
        }
        catch {
            Start-Sleep -Milliseconds 250
        }
    }
    if (-not $Ready) {
        $Logs = & docker logs $ContainerId 2>&1
        throw "Container failed health/readiness probes. Logs: $Logs"
    }

    Write-Host "[3/3] Testing /filter and /prioritize inside container..."
    $Payload = @{
        Pod = @{
            metadata = @{ name = "container-smoke"; namespace = "default" }
            spec = @{
                containers = @(
                    @{
                        name = "worker"
                        resources = @{ requests = @{ "nvidia.com/gpu" = "1" } }
                    }
                )
            }
        }
        Nodes = @{
            items = @(
                @{ metadata = @{ name = "gpu-1" }; status = @{ allocatable = @{ "nvidia.com/gpu" = "1" } } },
                @{ metadata = @{ name = "gpu-4" }; status = @{ allocatable = @{ "nvidia.com/gpu" = "4" } } },
                @{ metadata = @{ name = "cpu-0" }; status = @{ allocatable = @{ cpu = "8" } } }
            )
        }
    } | ConvertTo-Json -Depth 10

    $FilterResp = Invoke-RestMethod -Method Post -Uri "$BaseUrl/filter" -ContentType "application/json" -Body $Payload
    if (($FilterResp.NodeNames -join ",") -ne "gpu-1,gpu-4" -or -not $FilterResp.FailedNodes."cpu-0") {
        throw "Unexpected /filter output: $($FilterResp | ConvertTo-Json -Compress)"
    }

    $PrioritizeResp = Invoke-RestMethod -Method Post -Uri "$BaseUrl/prioritize" -ContentType "application/json" -Body $Payload
    $ByHost = @{}
    foreach ($Entry in $PrioritizeResp) {
        if ($Entry.Score -lt 0 -or $Entry.Score -gt 10) {
            throw "Score out of range for $($Entry.Host): $($Entry.Score)"
        }
        $ByHost[$Entry.Host] = [int]$Entry.Score
    }
    if ($ByHost["gpu-1"] -le $ByHost["gpu-4"]) {
        throw "Expected gpu-1 to score higher than gpu-4."
    }

    Write-Host "PASS: Container image $ImageRef verified (non-root UID $RunningUid, probes, /filter, /prioritize)."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
finally {
    if (-not [string]::IsNullOrWhiteSpace($ContainerId)) {
        $PrevEAP = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            & docker stop -t 5 $ContainerId 2>$null | Out-Null
        }
        finally {
            $ErrorActionPreference = $PrevEAP
        }
    }
}
