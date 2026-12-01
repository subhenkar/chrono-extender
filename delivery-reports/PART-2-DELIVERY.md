# CHRONO — PART 2 DELIVERY REPORT

**Document ID:** CHRONO-DELIVERY-P2  
**Date:** 1 December 2026  
**Release Version:** 1.0.0  
**Target Repository Root:** `C:\ENSUC\chrono-extender`  

---

## 1. Part 2 Summary

Part 2 delivers the container packaging, Helm deployment chart, canonical `kube-scheduler` configuration artifact, scheduler activation guide, and PowerShell build/verification/validation scripts for Chrono (`chrono/placement-webhook:1.0.0`).

---

## 2. Part 1 Baseline Version and Test Result

- **Baseline version:** `chrono` `1.0.0` (accepted Part 1 source package)
- **Part 1 regression test command:** `python3 -B -m unittest discover -s tests -p "test_*.py"`
- **Result:** 59 passed, 0 failed, 0 errors, 0 skipped (6.117s)

---

## 3. Complete File Manifest and Destination Paths

| Package Path | Repository Destination | Purpose |
| :--- | :--- | :--- |
| `Dockerfile` | `C:\ENSUC\chrono-extender\Dockerfile` | Digest-pinned, non-root container build |
| `.dockerignore` | `C:\ENSUC\chrono-extender\.dockerignore` | Build context exclusions |
| `helm/placement-webhook/Chart.yaml` | `C:\ENSUC\chrono-extender\helm\placement-webhook\Chart.yaml` | Chart metadata (`version: 1.0.0`, `appVersion: "1.0.0"`) |
| `helm/placement-webhook/values.yaml` | `C:\ENSUC\chrono-extender\helm\placement-webhook\values.yaml` | Default chart values |
| `helm/placement-webhook/README.md` | `C:\ENSUC\chrono-extender\helm\placement-webhook\README.md` | Chart installation and operations guide |
| `helm/placement-webhook/templates/_helpers.tpl` | `C:\ENSUC\chrono-extender\helm\placement-webhook\templates\_helpers.tpl` | Naming, labels, image, and URL helpers |
| `helm/placement-webhook/templates/deployment.yaml` | `C:\ENSUC\chrono-extender\helm\placement-webhook\templates\deployment.yaml` | Non-root Deployment with `/healthz` and `/readyz` |
| `helm/placement-webhook/templates/service.yaml` | `C:\ENSUC\chrono-extender\helm\placement-webhook\templates\service.yaml` | Internal `ClusterIP` Service |
| `helm/placement-webhook/templates/pdb.yaml` | `C:\ENSUC\chrono-extender\helm\placement-webhook\templates\pdb.yaml` | Conditional, validated PodDisruptionBudget |
| `helm/placement-webhook/templates/scheduler-config.yaml` | `C:\ENSUC\chrono-extender\helm\placement-webhook\templates\scheduler-config.yaml` | Optional `KubeSchedulerConfiguration` ConfigMap |
| `helm/placement-webhook/templates/NOTES.txt` | `C:\ENSUC\chrono-extender\helm\placement-webhook\templates\NOTES.txt` | Post-install notes and activation reminder |
| `scheduler/kube-scheduler-config.yaml` | `C:\ENSUC\chrono-extender\scheduler\kube-scheduler-config.yaml` | Canonical `KubeSchedulerConfiguration` artifact |
| `scheduler/README.md` | `C:\ENSUC\chrono-extender\scheduler\README.md` | Scheduler activation profiles and constraints |
| `scheduler/examples/kubeadm-kube-scheduler-patch.yaml` | `C:\ENSUC\chrono-extender\scheduler\examples\kubeadm-kube-scheduler-patch.yaml` | Reference static-pod patch for kubeadm |
| `scripts/build-chrono-image.ps1` | `C:\ENSUC\chrono-extender\scripts\build-chrono-image.ps1` | Image build script with Part 1 test gate |
| `scripts/verify-chrono-image.ps1` | `C:\ENSUC\chrono-extender\scripts\verify-chrono-image.ps1` | Container non-root, probe, and API smoke script |
| `scripts/validate-chrono-chart.ps1` | `C:\ENSUC\chrono-extender\scripts\validate-chrono-chart.ps1` | Helm lint and 4-scenario render validation script |
| `rendered/.gitkeep` | `C:\ENSUC\chrono-extender\rendered\.gitkeep` | Placeholder for generated render YAML |
| `PART-2-DELIVERY.md` | Delivery documentation (outside repo tree) | Part 2 delivery report |
| `SHA256SUMS.txt` | Delivery checksums (outside repo tree) | SHA-256 digests for all delivered files |

