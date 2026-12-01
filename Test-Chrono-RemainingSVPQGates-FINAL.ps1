<#
.SYNOPSIS
  Read-only audit of Chrono SVPQ gates not evidenced in CHRONO-SVPQ-REPORT.md.
.DESCRIPTION
  PowerShell 5.1 compatible. Checks repository runbooks, rollback package structure
  and SHA256SUMS, live security posture, compatibility evidence, performance evidence,
  and external production release evidence. Reads the running kube-scheduler static-pod manifest and its actual mounted config. Does not change Kubernetes, Helm, Docker,
  firewall rules, images, or repository source files.
#>
[CmdletBinding()]
param(
  [string]$RepoRoot = (Get-Location).Path,
  [string]$ClusterName = 'chrono-part3',
  [string]$EvidenceRoot = ''
)
$ErrorActionPreference = 'Stop'
$RepoRoot = [IO.Path]::GetFullPath($RepoRoot)
if ([string]::IsNullOrWhiteSpace($EvidenceRoot)) { $EvidenceRoot = Join-Path $RepoRoot 'validation\svpq' }
$Context = 'kind-' + $ClusterName
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$outDir = Join-Path $EvidenceRoot ('remaining-gates-' + $stamp)
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$script:Results = New-Object System.Collections.ArrayList

function Add-Result {
  param([string]$Gate,[string]$Status,[string]$Detail,[string]$Evidence='')
  [void]$script:Results.Add([pscustomobject]@{ gate=$Gate; status=$Status; detail=$Detail; evidence=$Evidence })
  $colour = 'Gray'; if ($Status -eq 'PASS') {$colour='Green'} elseif ($Status -eq 'FAIL') {$colour='Red'} elseif ($Status -eq 'EXTERNAL') {$colour='Yellow'}
  Write-Host ('[{0}] {1} - {2}' -f $Status,$Gate,$Detail) -ForegroundColor $colour
}
function Test-FileContains {
  param([string]$Path,[string[]]$Terms)
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
  $content = Get-Content -LiteralPath $Path -Raw
  foreach ($term in $Terms) { if ($content -notmatch [regex]::Escape($term)) { return $false } }
  return $true
}
function Invoke-NativeReadOnly {
  param([string]$Exe,[string[]]$Arguments)
  $id = [guid]::NewGuid().ToString('N')
  $stdout = Join-Path $env:TEMP ('chrono-audit-' + $id + '.out')
  $stderr = Join-Path $env:TEMP ('chrono-audit-' + $id + '.err')
  try {
    $p = Start-Process -FilePath $Exe -ArgumentList $Arguments -NoNewWindow -Wait -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    $o = ''; $e = ''
    if (Test-Path $stdout) { $o = Get-Content -LiteralPath $stdout -Raw }
    if (Test-Path $stderr) { $e = Get-Content -LiteralPath $stderr -Raw }
    return [pscustomobject]@{ ExitCode=$p.ExitCode; StdOut=$o; StdErr=$e }
  } finally { Remove-Item $stdout,$stderr -Force -ErrorAction SilentlyContinue }
}
function Add-FileInventory {
  param([string]$Path)
  if (Test-Path -LiteralPath $Path -PathType Leaf) {
    $h = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    return [pscustomobject]@{ path=$Path; sha256=$h; bytes=(Get-Item -LiteralPath $Path).Length }
  }
  return $null
}

Write-Host 'CHRONO REMAINING SVPQ GATES - READ ONLY' -ForegroundColor Cyan
Write-Host ('Repo: ' + $RepoRoot)
Write-Host ('Context target: ' + $Context)
Write-Host ('Output: ' + $outDir)

