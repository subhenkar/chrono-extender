<#
.SYNOPSIS
    Verifies Chrono Part 1 unit tests and local HTTP extender endpoints.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot
$OriginalLocation = Get-Location

$EnvNames = @(
    "CHRONO_HOST",
    "CHRONO_PORT",
    "CHRONO_GPU_RESOURCE_NAME",
    "CHRONO_SCORING_POLICY",
    "CHRONO_MAX_REQUEST_BYTES",
    "CHRONO_LOG_LEVEL"
)
$SavedEnv = @{}
foreach ($Name in $EnvNames) {
    $SavedEnv[$Name] = [Environment]::GetEnvironmentVariable($Name, "Process")
}

$Process = $null
$StdOutLog = $null
$StdErrLog = $null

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
    Set-Location $RepoRoot

    Write-Host "[1/3] Running Chrono Part 1 unit tests..."
    $PrevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & python -m unittest discover -s tests -p "test_*.py" -v
        $TestExitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $PrevEAP
    }
    if ($TestExitCode -ne 0) {
        throw "Unit test suite failed with exit code $TestExitCode."
    }

    $Port = Get-EphemeralPort
    $BaseUrl = "http://127.0.0.1:$Port"

    [Environment]::SetEnvironmentVariable("CHRONO_HOST", "127.0.0.1", "Process")
    [Environment]::SetEnvironmentVariable("CHRONO_PORT", "$Port", "Process")
    [Environment]::SetEnvironmentVariable("CHRONO_GPU_RESOURCE_NAME", "nvidia.com/gpu", "Process")
    [Environment]::SetEnvironmentVariable("CHRONO_SCORING_POLICY", "capacity-binpack", "Process")
    [Environment]::SetEnvironmentVariable("CHRONO_MAX_REQUEST_BYTES", "1048576", "Process")
    [Environment]::SetEnvironmentVariable("CHRONO_LOG_LEVEL", "INFO", "Process")

    $StdOutLog = [System.IO.Path]::GetTempFileName()
    $StdErrLog = [System.IO.Path]::GetTempFileName()

    Write-Host "[2/3] Starting Chrono HTTP server on $BaseUrl..."
    $Process = Start-Process `
        -FilePath "python" `
        -ArgumentList @(".\app\app.py") `
        -WorkingDirectory $RepoRoot `
        -RedirectStandardOutput $StdOutLog `
        -RedirectStandardError $StdErrLog `
        -NoNewWindow `
        -PassThru

    $Deadline = (Get-Date).AddSeconds(10)
    $Ready = $false
    while ((Get-Date) -lt $Deadline) {
        if ($Process.HasExited) {
            $ErrText = Get-Content -Path $StdErrLog -Raw -ErrorAction SilentlyContinue
            throw "Chrono server exited prematurely (code $($Process.ExitCode)): $ErrText"
        }
        try {
            $Health = Invoke-RestMethod -Method Get -Uri "$BaseUrl/healthz" -TimeoutSec 2
            $ReadyResp = Invoke-RestMethod -Method Get -Uri "$BaseUrl/readyz" -TimeoutSec 2
            if ($Health.status -eq "ok" -and $ReadyResp.status -eq "ready") {
                $Ready = $true
                break
            }
        }
        catch {
            Start-Sleep -Milliseconds 200
        }
    }

    if (-not $Ready) {
        throw "Timed out waiting for /healthz and /readyz on $BaseUrl."
    }

    Write-Host "[3/3] Running local HTTP /filter and /prioritize smoke checks..."

    $EligiblePayload = @{
        Pod = @{
            metadata = @{ name = "gpu-smoke"; namespace = "default" }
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
                @{
                    metadata = @{ name = "gpu-small" }
                    status = @{ allocatable = @{ "nvidia.com/gpu" = "1" } }
                },
                @{
                    metadata = @{ name = "gpu-large" }
                    status = @{ allocatable = @{ "nvidia.com/gpu" = "4" } }
                }
            )
        }
    } | ConvertTo-Json -Depth 10

    $FilterResp1 = Invoke-RestMethod `
        -Method Post `
        -Uri "$BaseUrl/filter" `
        -ContentType "application/json" `
        -Body $EligiblePayload

    $Names1 = @()
    if ($null -ne $FilterResp1.nodes -and $null -ne $FilterResp1.nodes.items) {
        $Names1 = @($FilterResp1.nodes.items | ForEach-Object { $_.metadata.name })
    }
    elseif ($null -ne $FilterResp1.NodeNames) {
        $Names1 = @($FilterResp1.NodeNames)
    }
    if (($Names1 -join ",") -ne "gpu-small,gpu-large") {
        throw "Unexpected /filter result for eligible nodes: $($FilterResp1 | ConvertTo-Json -Compress)"
    }
    $Err1 = if ($null -ne $FilterResp1.PSObject.Properties["error"]) { $FilterResp1.error } else { $FilterResp1.Error }
    if ($Err1 -ne "") {
        throw "Unexpected Error field in /filter response: $Err1"
    }

    $RejectPayload = @{
        Pod = @{
            metadata = @{ name = "gpu-smoke-reject"; namespace = "default" }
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
                @{
                    metadata = @{ name = "gpu-small" }
                    status = @{ allocatable = @{ "nvidia.com/gpu" = "1" } }
                },
                @{
                    metadata = @{ name = "cpu-only" }
                    status = @{ allocatable = @{ cpu = "8" } }
                }
            )
        }
    } | ConvertTo-Json -Depth 10

    $FilterResp2 = Invoke-RestMethod `
        -Method Post `
        -Uri "$BaseUrl/filter" `
        -ContentType "application/json" `
        -Body $RejectPayload

    $Names2 = @()
    if ($null -ne $FilterResp2.nodes -and $null -ne $FilterResp2.nodes.items) {
        $Names2 = @($FilterResp2.nodes.items | ForEach-Object { $_.metadata.name })
    }
    elseif ($null -ne $FilterResp2.NodeNames) {
        $Names2 = @($FilterResp2.NodeNames)
    }
    if (($Names2 -join ",") -ne "gpu-small") {
        throw "Expected only gpu-small to pass /filter: $($FilterResp2 | ConvertTo-Json -Compress)"
    }
    $Failed2 = if ($null -ne $FilterResp2.PSObject.Properties["failedNodes"]) { $FilterResp2.failedNodes } else { $FilterResp2.FailedNodes }
    if (-not $Failed2."cpu-only") {
        throw "Expected cpu-only in FailedNodes: $($FilterResp2 | ConvertTo-Json -Compress)"
    }

    $PrioritizeResp = Invoke-RestMethod `
        -Method Post `
        -Uri "$BaseUrl/prioritize" `
        -ContentType "application/json" `
        -Body $EligiblePayload

    if ($PrioritizeResp.Count -ne 2) {
        throw "Expected 2 prioritize entries, got $($PrioritizeResp.Count)."
    }

    $ScoresByHost = @{}
    foreach ($Entry in $PrioritizeResp) {
        $HostName = if ($null -ne $Entry.PSObject.Properties["host"]) { $Entry.host } else { $Entry.Host }
        $ScoreVal = if ($null -ne $Entry.PSObject.Properties["score"]) { [int]$Entry.score } else { [int]$Entry.Score }
        if ($ScoreVal -lt 0 -or $ScoreVal -gt 10) {
            throw "Score out of range 0..10 for ${HostName}: $ScoreVal"
        }
        $ScoresByHost[$HostName] = $ScoreVal
    }

    if ($ScoresByHost["gpu-small"] -le $ScoresByHost["gpu-large"]) {
        throw "Expected gpu-small to score higher than gpu-large under capacity-binpack."
    }

    Write-Host "PASS: Chrono Part 1 unit tests and local HTTP smoke checks succeeded."
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
finally {
    if ($null -ne $Process -and -not $Process.HasExited) {
        Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
        $Process.WaitForExit(3000) | Out-Null
    }
    foreach ($Name in $EnvNames) {
        [Environment]::SetEnvironmentVariable($Name, $SavedEnv[$Name], "Process")
    }
    if ($null -ne $StdOutLog -and (Test-Path $StdOutLog)) {
        Remove-Item -Path $StdOutLog -Force -ErrorAction SilentlyContinue
    }
    if ($null -ne $StdErrLog -and (Test-Path $StdErrLog)) {
        Remove-Item -Path $StdErrLog -Force -ErrorAction SilentlyContinue
    }
    Set-Location $OriginalLocation
}
