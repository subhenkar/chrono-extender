[CmdletBinding()]
param(
    [string]$ExpectedContext = "kind-chrono-part3",
    [string]$OutputDirectory = ".\evidence\diagnostics"
)

$ErrorActionPreference = "Stop"

function Invoke-KubectlCapture {
    param(
        [Parameter(Mandatory = $true)][string]$Section,
        [Parameter(Mandatory = $true)][string[]]$KubectlArgs
    )

    Write-Host ""
    Write-Host ("========== {0} ==========" -f $Section) -ForegroundColor Cyan
    Write-Host ("kubectl {0}" -f ($KubectlArgs -join " ")) -ForegroundColor DarkGray

    try {
        # Invoke kubectl directly; capture stdout and stderr together for the evidence log.
        $result = & kubectl @KubectlArgs 2>&1
        $exitCode = $LASTEXITCODE

        if ($null -eq $result -or @($result).Count -eq 0) {
            Write-Host "(no output)"
            Add-Content -LiteralPath $script:LogPath -Value "(no output)"
        }
        else {
            foreach ($line in $result) {
                $text = [string]$line
                Write-Host $text
                Add-Content -LiteralPath $script:LogPath -Value $text
            }
        }

        Add-Content -LiteralPath $script:LogPath -Value ("[exit code: {0}]" -f $exitCode)
        if ($exitCode -ne 0) {
            Write-Warning ("Command returned exit code {0}: {1}" -f $exitCode, $Section)
        }
    }
    catch {
        $message = "COMMAND ERROR: " + $_.Exception.Message
        Write-Host $message -ForegroundColor Red
        Add-Content -LiteralPath $script:LogPath -Value $message
    }
}

try {
    $repoRoot = (Get-Location).Path
    $resolvedOutput = Join-Path $repoRoot $OutputDirectory
    if (-not (Test-Path -LiteralPath $resolvedOutput)) {
        New-Item -ItemType Directory -Path $resolvedOutput -Force | Out-Null
    }

    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $script:LogPath = Join-Path $resolvedOutput "chrono-scheduling-diagnostics-$stamp.log"

    "Chrono scheduling diagnostics" | Set-Content -LiteralPath $script:LogPath
    "Timestamp: $(Get-Date -Format o)" | Add-Content -LiteralPath $script:LogPath
    "Working directory: $repoRoot" | Add-Content -LiteralPath $script:LogPath

    Write-Host "Collecting Chrono scheduling diagnostics..." -ForegroundColor Cyan

    Invoke-KubectlCapture -Section "CURRENT KUBECTL CONTEXT" -KubectlArgs @("config", "current-context")

    $currentContext = (& kubectl config current-context 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) {
        throw "Unable to read the current kubectl context."
    }

    if ($currentContext -ne $ExpectedContext) {
        throw "Safety stop: current context is '$currentContext'; expected '$ExpectedContext'. Switch context explicitly before running diagnostics."
    }

    Invoke-KubectlCapture -Section "POD DETAILS" -KubectlArgs @("-n", "chrono-test", "describe", "pod", "chrono-gpu-smoke-pod")
    Invoke-KubectlCapture -Section "RECENT SCHEDULING EVENTS" -KubectlArgs @("-n", "chrono-test", "get", "events", "--sort-by=.lastTimestamp")
    Invoke-KubectlCapture -Section "SCHEDULER LOGS (LAST 10 MINUTES)" -KubectlArgs @("-n", "kube-system", "logs", "kube-scheduler-chrono-part3-control-plane", "--since=10m")
    Invoke-KubectlCapture -Section "CHRONO LOGS (LAST 10 MINUTES)" -KubectlArgs @("-n", "chrono-system", "logs", "deployment/chrono-placement-webhook", "--since=10m")
    Invoke-KubectlCapture -Section "POD YAML" -KubectlArgs @("-n", "chrono-test", "get", "pod", "chrono-gpu-smoke-pod", "-o", "yaml")
    Invoke-KubectlCapture -Section "NODE GPU CAPACITY AND LABELS" -KubectlArgs @("get", "nodes", "-o", "custom-columns=NAME:.metadata.name,READY:.status.conditions[-1].type,GPU:.status.allocatable.nvidia\.com/gpu,CLASS:.metadata.labels.chrono\.gpu-class")

    Write-Host ""
    Write-Host "Diagnostics collection complete." -ForegroundColor Green
    Write-Host "Evidence log: $script:LogPath" -ForegroundColor Green
    Write-Host "Upload that log here. No cluster resources were changed." -ForegroundColor Yellow
}
catch {
    Write-Host ""
    Write-Error $_
    if ($script:LogPath -and (Test-Path -LiteralPath $script:LogPath)) {
        Write-Host "Partial log: $script:LogPath"
    }
    exit 1
}
