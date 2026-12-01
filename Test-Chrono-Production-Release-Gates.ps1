#requires -Version 5.1
<#
Chrono production-release gate verification (read-only)
Checks:
  1. Live kube-scheduler extender transport configuration and TLS material.
  2. NetworkPolicy presence/scope plus supply-chain evidence and locally available scanners.
  3. Customer change approval and onsite rollback-rehearsal evidence.
No cluster resources, firewall rules, deployments, images, or files are modified.
Generated evidence is written under validation\svpq\production-release-gates-<timestamp>.
#>

[CmdletBinding()]
param(
    [string]$ExpectedContext = "kind-chrono-part3",
    [string]$Namespace = "chrono-system",
    [string]$Image = "chrono/placement-webhook:1.0.0-contractfix1"
)

$ErrorActionPreference = "Continue"
$repo = (Get-Location).Path
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$outDir = Join-Path $repo "validation\svpq\production-release-gates-$stamp"
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$script:Results = New-Object System.Collections.Generic.List[object]
$script:Evidence = New-Object System.Collections.Generic.List[string]

function Add-Result {
    param([string]$Gate,[string]$Status,[string]$Detail)
    $script:Results.Add([pscustomobject]@{ gate=$Gate; status=$Status; detail=$Detail }) | Out-Null
    Write-Host ("[{0}] {1} - {2}" -f $Status,$Gate,$Detail)
}
function Invoke-Capture {
    param([string]$Exe,[string[]]$Arguments)
    try {
        $lines = @(& $Exe @Arguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        return [pscustomobject]@{ ExitCode=$code; Text=($lines -join "`n"); Lines=$lines }
    } catch {
        return [pscustomobject]@{ ExitCode=999; Text=$_.Exception.Message; Lines=@($_.Exception.Message) }
    }
}
function Save-Evidence {
    param([string]$Name,[string]$Content)
    $path = Join-Path $outDir $Name
    Set-Content -LiteralPath $path -Value $Content -Encoding UTF8
    $script:Evidence.Add($path) | Out-Null
    return $path
}
function Find-Files {
    param([string[]]$Patterns)
    $found = @()
    foreach ($pattern in $Patterns) {
        $found += Get-ChildItem -LiteralPath $repo -Recurse -File -Filter $pattern -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch '\\(node_modules|\.git|\.venv|venv)\\' }
    }
    return @($found | Sort-Object FullName -Unique)
}

Write-Host "CHRONO PRODUCTION-RELEASE GATES - READ ONLY"
Write-Host "Repository: $repo"
Write-Host "Expected context: $ExpectedContext"
Write-Host "Output: $outDir"
Write-Host ""

# Preflight
$kubectl = Get-Command kubectl -ErrorAction SilentlyContinue
$docker = Get-Command docker -ErrorAction SilentlyContinue
if (-not $kubectl -or -not $docker) {
    Add-Result "Tool preflight" "FAIL" "kubectl and docker must both be available on PATH."
} else {
    $ctx = Invoke-Capture "kubectl" @("config","current-context")
    if ($ctx.ExitCode -eq 0 -and $ctx.Text.Trim() -eq $ExpectedContext) {
        Add-Result "Kubernetes context safety" "PASS" "Current context is $ExpectedContext."
    } else {
        Add-Result "Kubernetes context safety" "FAIL" "Expected $ExpectedContext; observed '$($ctx.Text.Trim())'. No cluster mutations were made."
    }
}

