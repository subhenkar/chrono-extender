# Chrono SVPQ - Consolidated Qualification Report

- Generated: 2026-12-01T22:53:46.8104012+05:30
- Tested context: kind-chrono-part3
- Tested Kubernetes server: see compatibility-record.txt
- Runtime image: chrono/placement-webhook:1.0.0-contractfix1

## Evidence inventory
- Extender contract proof: EVIDENCE PRESENT
- Outbound-blocked proof: EVIDENCE PRESENT
- Failure/recovery proof: EVIDENCE PRESENT
- Performance/security transcript: EVIDENCE PRESENT
- Performance JSON: EVIDENCE PRESENT

## Qualification boundaries
- GPU scheduling proof uses synthetic nvidia.com/gpu allocatable values; it does not prove physical NVIDIA GPU, CUDA, device-plugin, or GPU workload execution.
- Performance is a serial HTTP baseline using synthetic Node objects; it is not a production-scale load test or an SLO determination.
- Outbound isolation proves the tested kind control-plane egress path only, not every Docker Desktop/WSL2/Hyper-V or host process path.
- Compatibility is limited to the Kubernetes version recorded for this cluster; no broader version matrix is claimed.
- TLS/mTLS, NetworkPolicy enforcement, image signing, SBOM, and CVE scanning remain customer-policy/release checks unless separately evidenced.

## Production release gates
- Customer change-board approval: required; not locally provable.
- Onsite rollback artifact and customer-specific rollback rehearsal: required before production rollout.
- Do not roll back to the pre-contract-fix image; it contains the known extender protocol defect.

## Individual gate results
- Preflight/context safety: **PASS** - Elevated; context pinned to kind-chrono-part3; repo root verified.
- Component and PowerShell regression suite: **FAIL** - Exit code 1. See captured stdout/stderr.
- Helm lint and render: **PASS** - helm lint passed; Deployment and Service render verified.
- Offline bundle integrity: **FAIL** - Offline bundle verification failed (1):     + FullyQualifiedErrorId : ParameterArgumentValidationErrorEmptyStringNotAllowed,Microsoft.PowerShell.Commands.Spli  |    tPathCommand |  
- Live scheduler/extender proof: **PASS** - Completed successfully.
- Outbound-blocked offline scheduling: **PASS** - Completed successfully.
- Failure/recovery resilience and restoration: **FAIL** - Exit code 1. See captured stdout/stderr.
- Performance and security baseline: **PASS** - Completed successfully.
- Kubernetes and runtime compatibility record: **PASS** - Kubernetes client/server versions captured; all nodes Ready; contract-fix image live. Compatibility claim is limited to this tested kind/Kubernetes version.
