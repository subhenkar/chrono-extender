[CmdletBinding()]
param(
    [string]$ClusterName = 'chrono-part3',
    [string]$Namespace = 'chrono-test',
    [string]$PodName = 'chrono-gpu-smoke-pod',
    [string]$ChronoNamespace = 'chrono-system',
    [string]$ChronoDeployment = 'chrono-placement-webhook'
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Get-Location).Path
$evidenceDir = Join-Path $repoRoot 'evidence\diagnostics'
New-Item -ItemType Directory -Force -Path $evidenceDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$outFile = Join-Path $evidenceDir "chrono-scheduler-stage-$stamp.log"
$context = "kind-$ClusterName"
$controlPlane = "$ClusterName-control-plane"

function Add-Section {
    param([string]$Title)
    Add-Content -LiteralPath $outFile -Value "`r`n========== $Title ==========`r`n"
}
function Invoke-Capture {
    param([string]$Title, [string]$Executable, [string[]]$Arguments)
    Add-Section $Title
    try {
        $result = & $Executable @Arguments 2>&1
        $exit = $LASTEXITCODE
        if ($null -ne $result) { Add-Content -LiteralPath $outFile -Value (($result | Out-String -Width 300).TrimEnd()) }
        Add-Content -LiteralPath $outFile -Value "`r`n[exit code: $exit]"
    }
    catch {
        Add-Content -LiteralPath $outFile -Value "COMMAND ERROR: $($_.Exception.Message)"
    }
}

@(
    'Chrono scheduler-stage diagnostics (READ ONLY)',
    "Timestamp: $((Get-Date).ToString('o'))",
    "Working directory: $repoRoot",
    "Expected context: $context"
) | Set-Content -LiteralPath $outFile

$kubectl = (Get-Command kubectl -ErrorAction Stop).Source
$docker = (Get-Command docker -ErrorAction Stop).Source
$current = (& $kubectl config current-context 2>&1 | Out-String).Trim()
Add-Section 'CURRENT CONTEXT'
Add-Content -LiteralPath $outFile -Value $current
if ($current -ne $context) {
    Add-Content -LiteralPath $outFile -Value "STOPPED: current context is not $context. No cluster diagnostics were run."
    Write-Host "Context mismatch. Expected '$context'; found '$current'. Log: $outFile" -ForegroundColor Red
    exit 2
}

Invoke-Capture 'LIVE SCHEDULER CONFIG (inside control-plane)' $docker @('exec', $controlPlane, 'cat', '/etc/kubernetes/chrono-scheduler-config.yaml')
Invoke-Capture 'GPU WORKER NODE DETAILS (capacity, allocatable, labels, taints)' $kubectl @('--context', $context, 'get', 'nodes', "$ClusterName-worker", "$ClusterName-worker2", '-o', 'json')
Invoke-Capture 'TEST POD DESCRIPTION AND EVENTS' $kubectl @('--context', $context, '-n', $Namespace, 'describe', 'pod', $PodName)
Invoke-Capture 'RECENT TEST NAMESPACE EVENTS' $kubectl @('--context', $context, '-n', $Namespace, 'get', 'events', '--sort-by=.metadata.creationTimestamp', '-o', 'wide')
Invoke-Capture 'CHRONO SERVICE AND ENDPOINTS' $kubectl @('--context', $context, '-n', $ChronoNamespace, 'get', 'service', $ChronoDeployment, '-o', 'wide')
Invoke-Capture 'CHRONO ENDPOINTS' $kubectl @('--context', $context, '-n', $ChronoNamespace, 'get', 'endpoints', $ChronoDeployment, '-o', 'yaml')
Invoke-Capture 'CHRONO REQUEST LOGS (last 20 minutes)' $kubectl @('--context', $context, '-n', $ChronoNamespace, 'logs', "deployment/$ChronoDeployment", '--since=20m', '--all-pods=true')
Invoke-Capture 'SCHEDULER CONTAINER ID' $docker @('exec', $controlPlane, 'crictl', 'ps', '-a', '--name', 'kube-scheduler')

# Capture scheduler logs for every matching container ID returned by crictl.
Add-Section 'SCHEDULER CONTAINER LOGS (last available container instance)'
try {
    $psOutput = & $docker exec $controlPlane crictl ps -a --name kube-scheduler 2>&1
    $psText = ($psOutput | Out-String -Width 300)
    Add-Content -LiteralPath $outFile -Value $psText.TrimEnd()
    $ids = @()
    foreach ($line in $psOutput) {
        $s = [string]$line
        if ($s -match '^\s*([0-9a-f]{12,64})\s+') { $ids += $Matches[1] }
    }
    if ($ids.Count -eq 0) {
        Add-Content -LiteralPath $outFile -Value 'No scheduler container ID could be parsed.'
    } else {
        foreach ($id in ($ids | Select-Object -First 3)) {
            Add-Content -LiteralPath $outFile -Value "`r`n--- crictl logs $id ---"
            $logs = & $docker exec $controlPlane crictl logs $id 2>&1
            Add-Content -LiteralPath $outFile -Value (($logs | Out-String -Width 300).TrimEnd())
            Add-Content -LiteralPath $outFile -Value "[exit code: $LASTEXITCODE]"
        }
    }
}
catch {
    Add-Content -LiteralPath $outFile -Value "SCHEDULER LOG CAPTURE ERROR: $($_.Exception.Message)"
}

Write-Host "`nDiagnostics complete. No cluster resources were changed." -ForegroundColor Green
Write-Host "Log: $outFile" -ForegroundColor Cyan