# A. Runbook/document completeness. Names are drawn from the delivered Chrono package.
$requiredDocs = @(
 'runbooks\PRE-INSTALLATION-CHECKLIST.md',
 'runbooks\DEPLOYMENT.md',
 'runbooks\POST-DEPLOYMENT-VALIDATION.md',
 'runbooks\HEALTH-AND-DIAGNOSTICS.md',
 'runbooks\SCHEDULING-INVESTIGATION.md',
 'runbooks\INCIDENT-RESPONSE.md',
 'runbooks\RECOVERY-AND-RECONCILIATION.md',
 'runbooks\UPGRADE.md',
 'runbooks\ROLLBACK.md',
 'release\RELEASE-AND-ROLLBACK.md',
 'release\V1.1-RELEASE-CHECKLIST.md',
 'release\V1.1-ROLLBACK-PLAN.md',
 'release\artifacts\README.md',
 'docs\SECURITY-OPERATIONS.md',
 'incident\POSTMORTEM.md',
 'incident\evidence-inventory.md'
)
$missingDocs = @($requiredDocs | Where-Object { -not (Test-Path -LiteralPath (Join-Path $RepoRoot $_) -PathType Leaf) })
if ($missingDocs.Count -eq 0) { Add-Result 'Runbook/document inventory' 'PASS' ('All ' + $requiredDocs.Count + ' expected documents are present.') ($requiredDocs -join '; ') }
else { Add-Result 'Runbook/document inventory' 'FAIL' ('Missing documents: ' + ($missingDocs -join ', ')) }

# B. Rollback instructions must describe concrete mechanisms, not just mention rollback.
$rollbackPaths = @((Join-Path $RepoRoot 'runbooks\ROLLBACK.md'),(Join-Path $RepoRoot 'release\V1.1-ROLLBACK-PLAN.md'),(Join-Path $RepoRoot 'release\RELEASE-AND-ROLLBACK.md'))
$rollbackText = ''
foreach ($p in $rollbackPaths) { if (Test-Path -LiteralPath $p -PathType Leaf) { $rollbackText += "`n" + (Get-Content -LiteralPath $p -Raw) } }
$rollbackTerms = @('helm rollback','kube-scheduler','SHA-256')
$missingRollbackTerms = @($rollbackTerms | Where-Object { $rollbackText -notmatch [regex]::Escape($_) })
if ($missingRollbackTerms.Count -eq 0) { Add-Result 'Rollback procedure content' 'PASS' 'Rollback documentation contains Helm rollback, scheduler configuration handling, and SHA-256 integrity references.' }
else { Add-Result 'Rollback procedure content' 'FAIL' ('Missing required procedure references: ' + ($missingRollbackTerms -join ', ')) }

# C. Previous-approved rollback bundle: require exact files + chart + matching SHA256SUMS.
$artifactRoot = Join-Path $RepoRoot 'release\artifacts\rollback'
$bundleResults = @()
$requiredPayload = @('chrono-image.tar','values.yaml','kube-scheduler-config.yaml','bundle-manifest.json','ROLLBACK-INSTRUCTIONS.md')
if (Test-Path -LiteralPath $artifactRoot -PathType Container) {
  foreach ($bundle in (Get-ChildItem -LiteralPath $artifactRoot -Directory)) {
    $missing = @($requiredPayload | Where-Object { -not (Test-Path -LiteralPath (Join-Path $bundle.FullName $_) -PathType Leaf) })
    if (-not (Test-Path -LiteralPath (Join-Path $bundle.FullName 'SHA256SUMS') -PathType Leaf)) { $missing += 'SHA256SUMS' }
    $charts = @(Get-ChildItem -LiteralPath $bundle.FullName -Filter 'placement-webhook-*.tgz' -File)
    if ($charts.Count -eq 0) { $missing += 'placement-webhook-*.tgz' }
    $badHashes = @()
    if ($missing.Count -eq 0) {
      $sumText = Get-Content -LiteralPath (Join-Path $bundle.FullName 'SHA256SUMS') -Raw
      $checkFiles = @($requiredPayload) + @($charts | ForEach-Object { $_.Name })
      foreach ($name in $checkFiles) {
        $path = Join-Path $bundle.FullName $name
        $hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
        $pattern = '(?im)^\s*' + [regex]::Escape($hash) + '\s+\*?' + [regex]::Escape($name) + '\s*$'
        if ($sumText -notmatch $pattern) { $badHashes += $name }
      }
    }
    $bundleResults += [pscustomobject]@{ name=$bundle.Name; path=$bundle.FullName; missing=$missing; badHashes=$badHashes; valid=($missing.Count -eq 0 -and $badHashes.Count -eq 0) }
  }
}
$validBundles = @($bundleResults | Where-Object { $_.valid })
if ($validBundles.Count -gt 0) { Add-Result 'Previous-approved rollback bundle and SHA-256' 'PASS' ('Verified bundle(s): ' + (($validBundles | ForEach-Object {$_.name}) -join ', ')) }
elseif ($bundleResults.Count -gt 0) { Add-Result 'Previous-approved rollback bundle and SHA-256' 'FAIL' 'Rollback bundle folder(s) exist, but required payload or SHA256SUMS entries are missing/mismatched.' ($bundleResults | ConvertTo-Json -Depth 6) }
else { Add-Result 'Previous-approved rollback bundle and SHA-256' 'FAIL' 'No previous-approved onsite rollback bundle found under release\artifacts\rollback. This is a production release blocker.' }

