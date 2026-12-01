<#
.SYNOPSIS
  Single-pass Chrono SVPQ runner. Executes the remaining qualification gates,
  preserves evidence, continues after an individual gate fails, and writes one
  consolidated qualification report. PowerShell 5.1 compatible.

.NOTES
  Run from the Chrono repo root in an elevated PowerShell window.
  This runs the outbound-block test (temporary firewall rule, always removed),
  the controlled Chrono outage/recovery test (replica/image restored), and the
  read-only performance/security baseline. It does not roll back to the known-
  defective pre-contract-fix image or modify customer infrastructure.
#>
[CmdletBinding()]
param(
    [string]$RepoRoot = (Get-Location).Path,
    [string]$ClusterName = 'chrono-part3',
    [int]$PerformanceSamples = 30
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
$RepoRoot = [IO.Path]::GetFullPath($RepoRoot)
$Context = "kind-$ClusterName"
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$EvidenceRoot = Join-Path $RepoRoot 'validation\svpq'
$RunDir = Join-Path $EvidenceRoot ("final-run-" + $Stamp)
New-Item -ItemType Directory -Path $RunDir -Force | Out-Null
$Results = New-Object System.Collections.ArrayList
$TranscriptPath = Join-Path $RunDir 'final-svpq-run.log'
$TranscriptStarted = $false

function Add-Result {
    param([string]$Name,[string]$Status,[string]$Detail,[string]$Log='')
    [void]$Results.Add([pscustomobject]@{ gate=$Name; status=$Status; detail=$Detail; log=$Log })
    $colour = 'Gray'
    if ($Status -eq 'PASS' -or $Status -eq 'CAPTURED') { $colour='Green' }
    elseif ($Status -eq 'FAIL') { $colour='Red' }
    elseif ($Status -eq 'REVIEW') { $colour='Yellow' }
    Write-Host ("[{0}] {1} - {2}" -f $Status,$Name,$Detail) -ForegroundColor $colour
}

function Invoke-ChildScript {
    param([string]$Name,[string]$ScriptPath,[string[]]$ScriptArgs=@(),[switch]$RequiresAdmin)
    if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) {
        Add-Result $Name 'FAIL' "Missing script: $ScriptPath"
        return $false
    }
    $safe = ($Name -replace '[^A-Za-z0-9_-]','-')
    $outFile = Join-Path $RunDir ($safe + '.stdout.log')
    $errFile = Join-Path $RunDir ($safe + '.stderr.log')
    Write-Host "`n========== $Name ==========" -ForegroundColor Cyan
    $argList = @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + $ScriptPath + '"'))
    foreach ($a in $ScriptArgs) { $argList += [string]$a }
    try {
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -WorkingDirectory $RepoRoot -NoNewWindow -Wait -PassThru -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        if (Test-Path $outFile) { Get-Content -LiteralPath $outFile | ForEach-Object { Write-Host $_ } }
        if (Test-Path $errFile) {
            $errLines = @(Get-Content -LiteralPath $errFile)
            if ($errLines.Count -gt 0) { $errLines | ForEach-Object { Write-Host $_ -ForegroundColor DarkYellow } }
        }
        if ($p.ExitCode -eq 0) {
            Add-Result $Name 'PASS' 'Completed successfully.' $outFile
            return $true
        }
        Add-Result $Name 'FAIL' "Exit code $($p.ExitCode). See captured stdout/stderr." $outFile
        return $false
    }
    catch {
        Add-Result $Name 'FAIL' $_.Exception.Message $outFile
        return $false
    }
}

function Invoke-DirectCheck {
    param([string]$Name,[scriptblock]$Action)
    Write-Host "`n========== $Name ==========" -ForegroundColor Cyan
    try {
        $detail = & $Action
        Add-Result $Name 'PASS' ([string]$detail)
        return $true
    } catch {
        Add-Result $Name 'FAIL' $_.Exception.Message
        return $false
    }
}

