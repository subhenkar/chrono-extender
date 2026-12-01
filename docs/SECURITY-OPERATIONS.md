# Chrono Security Operations

## Implemented Controls

- **Container Base Image:** `python:3.12-slim` pinned by SHA-256 digest (`sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016`) in `Dockerfile`.
- **Non-Root Execution:** Fixed UID/GID `10001:10001`, `runAsNonRoot: true`, `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]`, read-only root filesystem (`readOnlyRootFilesystem: true`), and `seccompProfile.type: RuntimeDefault`.
- **Least-Privilege Service Account & RBAC Posture:** Service account token automounting is disabled (`automountServiceAccountToken: false`); zero RBAC permissions (`ClusterRole`/`Role`); `ClusterIP` Service only (no Ingress/LoadBalancer/NodePort).
- **Input & Payload Bounds:** `CHRONO_MAX_REQUEST_BYTES` (default 1 MiB) enforced before reading request bodies; strict integer quantity parsing; generic `500` responses without traceback leakage; no full pod/node payloads logged.
- **Offline Integrity:** `bundle-manifest.json` and `SHA256SUMS` verified via `verify-bundle.ps1` prior to image import or deployment.

## Operational Limitations & Release Prerequisites (Not Implemented in Code)

- **Transport Encryption (TLS):** In-cluster scheduler-to-Chrono traffic uses plain HTTP (`http://...`) in the Part 2/3 profile. If customer policy requires mTLS/TLS, provision CA-signed certificates, mount them into Chrono, and configure `tlsConfig` in `KubeSchedulerConfiguration` before production rollout.
- **Authentication / NetworkPolicy:** No client-certificate auth or default `NetworkPolicy` is bundled. Apply namespace-scoped `NetworkPolicy` per cluster network topology if required.
- **Image Signing / SBOM / CVE Scanning:** Not automated in Part 2/3 scripts; perform customer-approved registry scanning and base-image digest refresh before each release.