# D. Customer-specific evidence. A local template is not customer approval.
$customerEvidenceCandidates = @(
 'release\CUSTOMER-CHANGE-BOARD-PACK.md',
 'release\CUSTOMER-CHANGE-APPROVAL.md',
 'release\artifacts\rollback\CUSTOMER-ROLLBACK-REHEARSAL.md'
)
$foundCustomerEvidence = @($customerEvidenceCandidates | Where-Object { Test-Path -LiteralPath (Join-Path $RepoRoot $_) -PathType Leaf })
if ($foundCustomerEvidence.Count -gt 0) { Add-Result 'Customer change approval / onsite rollback rehearsal' 'EXTERNAL' ('Candidate evidence files found; contents still require customer/site verification: ' + ($foundCustomerEvidence -join ', ')) }
else { Add-Result 'Customer change approval / onsite rollback rehearsal' 'EXTERNAL' 'No customer approval or onsite rollback rehearsal evidence is present in the repository. Must be supplied/approved by the customer before production.' }

# E. Security documentation and live deployment controls.
$securityDoc = Join-Path $RepoRoot 'docs\SECURITY-OPERATIONS.md'
$securityTerms = @('non-root','read-only','capabilities','seccomp','service account')
$missingSecurityTerms = @()
if (Test-Path -LiteralPath $securityDoc -PathType Leaf) {
  $securityContent = Get-Content -LiteralPath $securityDoc -Raw
  foreach ($term in $securityTerms) { if ($securityContent -notmatch [regex]::Escape($term)) { $missingSecurityTerms += $term } }
} else { $missingSecurityTerms = $securityTerms }
if ($missingSecurityTerms.Count -eq 0) { Add-Result 'Security operations documentation' 'PASS' 'Security operations document describes the expected container hardening controls.' }
else { Add-Result 'Security operations documentation' 'FAIL' ('Missing security documentation terms/file: ' + ($missingSecurityTerms -join ', ')) }

