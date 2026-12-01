# CHRONO — PART 3 DELIVERY REPORT

**Document ID:** CHRONO-DELIVERY-P3  
**Date:** 1 December 2026  
**Release Version:** 1.0.0  
**Target Repository Root:** `C:\ENSUC\chrono-extender`  

---

## 1. Executive Summary

Part 3 delivers the complete connected-side offline bundle builder, SHA-256 integrity verification, local `kind` + `chrono-registry` bootstrap, `kube-scheduler` `--config` activation via `kubeadmConfigPatches`, synthetic GPU node fixtures, outbound-network isolation scripts, and evidence collection tooling.

---

## 2. Exact Part 1 / Part 2 Source Versions Used

- **Part 1 (`app/app.py`, `app/chrono/*`):** `1.0.0` (59/59 unit/integration tests passing)
- **Part 2 (`Dockerfile`, `helm/placement-webhook/`, `scheduler/`):** `1.0.0` (`chrono/placement-webhook:1.0.0`, `Chart.yaml` `1.0.0`)

---

## 3. Git Commit and Working-Tree State

Delivered as a standalone `CHRONO-PART3-DELIVERY-v1.0.0.zip` package outside the target Windows Git repository; no commits were made.

---

## 4. Files Created, Replaced, or Modified

| Package Path | Repository Destination | Classification |
| :--- | :--- | :--- |
| `changed-files/README.md` | `C:\ENSUC\chrono-extender\README.md` | Replacement |
| `changed-files/offline/README.md` | `C:\ENSUC\chrono-extender\offline\README.md` | New |
| `changed-files/offline/config/kind-config.yaml` | `C:\ENSUC\chrono-extender\offline\config\kind-config.yaml` | New |
| `changed-files/offline/config/kube-scheduler-config.yaml` | `C:\ENSUC\chrono-extender\offline\config\kube-scheduler-config.yaml` | New |
| `changed-files/offline/scripts/verify-bundle.ps1` | `C:\ENSUC\chrono-extender\offline\scripts\verify-bundle.ps1` | New |
| `changed-files/offline/scripts/load-image.ps1` | `C:\ENSUC\chrono-extender\offline\scripts\load-image.ps1` | New |
| `changed-files/offline/scripts/create-kind-cluster.ps1` | `C:\ENSUC\chrono-extender\offline\scripts\create-kind-cluster.ps1` | New |
| `changed-files/offline/scripts/deploy-chrono-offline.ps1` | `C:\ENSUC\chrono-extender\offline\scripts\deploy-chrono-offline.ps1` | New |
| `changed-files/offline/scripts/block-outbound-network.ps1` | `C:\ENSUC\chrono-extender\offline\scripts\block-outbound-network.ps1` | New |
| `changed-files/offline/scripts/run-scheduling-validation.ps1` | `C:\ENSUC\chrono-extender\offline\scripts\run-scheduling-validation.ps1` | New |
| `changed-files/offline/scripts/collect-validation-evidence.ps1` | `C:\ENSUC\chrono-extender\offline\scripts\collect-validation-evidence.ps1` | New |
| `changed-files/offline/evidence/.gitkeep` | `C:\ENSUC\chrono-extender\offline\evidence\.gitkeep` | New |
| `changed-files/offline/evidence/README.md` | `C:\ENSUC\chrono-extender\offline\evidence\README.md` | New |
| `changed-files/scripts/build-offline-bundle.ps1` | `C:\ENSUC\chrono-extender\scripts\build-offline-bundle.ps1` | Replacement |
| `changed-files/scripts/verify-offline-bundle.ps1` | `C:\ENSUC\chrono-extender\scripts\verify-offline-bundle.ps1` | Replacement |
| `changed-files/scripts/deploy-offline.ps1` | `C:\ENSUC\chrono-extender\scripts\deploy-offline.ps1` | Replacement |
| `changed-files/scripts/validate-local-cluster.ps1` | `C:\ENSUC\chrono-extender\scripts\validate-local-cluster.ps1` | Replacement |
| `changed-files/tests/integration/README.md` | `C:\ENSUC\chrono-extender\tests\integration\README.md` | New |
| `changed-files/tests/integration/manifests/test-namespace.yaml` | `C:\ENSUC\chrono-extender\tests\integration\manifests\test-namespace.yaml` | New |
| `changed-files/tests/integration/manifests/synthetic-gpu-node.yaml` | `C:\ENSUC\chrono-extender\tests\integration\manifests\synthetic-gpu-node.yaml` | New |
| `changed-files/tests/integration/manifests/gpu-workload.yaml` | `C:\ENSUC\chrono-extender\tests\integration\manifests\gpu-workload.yaml` | New |
| `changed-files/tests/integration/scripts/prepare-synthetic-gpu-capacity.ps1` | `C:\ENSUC\chrono-extender\tests\integration\scripts\prepare-synthetic-gpu-capacity.ps1` | New |
| `changed-files/tests/integration/scripts/assert-extender-invocation.ps1` | `C:\ENSUC\chrono-extender\tests\integration\scripts\assert-extender-invocation.ps1` | New |
| `changed-files/tests/integration/scripts/assert-scheduling-result.ps1` | `C:\ENSUC\chrono-extender\tests\integration\scripts\assert-scheduling-result.ps1` | New |
| `changed-files/rendered/README.md` | `C:\ENSUC\chrono-extender\rendered\README.md` | New |

