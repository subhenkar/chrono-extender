[CmdletBinding()]
param(
    [string]$OutputPath = "chrono-cluster-diagnostics.txt"
)

$ErrorActionPreference = "Continue"

# Resolve output path after script startup. $PSScriptRoot can be empty
# when referenced in a parameter default expression under Windows PowerShell 5.1.
if ([System.IO.Path]::IsPathRooted($OutputPath)) {
    $ResolvedOutputPath = $OutputPath
}
else {
    $ResolvedOutputPath = Join-Path (Get-Location).Path $OutputPath
}

$OutputDirectory = Split-Path -Parent $ResolvedOutputPath
if ($OutputDirectory -and -not (Test-Path $OutputDirectory)) {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
}

function Add-Section {
    param([string]$Title)
    "`r`n========== $Title ==========" | Out-File -FilePath $ResolvedOutputPath -Append -Encoding utf8
}

function Invoke-Capture {
    param(
        [string]$Title,
        [scriptblock]$Command
    )
    Add-Section $Title
    try {
        $result = & $Command 2>&1
        ($result | Out-String -Width 240) |
            Out-File -FilePath $ResolvedOutputPath -Append -Encoding utf8
    }
    catch {
        ("COMMAND ERROR: " + $_.Exception.Message) |
            Out-File -FilePath $ResolvedOutputPath -Append -Encoding utf8
    }
}

"CHRONO CLUSTER VALIDATION REPORT" | Set-Content -Path $ResolvedOutputPath -Encoding utf8
("Generated: " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss")) |
    Out-File -FilePath $ResolvedOutputPath -Append -Encoding utf8
("Working directory: " + (Get-Location).Path) |
    Out-File -FilePath $ResolvedOutputPath -Append -Encoding utf8

Invoke-Capture "KUBECTL CONTEXT" { kubectl config current-context }
Invoke-Capture "CLUSTER INFO" { kubectl cluster-info }
Invoke-Capture "NODES" { kubectl get nodes -o wide }
Invoke-Capture "ALL PODS" { kubectl get pods -A -o wide }
Invoke-Capture "RECENT KUBERNETES EVENTS" {
    kubectl get events -A --sort-by=.lastTimestamp
}
Invoke-Capture "CONTROL PLANE NODE DESCRIPTION" {
    kubectl describe node chrono-part3-control-plane
}
Invoke-Capture "KUBE-SCHEDULER POD" {
    kubectl get pod kube-scheduler-chrono-part3-control-plane -n kube-system -o wide
}
Invoke-Capture "KUBE-SCHEDULER LOGS" {
    kubectl logs kube-scheduler-chrono-part3-control-plane -n kube-system --all-containers=true --tail=150
}
Invoke-Capture "CONTROL-PLANE CONTAINER LOGS" {
    docker logs --tail 150 chrono-part3-control-plane
}
Invoke-Capture "WORKER 1 CONTAINER LOGS" {
    docker logs --tail 100 chrono-part3-worker
}
Invoke-Capture "WORKER 2 CONTAINER LOGS" {
    docker logs --tail 100 chrono-part3-worker2
}
Invoke-Capture "DOCKER CONTAINER STATUS" {
    docker ps -a --filter "name=chrono-part3" --format "table {{.Names}}\t{{.Status}}\t{{.Image}}"
}
Invoke-Capture "DOCKER RESOURCE USAGE" {
    docker stats --no-stream --filter "name=chrono-part3"
}

Write-Host ""
Write-Host "Validation capture complete."
Write-Host "Report: $ResolvedOutputPath"