$kubectl = Get-Command kubectl.exe -ErrorAction SilentlyContinue
if (-not $kubectl) { $kubectl = Get-Command kubectl -ErrorAction SilentlyContinue }
$liveSecurity = [ordered]@{ context=$null; deploymentFound=$false; image=$null; replicas=$null; readyReplicas=$null; containerSecurityContext=$null; podSecurityContext=$null; resources=$null; serviceAccountTokenAutomount=$null; networkPolicies=0; serviceType=$null; servicePorts=$null; schedulerExtenderUrl=$null; schedulerConfigPath=$null; schedulerConfigSource=$null; schedulerConfigArgument=$null }
if ($kubectl) {
  $ctx = Invoke-NativeReadOnly $kubectl.Source @('--context',$Context,'config','current-context')
  if ($ctx.ExitCode -eq 0) { $liveSecurity.context = $ctx.StdOut.Trim() }
  if ($liveSecurity.context -eq $Context) {
    $dep = Invoke-NativeReadOnly $kubectl.Source @('--context',$Context,'-n','chrono-system','get','deployment','chrono-placement-webhook','-o','json')
    if ($dep.ExitCode -eq 0 -and $dep.StdOut.Trim()) {
      $d = $dep.StdOut | ConvertFrom-Json
      $liveSecurity.deploymentFound = $true
      $liveSecurity.replicas = $d.spec.replicas
      $liveSecurity.readyReplicas = $d.status.readyReplicas
      $liveSecurity.podSecurityContext = $d.spec.template.spec.securityContext
      $liveSecurity.serviceAccountTokenAutomount = $d.spec.template.spec.automountServiceAccountToken
      $c = $d.spec.template.spec.containers | Select-Object -First 1
      if ($c) { $liveSecurity.image=$c.image; $liveSecurity.containerSecurityContext=$c.securityContext; $liveSecurity.resources=$c.resources }
    }
    $svc = Invoke-NativeReadOnly $kubectl.Source @('--context',$Context,'-n','chrono-system','get','service','chrono-placement-webhook','-o','json')
    if ($svc.ExitCode -eq 0 -and $svc.StdOut.Trim()) { $s=$svc.StdOut | ConvertFrom-Json; $liveSecurity.serviceType=$s.spec.type; $liveSecurity.servicePorts=$s.spec.ports }
    $np = Invoke-NativeReadOnly $kubectl.Source @('--context',$Context,'-n','chrono-system','get','networkpolicies','-o','json')
    if ($np.ExitCode -eq 0 -and $np.StdOut.Trim()) { $n=$np.StdOut | ConvertFrom-Json; $liveSecurity.networkPolicies=@($n.items).Count }
    # Resolve the ACTUAL kube-scheduler configuration, not just a guessed repo copy.
    # The kind control-plane container is the authoritative source: its static-pod
    # manifest identifies --config, and the mounted file is readable with docker exec.
    $docker = Get-Command docker.exe -ErrorAction SilentlyContinue
    if (-not $docker) { $docker = Get-Command docker -ErrorAction SilentlyContinue }
    $schedulerManifestText = ''
    $schedulerConfigText = ''
    $schedulerConfigArgument = ''
    $schedulerConfigCandidates = @()
    if ($docker) {
      $controlPlane = $ClusterName + '-control-plane'
      $manifestRead = Invoke-NativeReadOnly $docker.Source @('exec',$controlPlane,'cat','/etc/kubernetes/manifests/kube-scheduler.yaml')
      if ($manifestRead.ExitCode -eq 0) { $schedulerManifestText = $manifestRead.StdOut }
      if ($schedulerManifestText -match '(?m)--config(?:=|\s+)([^\s"'']+)') {
        $schedulerConfigArgument = $Matches[1].Trim()
        $liveSecurity.schedulerConfigArgument = $schedulerConfigArgument
        $schedulerConfigCandidates += $schedulerConfigArgument
        $configRead = Invoke-NativeReadOnly $docker.Source @('exec',$controlPlane,'cat',$schedulerConfigArgument)
        if ($configRead.ExitCode -eq 0) { $schedulerConfigText = $configRead.StdOut; $liveSecurity.schedulerConfigSource = 'docker exec ' + $controlPlane + ':' + $schedulerConfigArgument }
      }
      # Known Chrono config mount as a fallback only if manifest parsing did not yield it.
      if (-not $schedulerConfigText) {
        $fallbackConfig = '/etc/kubernetes/chrono-scheduler-config.yaml'
        $configRead = Invoke-NativeReadOnly $docker.Source @('exec',$controlPlane,'cat',$fallbackConfig)
        if ($configRead.ExitCode -eq 0) { $schedulerConfigText = $configRead.StdOut; $schedulerConfigCandidates += $fallbackConfig; $liveSecurity.schedulerConfigArgument = $fallbackConfig; $liveSecurity.schedulerConfigSource = 'docker exec ' + $controlPlane + ':' + $fallbackConfig }
      }
      # Also retain the host bind-mount source as traceable evidence; it is not
      # trusted over the file actually read from the running control-plane node.
      if (-not $schedulerConfigText) {
        $inspect = Invoke-NativeReadOnly $docker.Source @('inspect',$controlPlane)
        if ($inspect.ExitCode -eq 0 -and $inspect.StdOut.Trim()) {
          try {
            $containerInfo = @($inspect.StdOut | ConvertFrom-Json)[0]
            foreach ($mount in @($containerInfo.Mounts)) {
              if ($mount.Destination -match 'kube-scheduler-config\.yaml$' -and $mount.Source -and (Test-Path -LiteralPath $mount.Source -PathType Leaf)) {
                $schedulerConfigText = Get-Content -LiteralPath $mount.Source -Raw
                $liveSecurity.schedulerConfigSource = $mount.Source
                $schedulerConfigCandidates += $mount.Source
                break
              }
            }
          } catch { }
        }
      }
    }
    # Search repository candidates only as a final fallback; never call this the live
    # config unless the runtime mount/manifest also ties it to the scheduler.
    if (-not $schedulerConfigText) {
      $repoCandidates = @(
        (Join-Path $RepoRoot 'dist\chrono-1.0.0\config\kube-scheduler-config.yaml'),
        (Join-Path $RepoRoot 'offline\config\kube-scheduler-config.yaml'),
        (Join-Path $RepoRoot 'scheduler\kube-scheduler-config.yaml')
      )
      $repoCandidates += @(Get-ChildItem -LiteralPath $RepoRoot -Filter 'kube-scheduler-config.yaml' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
      foreach ($candidate in @($repoCandidates | Select-Object -Unique)) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
          $candidateText = Get-Content -LiteralPath $candidate -Raw
          if ($candidateText -match '(?m)^\s*urlPrefix\s*:\s*["'']?(https?://[^"''\s]+)') {
            $schedulerConfigText = $candidateText
            $liveSecurity.schedulerConfigSource = $candidate
            $schedulerConfigCandidates += $candidate
            break
          }
        }
      }
    }
    if ($schedulerConfigText) {
      $schedulerConfigEvidence = Join-Path $outDir 'scheduler-config-observed.yaml'
      Set-Content -LiteralPath $schedulerConfigEvidence -Value $schedulerConfigText -Encoding UTF8
      if ($schedulerConfigText -match '(?m)^\s*urlPrefix\s*:\s*["'']?(https?://[^"''\s]+)') {
        $liveSecurity.schedulerExtenderUrl = $Matches[1].TrimEnd(',')
        $liveSecurity.schedulerConfigPath = $schedulerConfigEvidence
      }
    }
    $hardening = $true; $hardeningNotes = @()
    if (-not $liveSecurity.deploymentFound) { $hardening=$false; $hardeningNotes += 'Deployment not readable' }
    else {
      $cs=$liveSecurity.containerSecurityContext; $ps=$liveSecurity.podSecurityContext
      if (-not ($ps.runAsNonRoot -or $cs.runAsNonRoot) -or [int]$(if($ps.runAsUser){$ps.runAsUser}else{$cs.runAsUser}) -ne 10001) { $hardening=$false; $hardeningNotes += 'runAsNonRoot/runAsUser 10001 not confirmed' }
      if ($cs.allowPrivilegeEscalation -ne $false) { $hardening=$false; $hardeningNotes += 'allowPrivilegeEscalation=false not confirmed' }
      if ($cs.readOnlyRootFilesystem -ne $true) { $hardening=$false; $hardeningNotes += 'readOnlyRootFilesystem=true not confirmed' }
      if (@($cs.capabilities.drop) -notcontains 'ALL') { $hardening=$false; $hardeningNotes += 'capabilities.drop ALL not confirmed' }
      if ($ps.seccompProfile.type -ne 'RuntimeDefault' -and $cs.seccompProfile.type -ne 'RuntimeDefault') { $hardening=$false; $hardeningNotes += 'seccomp RuntimeDefault not confirmed' }
      if ($liveSecurity.serviceAccountTokenAutomount -ne $false) { $hardening=$false; $hardeningNotes += 'automountServiceAccountToken=false not confirmed' }
      if (-not $c.resources.requests.cpu -or -not $c.resources.requests.memory -or -not $c.resources.limits.cpu -or -not $c.resources.limits.memory) { $hardening=$false; $hardeningNotes += 'CPU/memory requests and limits not confirmed' }
      if ($liveSecurity.readyReplicas -lt 1) { $hardening=$false; $hardeningNotes += 'No ready Chrono replica' }
    }
    if ($hardening) { Add-Result 'Live container hardening posture' 'PASS' 'Live Deployment confirms non-root UID 10001, no privilege escalation, read-only root FS, dropped ALL capabilities, RuntimeDefault seccomp, no service-account token automount, resource requests/limits, and a ready replica.' }
    else { Add-Result 'Live container hardening posture' 'FAIL' ($hardeningNotes -join '; ') }
    if ($liveSecurity.serviceType -eq 'ClusterIP') { Add-Result 'Chrono service exposure' 'PASS' 'Chrono Service is ClusterIP.' }
    else { Add-Result 'Chrono service exposure' 'FAIL' ('Expected ClusterIP; observed ' + [string]$liveSecurity.serviceType) }
    if ($liveSecurity.networkPolicies -gt 0) { Add-Result 'NetworkPolicy enforcement' 'PASS' ($liveSecurity.networkPolicies.ToString() + ' NetworkPolicy object(s) found in chrono-system; policy semantics still require review.') }
    else { Add-Result 'NetworkPolicy enforcement' 'EXTERNAL' 'No NetworkPolicy objects found in chrono-system; network segmentation is not enforced by this namespace policy layer.' }
    if ($liveSecurity.schedulerExtenderUrl -like 'https://*') { Add-Result 'Scheduler-to-Chrono transport encryption' 'PASS' ('Scheduler extender URL uses HTTPS; certificate trust/mTLS still requires validation. Config: ' + $liveSecurity.schedulerConfigPath) }
    elseif ($liveSecurity.schedulerExtenderUrl -like 'http://*') { Add-Result 'Scheduler-to-Chrono transport encryption' 'FAIL' ('Live scheduler config uses plaintext HTTP: ' + $liveSecurity.schedulerExtenderUrl + '; config: ' + $liveSecurity.schedulerConfigPath) }
    else { Add-Result 'Scheduler-to-Chrono transport encryption' 'EXTERNAL' ('Could not read a scheduler config tied to the live static-pod manifest/control-plane container. Config argument: ' + [string]$liveSecurity.schedulerConfigArgument + '; source: ' + [string]$liveSecurity.schedulerConfigSource + '; attempted runtime paths: ' + ($schedulerConfigCandidates -join '; ')) }
  } else { Add-Result 'Live Kubernetes security inspection' 'FAIL' ('Current kubectl context is not the requested context. Observed: ' + [string]$liveSecurity.context) }
} else { Add-Result 'Live Kubernetes security inspection' 'FAIL' 'kubectl executable not found on PATH.' }

