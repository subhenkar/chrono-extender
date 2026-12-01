<#
.SYNOPSIS
    Asserts that a test pod was bound to the expected synthetic GPU node.
.DESCRIPTION
    Handles empty kubectl JSONPath output safely under Windows PowerShell 5.1 and
    checks kubectl's exit code before evaluating the scheduling result.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Namespace,
    [Parameter(Mandatory = $true)][string]$PodName,
    [Parameter(Mandatory = $true)][string]$ExpectedNode,
    [int]$TimeoutSeconds = 90,
    [string]$Context = 'kind-chrono-part3'
)

$ErrorActionPreference = 'Stop'
$KubectlCommand = Get-Command kubectl -ErrorAction Stop
$KubectlExe = if ($KubectlCommand.Path) { $KubectlCommand.Path } elseif ($KubectlCommand.Source) { $KubectlCommand.Source } else { 'kubectl' }

$Deadline = (Get-Date).AddSeconds($TimeoutSeconds)
$BoundNode = ''
$LastQueryError = ''

while ((Get-Date) -lt $Deadline) {
    $Output = @(& $KubectlExe '--context' $Context 'get' 'pod' $PodName '-n' $Namespace '-o' 'jsonpath={.spec.nodeName}' 2>$null)
    $ExitCode = $LASTEXITCODE
    if ($ExitCode -ne 0) {
        $LastQueryError = "kubectl exited with code $ExitCode while querying $Namespace/$PodName"
    }
    else {
        $BoundNode = (($Output -join '')).Trim()
        if (-not [string]::IsNullOrWhiteSpace($BoundNode)) { break }
    }
    Start-Sleep -Seconds 2
}

if ([string]::IsNullOrWhiteSpace($BoundNode)) {
    $PodState = @(& $KubectlExe '--context' $Context 'get' 'pod' $PodName '-n' $Namespace '-o' 'wide' 2>&1) -join "`n"
    throw "Pod $Namespace/$PodName remained unbound after ${TimeoutSeconds}s. $LastQueryError`nCurrent pod state:`n$PodState"
}

if ($BoundNode -ne $ExpectedNode) {
    throw "Pod $Namespace/$PodName bound to '$BoundNode', expected '$ExpectedNode'."
}

Write-Host "PASS: Pod $Namespace/$PodName bound to expected node '$BoundNode'."
exit 0