---

## 5. Image Name, Tag, Image ID, Digest, and Platform

- **Image reference:** `chrono/placement-webhook:1.0.0` (local registry target: `localhost:5001/chrono/placement-webhook:1.0.0`)
- **Platform:** `linux/amd64`
- **Image ID / Digest:** `NOT RUN` (Docker Engine unavailable in build sandbox; captured dynamically by `build-offline-bundle.ps1` into `bundle-manifest.json`).

---

## 6. Helm Chart Name / Version / `appVersion`

- `placement-webhook` / `1.0.0` / `"1.0.0"`

---

## 7. Bundle Contents and Archive Size

`build-offline-bundle.ps1` assembles `images/chrono-image.tar`, optional `images/registry-image.tar`, `charts/placement-webhook-1.0.0.tgz`, `config/kind-config.yaml`, `config/kube-scheduler-config.yaml`, `scripts/*`, `README.md`, `bundle-manifest.json`, and `SHA256SUMS`, then compresses to `dist/chrono-1.0.0.zip`. Archive size is recorded upon execution on the Windows workstation.

---

## 8. Bundle Manifest and Checksum Verification Results

- **Status:** `NOT RUN` (requires `build-offline-bundle.ps1` on Windows workstation with Docker + Helm).

---

## 9. `kind` and Kubernetes Versions

- Configured node image in `offline/config/kind-config.yaml`: `kindest/node:v1.34.0` (1 control-plane, 2 workers).

---

## 10. Scheduler Activation Method and Evidence

`create-kind-cluster.ps1` mounts `offline/config/kube-scheduler-config.yaml` into the control-plane container at `/etc/kubernetes/chrono-scheduler-config.yaml` via `extraMounts`, and `kind-config.yaml` uses `kubeadmConfigPatches` (`ClusterConfiguration.scheduler.extraArgs.config` and `extraVolumes`) to launch `kube-scheduler` with `--config=/etc/kubernetes/chrono-scheduler-config.yaml`.

---

## 11. Synthetic GPU Fixture Design

`prepare-synthetic-gpu-capacity.ps1` patches node status via `kubectl patch node ... --subresource=status`:
- `chrono-part3-worker`: `nvidia.com/gpu: "1"`
- `chrono-part3-worker2`: `nvidia.com/gpu: "4"`

No physical GPU or device plugin is present; pod binding proves scheduling/binding only, not physical GPU execution.

---

## 12. Exact Scheduling Scenarios and Expected/Actual Node Selection

- **Scenario 1 (1-GPU pod, `gpu-workload.yaml`):** Expected node `chrono-part3-worker` (score 10 under `capacity-binpack`). **Status:** `NOT RUN`.
- **Scenario 2 (Determinism repeat):** Expected node `chrono-part3-worker`. **Status:** `NOT RUN`.

---

## 13. Evidence of Filter / Prioritize Invocation

`deploy-chrono-offline.ps1` sets `extender.logLevel=DEBUG`, and `assert-extender-invocation.ps1` verifies `POST /filter status=200` and `POST /prioritize status=200` in Chrono pod logs. **Status:** `NOT RUN`.

---

## 14. Outbound-Network-Blocked Test Method and Results