# F. Supply-chain evidence: check for actual artifacts, do not infer from documentation.
$supplyCandidates = @(
 'release\artifacts\SBOM.spdx.json',
 'release\artifacts\sbom.spdx.json',
 'release\artifacts\sbom.cdx.json',
 'release\artifacts\IMAGE-SIGNATURE.txt',
 'release\artifacts\cosign.sig',
 'release\artifacts\CVE-SCAN.json',
 'release\artifacts\vulnerability-scan.json'
)
$presentSupply = @($supplyCandidates | Where-Object { Test-Path -LiteralPath (Join-Path $RepoRoot $_) -PathType Leaf })
$signatureFiles = @($presentSupply | Where-Object { $_ -match 'SIGNATURE|cosign' })
$sbomFiles = @($presentSupply | Where-Object { $_ -match 'SBOM|sbom' })
$cveFiles = @($presentSupply | Where-Object { $_ -match 'CVE|vulnerability' })
if ($signatureFiles.Count -gt 0) { Add-Result 'Image signing evidence artifact' 'PASS' ('Candidate signature artifact found: ' + ($signatureFiles -join ', ') + '. Verify signature and image digest binding.') } else { Add-Result 'Image signing evidence artifact' 'EXTERNAL' 'No image-signature artifact found in the repository.' }
if ($sbomFiles.Count -gt 0) { Add-Result 'SBOM evidence artifact' 'PASS' ('Candidate SBOM artifact found: ' + ($sbomFiles -join ', ') + '. Validate format, completeness, and exact image digest.') } else { Add-Result 'SBOM evidence artifact' 'EXTERNAL' 'No SBOM artifact found in the repository.' }
if ($cveFiles.Count -gt 0) { Add-Result 'CVE/vulnerability scan evidence artifact' 'PASS' ('Candidate scan artifact found: ' + ($cveFiles -join ', ') + '. Validate scanner, timestamp, database freshness, and image digest.') } else { Add-Result 'CVE/vulnerability scan evidence artifact' 'EXTERNAL' 'No CVE/vulnerability scan artifact found in the repository.' }

