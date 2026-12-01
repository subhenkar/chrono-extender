<#
.SYNOPSIS
    Patches kind worker nodes with synthetic nvidia.com/gpu capacity for scheduling tests.
.DESCRIPTION
    Uses a temporary JSON patch file rather than an inline JSON argument. This avoids
    Windows PowerShell 5.1 native-argument quote mangling when invoking kubectl.
#>
[CmdletBinding()]
param(
    [string]$ClusterName = 'chrono-part3'
)

$ErrorActionPreference = 'Stop'
$Context = "kind-$ClusterName"
$Kubectl = Get-Command kubectl -ErrorAction Stop
$KubectlExe = if ($Kubectl.Path) { $Kubectl.Path } elseif ($Kubectl.Source) { $Kubectl.Source } else { 'kubectl' }
$PatchFile = Join-Path ([IO.Path]::GetTempPath()) ("chrono-gpu-status-{0}.json" -f [guid]::NewGuid().ToString('N'))

function Invoke-KubectlChecked {
    param([string[]]$Arguments, [string]$FailureMessage)
    & $script:KubectlExe @Arguments
    if ($LASTEXITCODE -ne 0) { throw $FailureMessage }
}

try {
    $CurrentContext = (& $KubectlExe config current-context).Trim()
    if ($LASTEXITCODE -ne 0) { throw 'Could not read current kubectl context.' }
    if ($CurrentContext -ne $Context) {
        throw "Current context is '$CurrentContext'; expected '$Context'. Refusing to patch another cluster."
    }

    foreach ($Pair in @(
        @{ Node = "${ClusterName}-worker"; Gpu = '1'; Class = 'small' },
        @{ Node = "${ClusterName}-worker2"; Gpu = '4'; Class = 'large' }
    )) {
        $Patch = @{
            status = @{
                capacity = @{ 'nvidia.com/gpu' = [string]$Pair.Gpu }
                allocatable = @{ 'nvidia.com/gpu' = [string]$Pair.Gpu }
            }
        }
        $Json = $Patch | ConvertTo-Json -Depth 8 -Compress
        [IO.File]::WriteAllText($PatchFile, $Json, (New-Object System.Text.UTF8Encoding($false)))

        Invoke-KubectlChecked -Arguments @(
            '--context', $Context, 'patch', 'node', $Pair.Node,
            '--subresource=status', '--type=merge', "--patch-file=$PatchFile"
        ) -FailureMessage "Failed to patch synthetic GPU capacity on $($Pair.Node)."

        Invoke-KubectlChecked -Arguments @(
            '--context', $Context, 'label', 'node', $Pair.Node,
            "chrono.ensuc.io/gpu-class=$($Pair.Class)", '--overwrite'
        ) -FailureMessage "Failed to label $($Pair.Node)."

        Write-Host "PASS: Patched $($Pair.Node): nvidia.com/gpu=$($Pair.Gpu); class=$($Pair.Class)."
    }

    Write-Host 'PASS: Synthetic GPU capacity prepared on both worker nodes.'
    exit 0
}
catch {
    Write-Error "SYNTHETIC GPU CAPACITY PREPARATION FAILED: $_"
    exit 1
}
finally {
    Remove-Item $PatchFile -Force -ErrorAction SilentlyContinue
}
