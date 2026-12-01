<#
.SYNOPSIS
    Asserts that Chrono received /filter and /prioritize requests in its pod logs.
#>

[CmdletBinding()]
param(
    [string]$Namespace = "chrono-system"
)

$ErrorActionPreference = "Stop"

$Logs = & kubectl logs -n $Namespace -l app.kubernetes.io/name=placement-webhook --tail=200
if ($LASTEXITCODE -ne 0) { throw "Failed to read Chrono logs in namespace $Namespace." }

$LogText = $Logs -join "`n"
if ($LogText -notmatch "POST /filter status=200") {
    throw "No successful POST /filter invocation found in Chrono logs."
}
if ($LogText -notmatch "POST /prioritize status=200") {
    throw "No successful POST /prioritize invocation found in Chrono logs."
}

Write-Host "PASS: Chrono logs confirm POST /filter and POST /prioritize invocations."
exit 0