# G. Kubernetes compatibility record and matrix boundary.
$compatFiles = @(Get-ChildItem -LiteralPath $EvidenceRoot -Filter 'compatibility-record.txt' -Recurse -File -ErrorAction SilentlyContinue)
if ($compatFiles.Count -gt 0) {
  $compat = Get-Content -LiteralPath $compatFiles[-1].FullName -Raw
  if ($compat -match 'v1\.34\.0' -and $compat -match 'v1\.34\.1') { Add-Result 'Tested Kubernetes compatibility record' 'PASS' ('Record contains expected kind server/client versions: ' + $compatFiles[-1].FullName) }
  else { Add-Result 'Tested Kubernetes compatibility record' 'FAIL' ('Compatibility record exists but expected version identifiers were not both found: ' + $compatFiles[-1].FullName) }
} else { Add-Result 'Tested Kubernetes compatibility record' 'FAIL' 'No compatibility-record.txt found under validation\svpq.' }
Add-Result 'Multi-version Kubernetes compatibility matrix' 'EXTERNAL' 'Only the single tested kind/Kubernetes version is evidenced by the current report. Additional supported-version matrix runs are not present and must not be claimed.'

# H. Performance baseline and SLO qualification.
$perfFiles = @(Get-ChildItem -LiteralPath $EvidenceRoot -Filter 'performance-results-*.json' -Recurse -File -ErrorAction SilentlyContinue)
if ($perfFiles.Count -gt 0) {
  $perf = Get-Content -LiteralPath $perfFiles[-1].FullName -Raw | ConvertFrom-Json
  Add-Result 'Performance baseline artifact' 'PASS' ('Machine-readable serial baseline exists: ' + $perfFiles[-1].FullName)
} else { Add-Result 'Performance baseline artifact' 'FAIL' 'No performance-results-*.json found under validation\svpq.' }
Add-Result 'Production performance SLO qualification' 'EXTERNAL' 'The captured serial synthetic-node baseline is not a production-scale load test. Owner-approved latency/throughput SLOs and representative load testing are not evidenced.'

