# Chrono Production Release Gate Report

- Generated: 2026-12-02T00:18:30.5917282+05:30
- Repository: C:\ENSUC\chrono-extender
- Context: kind-chrono-part3
- Image under review: chrono/placement-webhook:1.0.0-contractfix1
- PASS: 2
- FAIL: 1
- EXTERNAL: 6

| Gate | Status | Detail |
|---|---|---|
| Kubernetes context safety | PASS | Current context is kind-chrono-part3. |
| Scheduler-to-Chrono transport | PASS | Live scheduler config uses HTTPS: https://10.96.201.242:8888 |
| Scheduler TLS material | EXTERNAL | HTTPS is configured but no certFile/keyFile/caFile entries were parsed; verify trust and peer authentication. |
| NetworkPolicy objects | FAIL | No NetworkPolicy objects found in namespace chrono-system. |
| Container image signature | EXTERNAL | No signature evidence found and cosign is not installed. |
| SBOM evidence | EXTERNAL | No SBOM artifact found and syft is not installed; generation was not possible. |
| Image vulnerability scan | EXTERNAL | No scan artifact found and neither trivy nor grype is installed. |
| Customer change approval | EXTERNAL | Approval-like wording and metadata found in candidate files. A human must authenticate the approver, signature, approval record and applicability to this release. |
| Onsite rollback rehearsal | EXTERNAL | 3 candidate rehearsal file(s) found. Verify date, site, release/image digest, operator, outcome, recovery time, data integrity and customer witness/sign-off. |

## Evidence files
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-001829\live-kube-scheduler-manifest.yaml
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-001829\scheduler-config-observed.yaml
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-001829\scheduler-discovery.txt
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-001829\networkpolicies-chrono-system.yaml
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-001829\supply-chain-artifact-inventory.txt
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-001829\customer-approval-candidate-review.txt
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-001829\rollback-rehearsal-candidate-inventory.txt

## Interpretation
- PASS means the specific local artifact/configuration check succeeded; it does not automatically prove customer acceptance.
- FAIL means a local required control was absent, misconfigured or could not be read.
- EXTERNAL means human/customer validation, a trust-policy decision, or a dataplane/onsite test remains necessary.
- This script is read-only. It does not create NetworkPolicies, install scanners, sign images, approve changes or perform a rollback.
