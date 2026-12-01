<#
.SYNOPSIS
    Captures timestamped Part 3 validation evidence without secrets or credentials.
#>

[CmdletBinding()]
param(
    [string]$OutputDirectory = ".\offline\evidence",
    [string]$ClusterName = "chrono-part3",
    [string]$ChronoNamespace = "chrono-system",
    [string]$TestNamespace = "chrono-test"
)

$ErrorActionPreference = "Stop"

try {
    $Timestamp = (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")
    $EvidenceDir = Join-Path (Resolve-Path $OutputDirectory).Path $Timestamp
    New-Item -ItemType Directory -Path $EvidenceDir -Force | Out-Null

    "UTC Timestamp: $Timestamp" | Set-Content (Join-Path $EvidenceDir "metadata.txt") -Encoding utf8
    & git rev-parse HEAD 2>&1 | Add-Content (Join-Path $EvidenceDir "metadata.txt")
    & git status --short 2>&1 | Add-Content (Join-Path $EvidenceDir "metadata.txt")

    & kubectl version --client 2>&1 | Set-Content (Join-Path $EvidenceDir "versions.txt") -Encoding utf8
    & helm version 2>&1 | Add-Content (Join-Path $EvidenceDir "versions.txt")
    & kind version 2>&1 | Add-Content (Join-Path $EvidenceDir "versions.txt")
    & docker version --format "{{.Client.Version}} / {{.Server.Version}}" 2>&1 | Add-Content (Join-Path $EvidenceDir "versions.txt")

    & kubectl get nodes -o json | Set-Content (Join-Path $EvidenceDir "nodes.json") -Encoding utf8
    & kubectl describe pod "kube-scheduler-${ClusterName}-control-plane" -n kube-system | Set-Content (Join-Path $EvidenceDir "kube-scheduler-describe.txt") -Encoding utf8
    & kubectl logs "kube-scheduler-${ClusterName}-control-plane" -n kube-system --tail=200 | Set-Content (Join-Path $EvidenceDir "kube-scheduler.log") -Encoding utf8
    & kubectl get pods,svc,endpoints -n $ChronoNamespace -o wide | Set-Content (Join-Path $EvidenceDir "chrono-resources.txt") -Encoding utf8
    & kubectl logs -n $ChronoNamespace -l app.kubernetes.io/name=placement-webhook --tail=200 | Set-Content (Join-Path $EvidenceDir "chrono-extender.log") -Encoding utf8
    & kubectl get pod chrono-gpu-smoke-pod -n $TestNamespace -o yaml | Set-Content (Join-Path $EvidenceDir "test-pod.yaml") -Encoding utf8
    & kubectl get events -n $TestNamespace --sort-by=.lastTimestamp | Set-Content (Join-Path $EvidenceDir "test-events.txt") -Encoding utf8

    Write-Host "PASS: Validation evidence written to $EvidenceDir"
    exit 0
}
catch {
    Write-Error "FAIL: $_"
    exit 1
}