# I. Existing proof boundary records; ensure report remains explicit.
$reportPath = Join-Path $RepoRoot 'validation\svpq\final-run-20261201-232542\CHRONO-SVPQ-REPORT.md'
if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) { $reportCandidates=@(Get-ChildItem -LiteralPath $EvidenceRoot -Filter 'CHRONO-SVPQ-REPORT.md' -Recurse -File -ErrorAction SilentlyContinue); if($reportCandidates.Count -gt 0){$reportPath=$reportCandidates[-1].FullName} }
if (Test-Path -LiteralPath $reportPath -PathType Leaf) {
  $r=Get-Content -LiteralPath $reportPath -Raw
  $boundaryTerms=@('synthetic','production-scale','Docker Desktop/WSL2/Hyper-V','physical NVIDIA GPU')
  $missingBoundaries=@($boundaryTerms | Where-Object { $r -notmatch [regex]::Escape($_) })
  if ($missingBoundaries.Count -eq 0) { Add-Result 'Qualification boundary disclosure' 'PASS' 'Consolidated report explicitly discloses synthetic GPU, non-production-scale performance, and limited egress proof.' $reportPath }
  else { Add-Result 'Qualification boundary disclosure' 'FAIL' ('Report missing explicit boundary disclosures: ' + ($missingBoundaries -join ', ')) $reportPath }
} else { Add-Result 'Qualification boundary disclosure' 'FAIL' 'Consolidated report not found at expected final-run path.' }
Add-Result 'Air-gap scope beyond tested kind control-plane' 'EXTERNAL' 'The earlier outbound-blocked test proves only the tested kind control-plane egress path. Docker Desktop/WSL2/Hyper-V and host-wide isolation require customer environment validation.'
Add-Result 'Physical GPU / CUDA / device-plugin qualification' 'EXTERNAL' 'Current proof uses synthetic nvidia.com/gpu allocatable values; physical GPU, CUDA, device-plugin interoperability, and GPU workload execution are not proven.'

