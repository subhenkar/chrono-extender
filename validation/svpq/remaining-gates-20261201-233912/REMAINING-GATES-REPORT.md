# Chrono Remaining SVPQ Gates

- Generated: 2026-12-01T23:39:17.9446715+05:30
- Repository: C:\ENSUC\chrono-extender
- Kubernetes context: kind-chrono-part3

## Counts
- PASS: 9
- FAIL: 0
- EXTERNAL: 10

## Results
- **PASS** - Runbook/document inventory: All 16 expected documents are present.
  - Evidence: runbooks\PRE-INSTALLATION-CHECKLIST.md; runbooks\DEPLOYMENT.md; runbooks\POST-DEPLOYMENT-VALIDATION.md; runbooks\HEALTH-AND-DIAGNOSTICS.md; runbooks\SCHEDULING-INVESTIGATION.md; runbooks\INCIDENT-RESPONSE.md; runbooks\RECOVERY-AND-RECONCILIATION.md; runbooks\UPGRADE.md; runbooks\ROLLBACK.md; release\RELEASE-AND-ROLLBACK.md; release\V1.1-RELEASE-CHECKLIST.md; release\V1.1-ROLLBACK-PLAN.md; release\artifacts\README.md; docs\SECURITY-OPERATIONS.md; incident\POSTMORTEM.md; incident\evidence-inventory.md
- **PASS** - Rollback procedure content: Rollback documentation contains Helm rollback, scheduler configuration handling, and SHA-256 integrity references.
- **PASS** - Previous-approved rollback bundle and SHA-256: Verified bundle(s): v1.0.0
- **EXTERNAL** - Customer change approval / onsite rollback rehearsal: Candidate evidence files found; contents still require customer/site verification: release\CUSTOMER-CHANGE-BOARD-PACK.md
- **PASS** - Security operations documentation: Security operations document describes the expected container hardening controls.
- **PASS** - Live container hardening posture: Live Deployment confirms non-root UID 10001, no privilege escalation, read-only root FS, dropped ALL capabilities, RuntimeDefault seccomp, no service-account token automount, resource requests/limits, and a ready replica.
- **PASS** - Chrono service exposure: Chrono Service is ClusterIP.
- **EXTERNAL** - NetworkPolicy enforcement: No NetworkPolicy objects found in chrono-system; network segmentation is not enforced by this namespace policy layer.
- **EXTERNAL** - Scheduler-to-Chrono transport encryption: Could not resolve scheduler extender URL from repository config candidates or the control-plane bind mount. Checked files: C:\ENSUC\chrono-extender\dist\chrono-1.0.0\config\kube-scheduler-config.yaml; C:\ENSUC\chrono-extender\offline\config\kube-scheduler-config.yaml; C:\ENSUC\chrono-extender\release\artifacts\rollback\v1.0.0\kube-scheduler-config.yaml; C:\ENSUC\chrono-extender\scheduler\kube-scheduler-config.yaml
- **EXTERNAL** - Image signing evidence artifact: No image-signature artifact found in the repository.
- **EXTERNAL** - SBOM evidence artifact: No SBOM artifact found in the repository.
- **EXTERNAL** - CVE/vulnerability scan evidence artifact: No CVE/vulnerability scan artifact found in the repository.
- **PASS** - Tested Kubernetes compatibility record: Record contains expected kind server/client versions: C:\ENSUC\chrono-extender\validation\svpq\final-run-20261201-232542\compatibility-record.txt
- **EXTERNAL** - Multi-version Kubernetes compatibility matrix: Only the single tested kind/Kubernetes version is evidenced by the current report. Additional supported-version matrix runs are not present and must not be claimed.
- **PASS** - Performance baseline artifact: Machine-readable serial baseline exists: C:\ENSUC\chrono-extender\validation\svpq\performance-security\performance-results-20261201-232718.json
- **EXTERNAL** - Production performance SLO qualification: The captured serial synthetic-node baseline is not a production-scale load test. Owner-approved latency/throughput SLOs and representative load testing are not evidenced.
- **PASS** - Qualification boundary disclosure: Consolidated report explicitly discloses synthetic GPU, non-production-scale performance, and limited egress proof.
  - Evidence: C:\ENSUC\chrono-extender\validation\svpq\final-run-20261201-232542\CHRONO-SVPQ-REPORT.md
- **EXTERNAL** - Air-gap scope beyond tested kind control-plane: The earlier outbound-blocked test proves only the tested kind control-plane egress path. Docker Desktop/WSL2/Hyper-V and host-wide isolation require customer environment validation.
- **EXTERNAL** - Physical GPU / CUDA / device-plugin qualification: Current proof uses synthetic nvidia.com/gpu allocatable values; physical GPU, CUDA, device-plugin interoperability, and GPU workload execution are not proven.

## Interpretation
- PASS means the local artifact or live read-only check was verified.
- FAIL means a required local artifact/control was missing or did not meet the check.
- EXTERNAL means the evidence requires customer/site approval, additional supported-version testing, representative production load, or physical GPU infrastructure.
- This script does not execute a production rollback, alter the cluster, or certify a customer site.