try {
    Start-Transcript -Path $TranscriptPath -Force | Out-Null
    $TranscriptStarted = $true
    Set-Location -LiteralPath $RepoRoot
    Write-Host 'CHRONO FINAL SVPQ - SINGLE PASS' -ForegroundColor Cyan
    Write-Host "Repo: $RepoRoot`nContext: $Context`nEvidence: $RunDir"

    # Preflight: never silently operate on a different cluster.
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { throw 'Run this master script from an elevated PowerShell window. Outbound isolation test requires Administrator.' }
    $current = (& kubectl config current-context 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $current -ne $Context) { throw "Safety stop: current kubectl context is '$current'; expected '$Context'. No tests were started." }
    if (-not (Test-Path (Join-Path $RepoRoot 'scripts\Invoke-ChronoSelfTest.ps1'))) { throw 'Repo root is wrong: scripts\Invoke-ChronoSelfTest.ps1 not found.' }
    Add-Result 'Preflight/context safety' 'PASS' "Elevated; context pinned to $Context; repo root verified."

    # Local source regression and script/config syntax.
    [void](Invoke-ChildScript 'Component and PowerShell regression suite' (Join-Path $RepoRoot 'scripts\Invoke-ChronoSelfTest.ps1'))

    # Chart checks are rerun against the current working tree.
    [void](Invoke-DirectCheck 'Helm lint and render' {
        $chart = Join-Path $RepoRoot 'helm\placement-webhook'
        if (-not (Test-Path $chart)) { throw "Chart missing: $chart" }
        $lint = @(& helm.exe lint $chart 2>&1); $lc=$LASTEXITCODE
        $lint | ForEach-Object { Write-Host $_ }
        if ($lc -ne 0) { throw "helm lint failed ($lc)." }
        $render = @(& helm.exe template chrono $chart --namespace chrono-system 2>&1); $rc=$LASTEXITCODE
        if ($rc -ne 0) { $render | ForEach-Object { Write-Host $_ }; throw "helm template failed ($rc)." }
        if (($render -join "`n") -notmatch 'kind: Deployment' -or ($render -join "`n") -notmatch 'kind: Service') { throw 'Rendered output missing Deployment or Service.' }
        'helm lint passed; Deployment and Service render verified.'
    })

    # Verify offline bundle if the current dist artifact exists.
    [void](Invoke-DirectCheck 'Offline bundle integrity' {
        $verify = Join-Path $RepoRoot 'dist\chrono-1.0.0\scripts\verify-bundle.ps1'
        if (-not (Test-Path $verify)) { throw "Offline bundle verifier not found at $verify" }
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $bundleRoot = Join-Path $RepoRoot 'dist\chrono-1.0.0'
            $vOut = @(& powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $verify -BundlePath $bundleRoot 2>&1)
            $vRc = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $prevEap
        }
        $vOut | ForEach-Object { Write-Host $_ }
        if ($vRc -ne 0) { throw "Offline bundle verification failed ($vRc): $(($vOut | Select-Object -Last 3) -join ' | ')" }
        'Offline bundle verifier returned exit code 0.'
    })

    # Existing known-good live image and scheduler/extender contract.
    [void](Invoke-ChildScript 'Live scheduler/extender proof' (Join-Path $RepoRoot 'Verify-Chrono-Extender-Proof.ps1') @('-RepoRoot',$RepoRoot,'-Context',$Context))

    # Re-run the isolated egress proof. Script removes its firewall rule in finally.
    [void](Invoke-ChildScript 'Outbound-blocked offline scheduling' (Join-Path $RepoRoot 'Invoke-Chrono-OutboundBlockedValidation.ps1') @('-Context',$Context,'-ClusterName',$ClusterName,'-RepoRoot',$RepoRoot))

    # Controlled outage; validation script restores original replicas and image in finally.
    [void](Invoke-ChildScript 'Failure/recovery resilience and restoration' (Join-Path $RepoRoot 'Invoke-Chrono-FailureRecoveryValidation.ps1') @('-ClusterName',$ClusterName))

    # Performance/security characterization; capture results even if security posture needs review.
    [void](Invoke-ChildScript 'Performance and security baseline' (Join-Path $RepoRoot 'Invoke-Chrono-PerformanceSecurityBaseline.ps1') @('-ClusterName',$ClusterName,'-SamplesPerEndpoint',[string]$PerformanceSamples))

    # Compatibility evidence: exact versions, chart API version, and live image.
    [void](Invoke-DirectCheck 'Kubernetes and runtime compatibility record' {
        $client = (& kubectl.exe version --client -o yaml 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw 'Cannot read kubectl client version.' }
        $server = (& kubectl.exe --context $Context version -o yaml 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw 'Cannot read Kubernetes server version.' }
        $nodes = @(& kubectl.exe --context $Context get nodes -o json 2>&1)
        if ($LASTEXITCODE -ne 0) { throw 'Cannot read cluster nodes.' }
        $nodeObj = ($nodes -join "`n") | ConvertFrom-Json
        $notReady = @($nodeObj.items | Where-Object { -not ($_.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' }) })
        if ($notReady.Count -gt 0) { throw "NotReady nodes: $($notReady.metadata.name -join ', ')" }
        $depRaw = (& kubectl.exe --context $Context -n chrono-system get deployment chrono-placement-webhook -o json 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw 'Cannot read Chrono Deployment.' }
        $dep = $depRaw | ConvertFrom-Json
        $images = @($dep.spec.template.spec.containers | ForEach-Object { $_.image }) -join ', '
        if ($images -notmatch 'contractfix1') { throw "Live Chrono image is not the qualified contract-fix image: $images" }
        $record = "CLIENT:`n$client`nSERVER:`n$server`nNODES: $($nodeObj.items.Count) Ready`nCHRONO IMAGE: $images"
        $record | Set-Content -LiteralPath (Join-Path $RunDir 'compatibility-record.txt') -Encoding UTF8
        'Kubernetes client/server versions captured; all nodes Ready; contract-fix image live. Compatibility claim is limited to this tested kind/Kubernetes version.'
    })

    # Evidence integrity and report generation. Gather all SVPQ logs/JSON generated to date.
    [void](Invoke-DirectCheck 'Evidence consolidation and release gate report' {
        $files = @(Get-ChildItem -LiteralPath $EvidenceRoot -Recurse -File | Where-Object { $_.FullName -notlike ($RunDir + '*') -and ($_.Extension -in @('.log','.json','.txt')) })
        $evidenceRows = @()
        foreach ($f in $files) {
            $hash = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
            $evidenceRows += [pscustomobject]@{ path=$f.FullName.Substring($RepoRoot.Length).TrimStart('\'); bytes=$f.Length; sha256=$hash }
        }
        $evidenceRows | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $RunDir 'evidence-index.json') -Encoding UTF8
        $required = @(
            @{name='Extender contract proof'; pattern='extender-proof-*.log'; dir='extender-contract-fix'},
            @{name='Outbound-blocked proof'; pattern='outbound-validation-*.log'; dir='outbound-blocked'},
            @{name='Failure/recovery proof'; pattern='failure-recovery-*.log'; dir='failure-recovery'},
            @{name='Performance/security transcript'; pattern='performance-security-*.log'; dir='performance-security'},
            @{name='Performance JSON'; pattern='performance-results-*.json'; dir='performance-security'}
        )
        $gateLines = @()
        foreach ($r in $required) {
            $dir = Join-Path $EvidenceRoot $r.dir
            $found = if (Test-Path $dir) { @(Get-ChildItem -LiteralPath $dir -Filter $r.pattern -File) } else { @() }
            $gateLines += ('- {0}: {1}' -f $r.name, $(if ($found.Count -gt 0) { 'EVIDENCE PRESENT' } else { 'MISSING' }))
        }
        $report = @()
        $report += '# Chrono SVPQ - Consolidated Qualification Report'
        $report += ''
        $report += "- Generated: $(Get-Date -Format o)"
        $report += "- Tested context: $Context"
        $report += '- Tested Kubernetes server: see compatibility-record.txt'
        $report += '- Runtime image: chrono/placement-webhook:1.0.0-contractfix1'
        $report += ''
        $report += '## Evidence inventory'
        $report += $gateLines
        $report += ''
        $report += '## Qualification boundaries'
        $report += '- GPU scheduling proof uses synthetic nvidia.com/gpu allocatable values; it does not prove physical NVIDIA GPU, CUDA, device-plugin, or GPU workload execution.'
        $report += '- Performance is a serial HTTP baseline using synthetic Node objects; it is not a production-scale load test or an SLO determination.'
        $report += '- Outbound isolation proves the tested kind control-plane egress path only, not every Docker Desktop/WSL2/Hyper-V or host process path.'
        $report += '- Compatibility is limited to the Kubernetes version recorded for this cluster; no broader version matrix is claimed.'
        $report += '- TLS/mTLS, NetworkPolicy enforcement, image signing, SBOM, and CVE scanning remain customer-policy/release checks unless separately evidenced.'
        $report += ''
        $report += '## Production release gates'
        $report += '- Customer change-board approval: required; not locally provable.'
        $report += '- Onsite rollback artifact and customer-specific rollback rehearsal: required before production rollout.'
        $report += '- Do not roll back to the pre-contract-fix image; it contains the known extender protocol defect.'
        $report += ''
        $report += '## Individual gate results'
        foreach ($x in $Results) { $report += ('- {0}: **{1}** - {2}' -f $x.gate,$x.status,$x.detail) }
        $report | Set-Content -LiteralPath (Join-Path $RunDir 'CHRONO-SVPQ-REPORT.md') -Encoding UTF8
        'Evidence index, SHA-256 inventory, and consolidated report generated.'
    })

    $Results | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $RunDir 'gate-results.json') -Encoding UTF8
    $failed = @($Results | Where-Object { $_.status -eq 'FAIL' })
    Write-Host "`n========== FINAL SVPQ RUN SUMMARY ==========" -ForegroundColor Cyan
    $Results | Format-Table gate,status,detail -AutoSize | Out-String | Write-Host
    Write-Host "Report: $(Join-Path $RunDir 'CHRONO-SVPQ-REPORT.md')"
    Write-Host "Evidence index: $(Join-Path $RunDir 'evidence-index.json')"
    if ($failed.Count -gt 0) {
        Write-Host "SVPQ RUN HAS $($failed.Count) FAILED GATE(S). Review the consolidated report; all independent stages were attempted." -ForegroundColor Red
        exit 2
    }
    Write-Host 'ALL AUTOMATED SVPQ GATES COMPLETED. External customer release gates remain.' -ForegroundColor Green
}
catch {
    Write-Host "FATAL SAFETY/PREFLIGHT ERROR: $($_.Exception.Message)" -ForegroundColor Red
    if ($TranscriptStarted) { Write-Host "Partial evidence: $RunDir" }
    exit 3
}
finally {
    if ($TranscriptStarted) { try { Stop-Transcript | Out-Null } catch {} }
    if (Test-Path -LiteralPath $TranscriptPath) {
        $exitLog = Join-Path $PSScriptRoot ("chrono-svpq-" + $Stamp + ".log")
        Copy-Item -LiteralPath $TranscriptPath -Destination $exitLog -Force -ErrorAction SilentlyContinue
        Write-Host "Exit log saved: $exitLog"
    }
}