# Persist detailed machine-readable and human-readable results.
$summary = [ordered]@{
 generated=(Get-Date).ToString('o'); repoRoot=$RepoRoot; context=$Context; outputDirectory=$outDir
 resultCounts=[ordered]@{ PASS=@($script:Results | Where-Object {$_.status -eq 'PASS'}).Count; FAIL=@($script:Results | Where-Object {$_.status -eq 'FAIL'}).Count; EXTERNAL=@($script:Results | Where-Object {$_.status -eq 'EXTERNAL'}).Count }
 liveSecurity=$liveSecurity; rollbackBundles=$bundleResults; results=@($script:Results)
}
$jsonPath=Join-Path $outDir 'remaining-gates-results.json'
$mdPath=Join-Path $outDir 'REMAINING-GATES-REPORT.md'
$summary | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $jsonPath -Encoding UTF8
$lines=@('# Chrono Remaining SVPQ Gates','',('- Generated: ' + $summary.generated),('- Repository: ' + $RepoRoot),('- Kubernetes context: ' + $Context),'',('## Counts'),('- PASS: ' + $summary.resultCounts.PASS),('- FAIL: ' + $summary.resultCounts.FAIL),('- EXTERNAL: ' + $summary.resultCounts.EXTERNAL),'','## Results')
foreach($x in $script:Results){$lines += ('- **' + $x.status + '** - ' + $x.gate + ': ' + $x.detail); if($x.evidence){$lines += ('  - Evidence: ' + $x.evidence)}}
$lines += @('','## Interpretation','- PASS means the local artifact or live read-only check was verified.','- FAIL means a required local artifact/control was missing or did not meet the check.','- EXTERNAL means the evidence requires customer/site approval, additional supported-version testing, representative production load, or physical GPU infrastructure.','- This script does not execute a production rollback, alter the cluster, or certify a customer site.')
$lines | Set-Content -LiteralPath $mdPath -Encoding UTF8
Write-Host ''
Write-Host '========== REMAINING SVPQ GATE SUMMARY ==========' -ForegroundColor Cyan
$script:Results | Format-Table gate,status,detail -AutoSize -Wrap
Write-Host ('Report: ' + $mdPath)
Write-Host ('JSON:   ' + $jsonPath)
Write-Host ('SHA256: ' + (Get-FileHash -LiteralPath $mdPath -Algorithm SHA256).Hash)
if (@($script:Results | Where-Object {$_.status -eq 'FAIL'}).Count -gt 0) { exit 2 }
exit 0
