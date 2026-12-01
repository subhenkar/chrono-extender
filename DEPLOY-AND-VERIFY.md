# Chrono — Complete Deployment, Audit, Self-Test, & Operations Guide

This single guide covers copying the unified Chrono package (Parts 1–4) into `C:\ENSUC\chrono-extender`, auditing your Windows 11 environment, running local self-tests, and executing the end-to-end automated deployment.

---

## 1. Prerequisites

- **OS:** Windows 11 (PowerShell 5.1+)
- **Required for Part 1 Self-Tests:** Python 3.12+ (`python` on `PATH`)
- **Required for Full Container / Helm / Offline `kind` Deployment:**
  - Docker Desktop (running, Linux `amd64` containers)
  - `helm` (v3.x), `kubectl`, `kind`, and `git` on `PATH`
  - Elevated (Administrator) PowerShell if running outbound firewall isolation (`block-outbound-network.ps1`)

---

## 2. Step-by-Step Copy-In Procedure

Extract `chrono-complete-delivery.zip` to a temporary folder (e.g., `C:\Temp\chrono-complete-delivery`), then run in PowerShell:

```powershell
Set-Location C:\ENSUC\chrono-extender

# 1. Create a timestamped backup of existing files (incident\evidence\ is NEVER touched)
$BackupDir = ".\backup-pre-deploy-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
New-Item -ItemType Directory -Path $BackupDir | Out-Null
foreach ($Rel in @("README.md", "ENGINEERING-DECISIONS.md", "Dockerfile", "app\app.py", "incident\POSTMORTEM.md", "release\RELEASE-AND-ROLLBACK.md")) {
    if (Test-Path $Rel) {
        $Dest = Join-Path $BackupDir $Rel
        New-Item -ItemType Directory -Path (Split-Path -Parent $Dest) -Force | Out-Null
        Copy-Item $Rel $Dest -Force
    }
}

# 2. Copy the unified package into C:\ENSUC\chrono-extender
Copy-Item -Path "C:\Temp\chrono-complete-delivery\chrono-complete-delivery\*" -Destination "C:\ENSUC\chrono-extender" -Recurse -Force

# 3. Verify git status (incident\evidence\ must show zero changes)
git status --short
```

---

## 3. Step 1 — Environment Audit

Check that all required tools and repository paths are present:

```powershell
# Basic audit (Python + repo layout; warns if Docker/kind/helm are absent)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\Invoke-ChronoEnvironmentAudit.ps1

# Strict audit before full container + kind deployment
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\Invoke-ChronoEnvironmentAudit.ps1 -RequireClusterTools
```

---

## 4. Step 2 — Local Self-Test (No Docker or Kubernetes Required)

Runs all 59 Python unit/HTTP tests, starts `app/app.py` on an ephemeral port to verify `/healthz`, `/readyz`, `/filter`, and `/prioritize`, checks PowerShell AST syntax across all `.ps1` scripts, and validates YAML configs:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\Invoke-ChronoSelfTest.ps1
```

---

## 5. Step 3 — Automated End-to-End Build, Offline Bundle, & `kind` Deployment

Run from an **elevated** PowerShell window (for the reversible `Chrono-Part3-Block-Outbound` firewall check), or pass `-SkipNetworkBlock` if running non-elevated:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\Deploy-ChronoEndToEnd.ps1 `
  -Version "1.0.0" `
  -OutputDirectory ".\dist\chrono-1.0.0"
```

What `Deploy-ChronoEndToEnd.ps1` executes in sequence:
1. `Invoke-ChronoEnvironmentAudit.ps1 -RequireClusterTools`
2. `Invoke-ChronoSelfTest.ps1`
3. `build-chrono-image.ps1` & `verify-chrono-image.ps1` (non-root UID `10001`, `/healthz`, `/readyz`, `/filter`, `/prioritize`)
4. `validate-chrono-chart.ps1` (`helm lint` + 4 `helm template` scenarios saved under `rendered\`)
5. `build-offline-bundle.ps1` (packages `chrono-image.tar`, `placement-webhook-1.0.0.tgz`, configs, `bundle-manifest.json`, `SHA256SUMS`, and transfer ZIP)
6. `deploy-offline.ps1` (verifies SHA-256, starts `chrono-registry`, creates `kind` cluster with `kube-scheduler --config`, deploys Helm chart offline)
7. `block-outbound-network.ps1 -Enable` -> `run-scheduling-validation.ps1` (synthetic GPU nodes `1` vs `4`, verifies `POST /filter` + `POST /prioritize` + deterministic binding) -> `block-outbound-network.ps1 -Disable` -> `collect-validation-evidence.ps1`

---

## 6. Cleanup & Incident Evidence Hashing

```powershell
# Tear down local kind cluster and registry
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\Deploy-ChronoEndToEnd.ps1 -Cleanup

# Compute read-only SHA-256 checksums for immutable incident\evidence\*
Get-ChildItem .\incident\evidence -File | Sort-Object Name | ForEach-Object {
    [PSCustomObject]@{ File = $_.Name; Bytes = $_.Length; SHA256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() }
} | Format-Table -AutoSize
```

---

## 7. Production Rollout & Rollback References

- **Runbooks:** `runbooks\PRE-INSTALLATION-CHECKLIST.md`, `runbooks\DEPLOYMENT.md`, `runbooks\UPGRADE.md`, `runbooks\ROLLBACK.md`
- **v1.1 Release & Change Board:** `release\RELEASE-AND-ROLLBACK.md`, `release\V1.1-RELEASE-CHECKLIST.md`, `release\V1.1-ROLLBACK-PLAN.md`, `release\CUSTOMER-CHANGE-BOARD-PACK.md`
- **Incident Postmortem:** `incident\POSTMORTEM.md` & `incident\evidence-inventory.md`