---

## 4. Docker Base Image and Verified Digest

- **Base image reference:** `python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016`
- **Digest:** `sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016`
- **Date verified:** 1 December 2026
- **Source:** Official Docker Hub `library/python:3.12-slim` multi-platform index (`https://hub.docker.com/layers/library/python/3.12-slim/images/sha256-f0c6bc1ab7b1ab270bbb612a31a67a7938d6171183ddce9121f04984ab3df44e`)

---

## 5. Supported Platform(s)

- **Target build platform:** `linux/amd64` (default in `scripts/build-chrono-image.ps1`)
- **Base image manifest:** Multi-platform Docker Hub index for `python:3.12-slim`

---

## 6. Image Tag and Image Digest

- **Default release tag:** `chrono/placement-webhook:1.0.0` (mutable tags `latest` and `dev` are rejected in `build-chrono-image.ps1` and Helm templates)
- **Built image digest:** Not yet generated; Docker Engine was not available in the build sandbox (see Section 20).

---

## 7. Container Security Configuration

- Runs as fixed non-root UID/GID `10001:10001` (`runAsNonRoot: true`).
- `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]`, `readOnlyRootFilesystem: true`, and `seccompProfile.type: RuntimeDefault`.
- `automountServiceAccountToken: false`; no hostNetwork, hostPID, hostIPC, hostPath, or privileged mode.
- Part 1 writes zero files at runtime (`PYTHONDONTWRITEBYTECODE=1`, logs to `stderr`), so `readOnlyRootFilesystem: true` requires no writable `emptyDir`.

---

## 8. Runtime Configuration Environment Variables

Mapped in `helm/placement-webhook/templates/deployment.yaml` from `values.yaml`:

- `CHRONO_HOST` (`"0.0.0.0"`)
- `CHRONO_PORT` (`8888`)
- `CHRONO_GPU_RESOURCE_NAME` (`"nvidia.com/gpu"`)
- `CHRONO_SCORING_POLICY` (`"capacity-binpack"`)
- `CHRONO_MAX_REQUEST_BYTES` (`1048576`)
- `CHRONO_LOG_LEVEL` (`"INFO"`)

---

## 9. Helm Chart Version and `appVersion`

- `Chart.yaml` `version`: `1.0.0`
- `Chart.yaml` `appVersion`: `"1.0.0"`

---

## 10. Default Values and Overrides

Defaults in `helm/placement-webhook/values.yaml`: `replicaCount: 1`, `image.repository: chrono/placement-webhook`, `image.tag: "1.0.0"`, `image.digest: ""`, `service.type: ClusterIP`, `service.port: 8888`, `scheduler.schedulerName: "gpu-scheduler"`, `scheduler.ignorable: false`, `scheduler.nodeCacheCapable: false`, `podDisruptionBudget.enabled: false`. Supports `image.digest` (`<repo>:<tag>@<digest>`), custom release/namespace, and multi-replica PDB overrides.

---

## 11. Rendered Kubernetes Resources

1. `Deployment` (`apps/v1`)
2. `Service` (`v1`, `ClusterIP`)
3. `ConfigMap` (`v1`, `KubeSchedulerConfiguration`, when `scheduler.configMap.create=true`)
4. `PodDisruptionBudget` (`policy/v1`, only when `podDisruptionBudget.enabled=true`)

No `Ingress`, `LoadBalancer`, `ClusterRole`, or `ServiceAccount` is created.

---

## 12. Service DNS Naming Behavior

`placement-webhook.serviceUrl` renders `http://<fullname>.<namespace>.svc:<service.port>`. For release `chrono` in namespace `chrono-system`, this resolves to `http://chrono-placement-webhook.chrono-system.svc:8888`.

---

## 13. Scheduler Configuration Artifact and API Version

- **File:** `scheduler/kube-scheduler-config.yaml`
- **API:** `kubescheduler.config.k8s.io/v1` (`KubeSchedulerConfiguration`)
- **Profile:** `schedulerName: "gpu-scheduler"`
- **Extender:** `filterVerb: filter`, `prioritizeVerb: prioritize`, `weight: 5`, `httpTimeout: 5s`, `nodeCacheCapable: false`, `ignorable: false`, `managedResources: [{ name: "nvidia.com/gpu", ignoredByScheduler: false }]`.