`offline/scripts/block-outbound-network.ps1` (`-Enable` / `-Disable`) creates/removes a uniquely named Windows Firewall rule (`Chrono-Part3-Block-Outbound`) blocking public IP ranges while preserving loopback and RFC1918 local networks. **Status:** `NOT RUN` (requires elevated PowerShell on Windows 11).

---

## 15. Exact Commands Executed in Build Sandbox

- `python3 -B -c "..."` — PyYAML parse check on all 5 Part 3 YAML files (`kind-config.yaml`, `kube-scheduler-config.yaml`, `test-namespace.yaml`, `synthetic-gpu-node.yaml`, `gpu-workload.yaml`): **PASS** (5/5 valid YAML).

---

## 16. Test Results with Pass / Fail Status

| Assertion Range | Status | Blocker / Notes |
| :--- | :--- | :--- |
| `P3-01` .. `P3-22` | `NOT RUN` | Docker Engine, `kind`, `helm`, and `kubectl` are not installed in the Linux build sandbox. |

---

## 17. Known Limitations and Uncompleted Items

- Live `kind` cluster creation, local registry push, Helm packaging, outbound firewall blocking, and `kube-scheduler`-to-Chrono validation have not been executed yet; run the commands in Section 19 on the Windows 11 workstation.
- Synthetic GPU tests never prove physical GPU execution.

---

## 18. Proposed Updates to `ENGINEERING-DECISIONS.md`

Record in `ENGINEERING-DECISIONS.md`:
1. `kind` scheduler activation uses `extraMounts` + `kubeadmConfigPatches` (`--config=/etc/kubernetes/chrono-scheduler-config.yaml`) on `kindest/node:v1.34.0`.
2. Synthetic GPU test fixtures use `kubectl patch node --subresource=status` (`1` vs `4` GPUs) and `localhost:5001/chrono/placement-webhook:1.0.0` for the test pod image to avoid external pulls.
3. Outbound network isolation uses uniquely named Windows Firewall rule `Chrono-Part3-Block-Outbound` excluding loopback/RFC1918 ranges.

---

## 19. Exact Copy-In and Validation Instructions

```powershell
Set-Location C:\ENSUC\chrono-extender

# 1. Backup existing files before replacement
$BackupDir = ".\backup-part3-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
New-Item -ItemType Directory -Path $BackupDir | Out-Null
foreach ($Rel in @("README.md", "scripts\build-offline-bundle.ps1", "scripts\verify-offline-bundle.ps1", "scripts\deploy-offline.ps1", "scripts\validate-local-cluster.ps1")) {
    if (Test-Path $Rel) {
        $Dest = Join-Path $BackupDir $Rel
        New-Item -ItemType Directory -Path (Split-Path -Parent $Dest) -Force | Out-Null
        Copy-Item $Rel $Dest -Force
    }
}

# 2. Copy extracted changed-files\* into C:\ENSUC\chrono-extender
# Copy-Item -Path "<extracted>\changed-files\*" -Destination "C:\ENSUC\chrono-extender" -Recurse -Force
git status --short

# 3. Execute Part 3 validation
.\scripts\build-offline-bundle.ps1 -Version "1.0.0" -OutputDirectory ".\dist\chrono-1.0.0"
.\scripts\verify-offline-bundle.ps1 -BundlePath ".\dist\chrono-1.0.0"
.\scripts\deploy-offline.ps1 -BundlePath ".\dist\chrono-1.0.0"

# From elevated PowerShell:
.\offline\scripts\block-outbound-network.ps1 -Enable
try {
    .\offline\scripts\run-scheduling-validation.ps1 -BundlePath ".\dist\chrono-1.0.0"
}
finally {
    .\offline\scripts\block-outbound-network.ps1 -Disable
}

.\offline\scripts\collect-validation-evidence.ps1 -OutputDirectory ".\offline\evidence"
.\scripts\validate-local-cluster.ps1 -Cleanup
```

---

## 20. Rollback Instructions

1. Run `.\scripts\validate-local-cluster.ps1 -Cleanup` and (if needed) `.\offline\scripts\block-outbound-network.ps1 -Disable`.
2. Restore replaced files from `$BackupDir` and remove newly added `offline\` and `tests\integration\` directories if reverting Part 3.