# 1. Live scheduler transport
$manifest = $null
$configText = $null
$cpName = $null
if ($docker) {
    $containers = Invoke-Capture "docker" @("ps","--format","{{.Names}}")
    $cpName = @($containers.Lines | Where-Object { $_ -match 'control-plane$' } | Select-Object -First 1)[0]
    if ($cpName) {
        $manifestResult = Invoke-Capture "docker" @("exec",$cpName,"cat","/etc/kubernetes/manifests/kube-scheduler.yaml")
        if ($manifestResult.ExitCode -eq 0) {
            $manifest = $manifestResult.Text
            Save-Evidence "live-kube-scheduler-manifest.yaml" $manifest | Out-Null
            $argMatch = [regex]::Match($manifest,'(?m)^\s*-\s*--config=([^\s''"]+)')
            if (-not $argMatch.Success) {
                $argMatch = [regex]::Match($manifest,'(?m)--config=([^\s''"]+)')
            }
            if ($argMatch.Success) {
                $configPath = $argMatch.Groups[1].Value.Trim()
                $cfg = Invoke-Capture "docker" @("exec",$cpName,"cat",$configPath)
                if ($cfg.ExitCode -eq 0) {
                    $configText = $cfg.Text
                    Save-Evidence "scheduler-config-observed.yaml" $configText | Out-Null
                    $urlMatch = [regex]::Match($configText,'(?m)^\s*(?:-\s*)?urlPrefix:\s*["'']?(https?://[^"''\s]+)')
                    if ($urlMatch.Success) {
                        $url = $urlMatch.Groups[1].Value.TrimEnd("'","""")
                        if ($url -match '^https://') {
                            Add-Result "Scheduler-to-Chrono transport" "PASS" "Live scheduler config uses HTTPS: $url"
                            $tlsBlock = [regex]::Match($configText,'(?ms)^\s*tlsConfig:\s*(.*?)(?=^\s{4,}[A-Za-z][A-Za-z0-9]*:|\z)')
                            if ($tlsBlock.Success) {
                                $tlsText = $tlsBlock.Groups[1].Value
                                $tlsPaths = [regex]::Matches($tlsText,'(?m)^\s*(certFile|keyFile|caFile):\s*["'']?([^"''\s]+)')
                                if ($tlsPaths.Count -gt 0) {
                                    $missing = @()
                                    foreach ($m in $tlsPaths) {
                                        $path = $m.Groups[2].Value
                                        $test = Invoke-Capture "docker" @("exec",$cpName,"sh","-c","test -s '$path'")
                                        if ($test.ExitCode -ne 0) { $missing += "$($m.Groups[1].Value)=$path" }
                                    }
                                    if ($missing.Count -eq 0) {
                                        Add-Result "Scheduler TLS material" "PASS" "Configured TLS file paths exist and are non-empty in the control-plane container."
                                    } else {
                                        Add-Result "Scheduler TLS material" "FAIL" ("Missing/empty TLS files: " + ($missing -join "; "))
                                    }
                                } else {
                                    Add-Result "Scheduler TLS material" "EXTERNAL" "HTTPS is configured but no certFile/keyFile/caFile entries were parsed; verify trust and peer authentication."
                                }
                            } else {
                                Add-Result "Scheduler TLS material" "EXTERNAL" "HTTPS is configured; no tlsConfig block was parsed. Confirm server certificate validation and peer identity."
                            }
                        } else {
                            Add-Result "Scheduler-to-Chrono transport" "FAIL" "Live scheduler config uses plaintext HTTP: $url"
                        }
                    } else {
                        Add-Result "Scheduler-to-Chrono transport" "FAIL" "Live scheduler config was read but no extender urlPrefix could be parsed."
                    }
                } else {
                    Add-Result "Scheduler config retrieval" "FAIL" "Scheduler manifest points to $configPath but config could not be read: $($cfg.Text)"
                }
            } else {
                Add-Result "Scheduler config retrieval" "FAIL" "Live scheduler manifest did not expose a --config argument."
            }
        } else {
            Add-Result "Scheduler config retrieval" "FAIL" "Could not read live static-pod manifest: $($manifestResult.Text)"
        }
    } else {
        Add-Result "Scheduler config retrieval" "FAIL" "Could not discover a running kind control-plane container."
    }
}
if ($manifest) { Save-Evidence "scheduler-discovery.txt" ("Control plane: $cpName`nManifest: /etc/kubernetes/manifests/kube-scheduler.yaml") | Out-Null }

# 2. NetworkPolicy presence and scope
if ($kubectl) {
    $np = Invoke-Capture "kubectl" @("--context",$ExpectedContext,"get","networkpolicy","-n",$Namespace,"-o","yaml")
    Save-Evidence "networkpolicies-chrono-system.yaml" $np.Text | Out-Null
    $npCount = ([regex]::Matches($np.Text,'(?m)^kind:\s*NetworkPolicy\s*$')).Count
    if ($np.ExitCode -eq 0 -and $np.Text -notmatch 'No resources found' -and $npCount -gt 0) {
        Add-Result "NetworkPolicy objects" "PASS" "$npCount NetworkPolicy object(s) found in namespace $Namespace. Presence is verified; effective enforcement still needs dataplane tests."
        Add-Result "NetworkPolicy enforcement test" "EXTERNAL" "This read-only audit does not create test pods or mutate network policy. Validate allowed scheduler/API/Chrono flows and denied lateral/egress flows in the target CNI."
    } elseif ($np.ExitCode -eq 0) {
        Add-Result "NetworkPolicy objects" "FAIL" "No NetworkPolicy objects found in namespace $Namespace."
    } else {
        Add-Result "NetworkPolicy objects" "FAIL" "kubectl could not list NetworkPolicies: $($np.Text)"
    }
}

# Supply-chain evidence inventory
$sigFiles = Find-Files @("*.sig","*.sigstore","*.bundle","*.pem","*.crt","*.pub","*.cosign")
$sbomFiles = Find-Files @("*sbom*.json","*sbom*.xml","*.spdx","*.spdx.json","*.cdx.json","*cyclonedx*")
$vulnFiles = Find-Files @("*trivy*.json","*grype*.json","*vulnerability*.json","*cve*.json","*scan*.sarif","*.sarif")
$inventory = @(
    "SIGNATURE / KEY / BUNDLE FILES"
    ($sigFiles | ForEach-Object { $_.FullName })
    ""
    "SBOM FILES"
    ($sbomFiles | ForEach-Object { $_.FullName })
    ""
    "VULNERABILITY SCAN FILES"
    ($vulnFiles | ForEach-Object { $_.FullName })
) -join "`n"
Save-Evidence "supply-chain-artifact-inventory.txt" $inventory | Out-Null

$cosign = Get-Command cosign -ErrorAction SilentlyContinue
$syft = Get-Command syft -ErrorAction SilentlyContinue
$trivy = Get-Command trivy -ErrorAction SilentlyContinue
$grype = Get-Command grype -ErrorAction SilentlyContinue

if ($cosign) {
    $verify = Invoke-Capture "cosign" @("verify",$Image)
    Save-Evidence "cosign-verify-output.txt" $verify.Text | Out-Null
    if ($verify.ExitCode -eq 0) {
        Add-Result "Container image signature" "PASS" "cosign verify succeeded for $Image."
    } else {
        Add-Result "Container image signature" "EXTERNAL" "cosign is installed, but keyless/key-based verification did not succeed. Review cosign-verify-output.txt and verify using the release trust policy."
    }
} elseif ($sigFiles.Count -gt 0) {
    Add-Result "Container image signature" "EXTERNAL" "Signature/key-like artifacts exist, but cosign is unavailable; cryptographic verification was not performed."
} else {
    Add-Result "Container image signature" "EXTERNAL" "No signature evidence found and cosign is not installed."
}

if ($sbomFiles.Count -gt 0) {
    Add-Result "SBOM evidence" "PASS" "$($sbomFiles.Count) SBOM candidate file(s) found. Confirm they describe the exact deployed image digest."
} elseif ($syft) {
    $sb = Invoke-Capture "syft" @($Image,"-o","spdx-json")
    Save-Evidence "generated-sbom.spdx.json" $sb.Text | Out-Null
    if ($sb.ExitCode -eq 0 -and $sb.Text.Length -gt 50) {
        Add-Result "SBOM generation" "PASS" "Syft generated an SBOM for $Image; review and archive generated-sbom.spdx.json."
    } else {
        Add-Result "SBOM generation" "FAIL" "Syft was present but failed: $($sb.Text)"
    }
} else {
    Add-Result "SBOM evidence" "EXTERNAL" "No SBOM artifact found and syft is not installed; generation was not possible."
}

$scanner = $null
$scanResult = $null
if ($trivy) {
    $scanner = "trivy"
    $scanResult = Invoke-Capture "trivy" @("image","--format","json","--scanners","vuln","$Image")
} elseif ($grype) {
    $scanner = "grype"
    $scanResult = Invoke-Capture "grype" @("$Image","-o","json")
}
if ($scanner) {
    Save-Evidence "$scanner-image-scan.json" $scanResult.Text | Out-Null
    if ($scanResult.ExitCode -eq 0) {
        Add-Result "Image vulnerability scan" "PASS" "$scanner completed a scan of $Image. Review findings and record remediation/acceptance; scan completion is not equivalent to zero vulnerabilities."
    } else {
        Add-Result "Image vulnerability scan" "FAIL" "$scanner scan failed: $($scanResult.Text)"
    }
} elseif ($vulnFiles.Count -gt 0) {
    Add-Result "Image vulnerability scan" "PASS" "$($vulnFiles.Count) prior scan artifact(s) found. Verify image digest, scan date and remediation status."
} else {
    Add-Result "Image vulnerability scan" "EXTERNAL" "No scan artifact found and neither trivy nor grype is installed."
}

# 3. Customer change approval and onsite rollback rehearsal
$approvalCandidates = Find-Files @("*CHANGE*BOARD*.md","*CHANGE*APPROV*.pdf","*CAB*.pdf","*APPROVAL*.pdf","*CHANGE*BOARD*.docx")
$rehearsalCandidates = Find-Files @("*rollback*rehearsal*","*rollback*exercise*","*rollback*validation*","*rollback*onsite*")
$approvalText = @()
foreach ($f in $approvalCandidates | Where-Object { $_.Extension -in @(".md",".txt",".log",".yaml",".yml") }) {
    $approvalText += "FILE: $($f.FullName)"
    $approvalText += Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
}
$approvalJoined = $approvalText -join "`n"
Save-Evidence "customer-approval-candidate-review.txt" ($approvalJoined + "`n`nCANDIDATE FILES:`n" + (($approvalCandidates | ForEach-Object FullName) -join "`n")) | Out-Null

if ($approvalCandidates.Count -eq 0) {
    Add-Result "Customer change approval" "EXTERNAL" "No candidate approval/change-board artifact found. Customer approval must be obtained and retained."
} elseif ($approvalJoined -match '(?i)\b(approved|approval granted|authorized|accepted)\b' -and
          $approvalJoined -match '(?i)(approver|change\s*(id|ticket|record)|approval\s*date|signature)') {
    Add-Result "Customer change approval" "EXTERNAL" "Approval-like wording and metadata found in candidate files. A human must authenticate the approver, signature, approval record and applicability to this release."
} else {
    Add-Result "Customer change approval" "EXTERNAL" "Candidate approval file(s) exist, but machine inspection did not establish an authenticated approval record."
}

if ($rehearsalCandidates.Count -eq 0) {
    Add-Result "Onsite rollback rehearsal" "EXTERNAL" "No dedicated rollback rehearsal/exercise evidence file found. A customer/site rehearsal and signed outcome record are required."
} else {
    Add-Result "Onsite rollback rehearsal" "EXTERNAL" "$($rehearsalCandidates.Count) candidate rehearsal file(s) found. Verify date, site, release/image digest, operator, outcome, recovery time, data integrity and customer witness/sign-off."
}
Save-Evidence "rollback-rehearsal-candidate-inventory.txt" (($rehearsalCandidates | ForEach-Object FullName) -join "`n") | Out-Null

# Summary/report
$pass = @($script:Results | Where-Object status -eq "PASS").Count
$fail = @($script:Results | Where-Object status -eq "FAIL").Count
$external = @($script:Results | Where-Object status -eq "EXTERNAL").Count
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("# Chrono Production Release Gate Report")
$lines.Add("")
$lines.Add("- Generated: $(Get-Date -Format o)")
$lines.Add("- Repository: $repo")
$lines.Add("- Context: $ExpectedContext")
$lines.Add("- Image under review: $Image")
$lines.Add("- PASS: $pass")
$lines.Add("- FAIL: $fail")
$lines.Add("- EXTERNAL: $external")
$lines.Add("")
$lines.Add("| Gate | Status | Detail |")
$lines.Add("|---|---|---|")
foreach ($r in $script:Results) {
    $d = ($r.detail -replace '\|','/') -replace "`r?`n"," "
    $lines.Add("| $($r.gate) | $($r.status) | $d |")
}
$lines.Add("")
$lines.Add("## Evidence files")
foreach ($e in $script:Evidence) { $lines.Add("- $e") }
$lines.Add("")
$lines.Add("## Interpretation")
$lines.Add("- PASS means the specific local artifact/configuration check succeeded; it does not automatically prove customer acceptance.")
$lines.Add("- FAIL means a local required control was absent, misconfigured or could not be read.")
$lines.Add("- EXTERNAL means human/customer validation, a trust-policy decision, or a dataplane/onsite test remains necessary.")
$lines.Add("- This script is read-only. It does not create NetworkPolicies, install scanners, sign images, approve changes or perform a rollback.")
$report = Join-Path $outDir "PRODUCTION-RELEASE-GATES-REPORT.md"
Set-Content -LiteralPath $report -Value $lines -Encoding UTF8
$json = Join-Path $outDir "production-release-gates-results.json"
$payload = [ordered]@{
    generated  = (Get-Date -Format o)
    repository = $repo
    context    = $ExpectedContext
    image      = $Image
    counts     = [ordered]@{ PASS = $pass; FAIL = $fail; EXTERNAL = $external }
    results    = @($script:Results.ToArray())
    evidence   = @($script:Evidence.ToArray())
}
$payload | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $json -Encoding UTF8
$hash = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash

Write-Host ""
Write-Host "========== PRODUCTION RELEASE GATE SUMMARY =========="
$script:Results | Format-Table gate,status,detail -AutoSize -Wrap
Write-Host "Report: $report"
Write-Host "JSON:   $json"
Write-Host "SHA256: $hash"
Write-Host ""
if ($fail -gt 0) { Write-Host "LOCAL RELEASE CONTROLS FAILED. Do not claim production qualification."; exit 2 }
if ($external -gt 0) { Write-Host "LOCAL CHECKS COMPLETED; EXTERNAL/HUMAN QUALIFICATION REMAINS."; exit 1 }
Write-Host "ALL CHECKED LOCAL GATES PASSED. Customer/site acceptance still governs release."
exit 0