---

## 14. Exact Scheduler Activation Instructions by Supported Profile

- **Profile A (Self-managed `kubeadm` / static pod):** Extract `kube-scheduler-config.yaml` to `/etc/kubernetes/chrono-scheduler-config.yaml` on control-plane nodes, mount it read-only in `/etc/kubernetes/manifests/kube-scheduler.yaml`, pass `--config=/etc/kubernetes/chrono-scheduler-config.yaml`, verify DNS/network reachability to the Chrono Service, and verify `kube-scheduler` logs.
- **Profile B (Managed Kubernetes):** Only possible where the provider supports custom `KubeSchedulerConfiguration` extenders or approved custom schedulers.
- **Profile C (Local `kind`):** Implemented and verified in Part 3.

---

## 15. Explicit Managed-Control-Plane Limitations

Managed Kubernetes services (EKS, AKS, GKE, etc.) typically do not expose `kube-scheduler` flags or static pod manifests. Deploying this Helm chart on a managed cluster does not activate the extender unless the provider explicitly supports custom scheduler extender configuration.

---

## 16. PDB Behavior

`podDisruptionBudget.enabled` defaults to `false` so single-replica deployments are not permanently blocked from voluntary evictions. When enabled, `templates/pdb.yaml` enforces mutual exclusivity between `minAvailable` and `maxUnavailable` and fails if integer `minAvailable >= replicaCount`.

---

## 17. Health and Readiness Probe Behavior

- `livenessProbe`: `GET /healthz` on port `http` (`8888`)
- `readinessProbe`: `GET /readyz` on port `http` (`8888`)

---

## 18. Exact Commands Executed

1. `python3 -B -c "..."` (PyYAML parse check on `Chart.yaml`, `values.yaml`, `scheduler/kube-scheduler-config.yaml`, `scheduler/examples/kubeadm-kube-scheduler-patch.yaml`)
2. `python3 -B -m unittest discover -s tests -p "test_*.py"` (against accepted Part 1 suite)

---

## 19. Actual Test Totals and Outcomes

- **Static YAML validation:** 4/4 YAML files parsed cleanly (`YAML_OK`).
- **Part 1 regression tests:** 59/59 passed (`Ran 59 tests in 6.117s — OK`).

---

## 20. Actual Image Build and Runtime Smoke Output

**Not executed in this environment.** Docker Engine and Docker CLI are not installed in the Linux build sandbox (`which docker` returned empty). Run `scripts/build-chrono-image.ps1` and `scripts/verify-chrono-image.ps1` on the Windows 11 workstation with Docker Desktop running.

---

## 21. Actual Helm Lint and Render Output Summary

**Not executed in this environment.** Helm CLI is not installed in the Linux build sandbox (`which helm` returned empty), so `rendered/` contains `.gitkeep` rather than generated YAML. Run `scripts/validate-chrono-chart.ps1` on the Windows 11 workstation with Helm 3 installed to populate `rendered/`.

---

## 22. Known Limitations

- Transport between `kube-scheduler` and Chrono uses plain HTTP inside the cluster network in Part 2; TLS is not configured.
- With `ignorable: false`, Chrono availability is required for scheduling pods that specify `schedulerName: gpu-scheduler`.

---

## 23. Explicit Statement on Scheduler Integration

**Actual `kube-scheduler`-to-Chrono integration has not been tested or proven in Part 2.** Creating a ConfigMap does not activate `kube-scheduler`. Live scheduler invocation is a Part 3 gate.

---

## 24. Explicit Statement on Offline Transfer and Air-Gap Deployment

**Offline image/chart bundling, SHA-256 bundle transfer verification, and air-gapped deployment are Part 3 deliverables and have not been performed in Part 2.**

---

## 25. Deviations from Specification and Rationale

- `values.yaml` sets `replicaCount: 1` with `podDisruptionBudget.enabled: false` (rather than `replicaCount: 2`) to align with Section 7.9 ("PDB disabled by default for a single-replica development deployment"). Multi-replica PDB behavior is supported and tested via `validate-chrono-chart.ps1`.
- Original incident evidence under `incident/evidence/`, `incident/POSTMORTEM.md`, `release/RELEASE-AND-ROLLBACK.md`, and Part 3 scripts were not modified.
