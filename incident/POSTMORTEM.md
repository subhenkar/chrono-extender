# Chrono Incident Postmortem (Evidence-Only Record)

> **Evidence Boundary Notice:** The original incident evidence files under `C:\ENSUC\chrono-extender\incident\evidence\` (`ALERT.txt`, `cron.log`, `dcgm.log`, `deploy.log`, `describe-extender.txt`, `events.log`, `extender.log`, `kubelet-worker-2.log`, `kubelet-worker-3.log`, `metrics.txt`, `scheduler.log`) were **not attached or accessible** in the Part 4 build sandbox. Per Section 8.4 of `CHRONO-PART4-DEVELOPER-HANDOVER-v1.md`, no timestamps, log lines, SHA-256 hashes, root causes, or impact figures have been fabricated. All evidence-dependent conclusions below are marked **Unknown / Not evidenced** until populated directly from `C:\ENSUC\chrono-extender\incident\evidence\`.

## 1. Incident Summary

- **Status:** **Unknown** (pending inspection of `C:\ENSUC\chrono-extender\incident\evidence\*`).
- **Confirmed Baseline Fact:** Repository baseline includes 11 immutable incident evidence files under `incident/evidence/` and a known release-control gap that the onsite rollback artifact was missing.

## 2. Impact

- **Affected workloads, duration, and customer impact:** **Unknown / Not evidenced** in build sandbox.

## 3. Detection and Alerting

- **Source:** `incident/evidence/ALERT.txt` (contents **Not evidenced** in build sandbox).

## 4. Timeline

| UTC Timestamp | Source File & Locator | Observation | Classification |
| :--- | :--- | :--- | :--- |
| *Pending local inspection* | `incident/evidence/ALERT.txt`, `events.log`, `deploy.log`, `scheduler.log`, `extender.log` | Populate verbatim timestamps and line numbers from `C:\ENSUC\chrono-extender\incident\evidence\*` | **Unknown** |

## 5. Observed Symptoms

- **Unknown / Not evidenced** in build sandbox (requires inspection of `events.log`, `extender.log`, `scheduler.log`, `kubelet-worker-2.log`, `kubelet-worker-3.log`, `dcgm.log`, `metrics.txt`).

## 6. Confirmed Technical Facts

- **Confirmed:** Original evidence files under `incident/evidence/` were not modified in Parts 1–4.
- **Confirmed (from project baseline):** The onsite rollback artifact was missing during the prior incident/release baseline (`CHRONO-PART4-DEVELOPER-HANDOVER-v1.md` Section 10.4).

## 7. Root Cause

- **Unknown / Not evidenced** in build sandbox. Must only be populated with facts directly established by `incident/evidence/*`.

## 8. Contributing Factors

- **Confirmed (release-control gap):** Missing onsite rollback artifact at target site.
- **Technical contributing factors from logs:** **Unknown / Not evidenced** in build sandbox.

## 9. What Worked

- **Unknown / Not evidenced** in build sandbox.

## 10. What Did Not Work

- **Confirmed (release-control gap):** Onsite rollback artifact was unavailable.
- **Runtime/cluster behavior:** **Unknown / Not evidenced** in build sandbox.

## 11. Detection and Response Gaps

- **Confirmed (observability boundary):** Chrono v1.0.0 exposes `/healthz`, `/readyz`, and `stderr` logs, with no built-in Prometheus `/metrics` endpoint.
- **Log-specific detection gaps:** **Unknown / Not evidenced** in build sandbox.

## 12. Corrective Actions

| Action ID | Description | Evidence-Based Reason | Priority | Proposed Owner Role | Verification Method | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `CA-01` | Enforce hard onsite rollback artifact gate before any rollout | Missing onsite rollback artifact recorded in baseline | High | Release Engineer / Platform Operator | `verify-offline-bundle.ps1` on rollback package at target site | **In progress** (gate documented in `V1.1-ROLLBACK-PLAN.md`; onsite verification pending) |
| `CA-02` | Enforce dual-track rollback (Helm + `kube-scheduler` `--config`) | `helm rollback` alone does not revert host-mounted scheduler config | High | Kubernetes Administrator | `runbooks/ROLLBACK.md` execution check | **Proposed** |
| `CA-03` | Complete log-backed timeline & root cause from `incident/evidence/*` | Source evidence files reside on owner workstation | High | Service Owner | Populate Section 4 & Section 7 with exact line citations | **Proposed** |

## 13. Preventive Actions

| Action ID | Description | Evidence-Based Reason | Priority | Proposed Owner Role | Verification Method | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `PA-01` | Require `CUSTOMER-CHANGE-BOARD-PACK.md` sign-off before v1.1 rollout | Formalize maintenance window, thresholds, and rollback authority | High | Customer Change Approver | Signed change pack in release record | **Proposed** |

## 14. Residual Risks and Unknowns

- Incident root cause, exact duration, affected pod count, and DCGM/kubelet behavior remain **Unknown** until `C:\ENSUC\chrono-extender\incident\evidence\*` is inspected locally.

## 15. Evidence Index and Checksums

See `incident/evidence-inventory.md` for the exact baseline file list and PowerShell command to compute SHA-256 digests locally without modifying the originals.
