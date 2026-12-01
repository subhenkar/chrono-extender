# Chrono Production Release Gate Report

- Generated: 2026-12-02T00:20:39.3680066+05:30
- Repository: C:\ENSUC\chrono-extender
- Context: kind-chrono-part3
- Image under review: chrono/placement-webhook:1.0.0-contractfix1
- PASS: 4
- FAIL: 0
- EXTERNAL: 6

| Gate | Status | Detail |
|---|---|---|
| Kubernetes context safety | PASS | Current context is kind-chrono-part3. |
| Scheduler-to-Chrono transport | PASS | Live scheduler config uses HTTPS: https://10.96.201.242:8888 |
| Scheduler TLS material | PASS | Configured TLS file paths exist and are non-empty in the control-plane container. |
| NetworkPolicy objects | PASS | 1 NetworkPolicy object(s) found in namespace chrono-system. Presence is verified; effective enforcement still needs dataplane tests. |
| NetworkPolicy enforcement test | EXTERNAL | This read-only audit does not create test pods or mutate network policy. Validate allowed scheduler/API/Chrono flows and denied lateral/egress flows in the target CNI. |
| Container image signature | EXTERNAL | No signature evidence found and cosign is not installed. |
| SBOM evidence | EXTERNAL | No SBOM artifact found and syft is not installed; generation was not possible. |
| Image vulnerability scan | EXTERNAL | No scan artifact found and neither trivy nor grype is installed. |
| Customer change approval | EXTERNAL | Approval-like wording and metadata found in candidate files. A human must authenticate the approver, signature, approval record and applicability to this release. |
| Onsite rollback rehearsal | EXTERNAL | 4 candidate rehearsal file(s) found. Verify date, site, release/image digest, operator, outcome, recovery time, data integrity and customer witness/sign-off. |

## Evidence files
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-002038\live-kube-scheduler-manifest.yaml
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-002038\scheduler-config-observed.yaml
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-002038\scheduler-discovery.txt
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-002038\networkpolicies-chrono-system.yaml
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-002038\supply-chain-artifact-inventory.txt
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-002038\customer-approval-candidate-review.txt
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261202-002038\rollback-rehearsal-candidate-inventory.txt

## Interpretation
- PASS means the specific local artifact/configuration check succeeded; it does not automatically prove customer acceptance.
- FAIL means a local required control was absent, misconfigured or could not be read.
- EXTERNAL means human/customer validation, a trust-policy decision, or a dataplane/onsite test remains necessary.
- This script is read-only. It does not create NetworkPolicies, install scanners, sign images, approve changes or perform a rollback.
