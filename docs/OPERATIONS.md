# Chrono Operations Guide

## 1. Component Inventory

| Component | Purpose | Owner / Operator | Dependencies | Configuration Source | Health / Verification | Failure Impact |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Chrono Extender Container (`chrono/placement-webhook:1.0.0`) | Evaluates `/filter` and `/prioritize` HTTP requests from `kube-scheduler` | Chrono Service Owner / Platform Operator | Python 3.12+ stdlib runtime (no DB/API access) | `CHRONO_*` env vars from Helm `values.yaml` | `GET /healthz`, `GET /readyz` on TCP `8888` | With `ignorable: false`, pods using `schedulerName: gpu-scheduler` remain `Pending` |
| Kubernetes Service (`<fullname>`, `ClusterIP:8888`) | Routes in-cluster HTTP requests from `kube-scheduler` to Chrono pods | Platform Operator | CoreDNS / kube-proxy, matching pod selector labels | `helm/placement-webhook/templates/service.yaml` | `kubectl get svc,endpoints -n chrono-system` | Scheduler cannot reach Chrono; `gpu-scheduler` pods fail scheduling |
| Helm Release (`chrono` in `chrono-system`) | Manages Deployment, Service, optional ConfigMap, optional PDB | Platform Operator | Helm v3, local/cluster image availability | `helm/placement-webhook/values.yaml` | `helm status chrono -n chrono-system` | Drift or failed rollout of Chrono Deployment |
| `kube-scheduler` Profile (`gpu-scheduler`) | Invokes Chrono extender for pods requesting `nvidia.com/gpu` | Kubernetes Administrator | `--config=/etc/kubernetes/chrono-scheduler-config.yaml`, network reachability to Service | `scheduler/kube-scheduler-config.yaml` (or host-mounted ConfigMap) | `kubectl describe pod kube-scheduler-* -n kube-system` | Pods using `gpu-scheduler` do not invoke Chrono or remain `Pending` |
| Offline Bundle & `SHA256SUMS` | Air-gapped distribution of image tar, chart `.tgz`, configs, scripts | Release Engineer / Operator | None (self-contained) | `bundle-manifest.json`, `SHA256SUMS` | `.\scripts\verify-offline-bundle.ps1` | Integrity failure blocks installation/upgrade |
| Local Image Registry (`localhost:5001`) | Hosts imported container image for `kind` / air-gapped nodes | Platform Operator | Docker / containerd `hosts.toml` | `offline/scripts/load-image.ps1` | `docker ps` / image pull | `ImagePullBackOff` on Chrono pods |

> **Observability Note:** Chrono Part 1 exposes `/healthz`, `/readyz`, `/`, `/filter`, `/prioritize`, and structured `stderr` logging via Python `logging`. No Prometheus `/metrics` endpoint, automated dashboard, or automated canary/rollback controller exists in the accepted implementation.

## 2. Supported Topology

- **Supported (Self-Managed Control Plane):** Clusters where the operator can mount `kube-scheduler-config.yaml` and pass `--config` to `kube-scheduler` (e.g., `kubeadm` static pods).
- **Conditionally Supported (Managed Kubernetes):** Only if the cloud provider explicitly supports custom `KubeSchedulerConfiguration` extenders. `helm install` alone does **not** activate Chrono on managed control planes.
- **Validated Local Test Topology:** `kind` (`kindest/node:v1.34.0`) with `kubeadmConfigPatches` and `localhost:5001` registry (Part 3).

## 3. Configuration Reference

| Variable / Helm Key | Default | Allowed Values | Change Impact |
| :--- | :--- | :--- | :--- |
| `CHRONO_HOST` / `extender.host` | `"0.0.0.0"` | Non-empty host string | Pod restart |
| `CHRONO_PORT` / `containerPort` | `8888` | Integer `1..65535` | Pod restart + Service/scheduler URL alignment |
| `CHRONO_GPU_RESOURCE_NAME` / `extender.gpuResourceName` | `"nvidia.com/gpu"` | Non-empty resource string | Pod restart + scheduler `managedResources` update |
| `CHRONO_SCORING_POLICY` / `extender.scoringPolicy` | `"capacity-binpack"` | `"capacity-binpack"` | Pod restart |
| `CHRONO_MAX_REQUEST_BYTES` / `extender.maxRequestBytes` | `1048576` | Integer `1..67108864` | Pod restart |
| `CHRONO_LOG_LEVEL` / `extender.logLevel` | `"INFO"` | `CRITICAL`, `ERROR`, `WARNING`, `INFO`, `DEBUG` | Pod restart (`DEBUG` logs per-request counts) |

## 4. Resource, Availability, and Failure Behavior

- **Stateless Design:** Chrono holds no in-memory scheduling state across requests and writes no local files (`readOnlyRootFilesystem: true`).
- **Extender Failure (`ignorable: false`, `httpTimeout: 5s`):** If Chrono is down or times out, `kube-scheduler` fails closed and keeps `gpu-scheduler` pods `Pending` rather than bypassing GPU filtering/scoring.
- **Replicas & PDB:** Default `replicaCount: 1` with `podDisruptionBudget.enabled: false` (so node drains are not blocked). Multi-replica deployments (`replicaCount >= 2`) distribute requests via `ClusterIP` Service endpoints and may enable PDB (`maxUnavailable: 1`).
