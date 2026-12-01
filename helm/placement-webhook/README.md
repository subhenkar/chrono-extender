# Chrono `placement-webhook` Helm Chart

Deploys the Chrono Kubernetes GPU-cluster scheduling extender (`chrono/placement-webhook`) as a non-root `Deployment` with an internal `ClusterIP` `Service` and an optional `ConfigMap` containing a `KubeSchedulerConfiguration` artifact.

## Prerequisites

- Kubernetes 1.26+ (validated against `kubescheduler.config.k8s.io/v1` for Kubernetes 1.34.x)
- Helm 3.x
- Container image `chrono/placement-webhook:1.0.0` (or an explicit digest override) available to cluster nodes

## Install, Upgrade, and Uninstall

```powershell
# Install
helm install chrono .\helm\placement-webhook `
  --namespace chrono-system `
  --create-namespace

# Upgrade
helm upgrade chrono .\helm\placement-webhook `
  --namespace chrono-system `
  --values .\helm\placement-webhook\values.yaml

# Uninstall
helm uninstall chrono --namespace chrono-system
```

## Values Overview

| Key | Default | Description |
| :--- | :--- | :--- |
| `replicaCount` | `1` | Extender Deployment replicas |
| `image.repository` | `chrono/placement-webhook` | Container image repository |
| `image.tag` | `"1.0.0"` | Explicit release version tag (`latest` and `dev` are rejected) |
| `image.digest` | `""` | Optional `sha256:<64-hex>` digest appended to the image reference |
| `image.pullPolicy` | `IfNotPresent` | Image pull policy |
| `service.type` | `ClusterIP` | Internal service type |
| `service.port` | `8888` | Service TCP port |
| `extender.gpuResourceName` | `"nvidia.com/gpu"` | `CHRONO_GPU_RESOURCE_NAME` |
| `extender.scoringPolicy` | `"capacity-binpack"` | `CHRONO_SCORING_POLICY` |
| `extender.maxRequestBytes` | `1048576` | `CHRONO_MAX_REQUEST_BYTES` |
| `extender.logLevel` | `"INFO"` | `CHRONO_LOG_LEVEL` |
| `scheduler.schedulerName` | `"gpu-scheduler"` | Scheduler profile name |
| `scheduler.httpTimeout` | `"5s"` | Extender HTTP timeout |
| `scheduler.weight` | `5` | Extender priority weight |
| `scheduler.ignorable` | `false` | Fail closed when extender is unavailable |
| `scheduler.nodeCacheCapable` | `false` | Send full `Nodes.items` rather than `NodeNames`-only |
| `scheduler.configMap.create` | `true` | Render `KubeSchedulerConfiguration` ConfigMap |
| `podDisruptionBudget.enabled` | `false` | Enable PDB (disabled by default for single-replica installs) |

## Image Reference Behavior

- If `image.digest` is empty, the chart renders `<repository>:<tag>`. Note that a tag alone is not immutable.
- If `image.digest` is set (format `sha256:<64-hex-chars>`), the chart renders `<repository>:<tag>@<digest>`.
- Mutable tags `latest` and `dev` fail template rendering.

## Security Defaults

- Container runs as UID/GID `10001:10001` (`runAsNonRoot: true`, `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, `capabilities.drop: ["ALL"]`).
- Pod uses `seccompProfile.type: RuntimeDefault` and `automountServiceAccountToken: false`.
- No RBAC, Ingress, LoadBalancer, or hostPath volumes are created.

## Service DNS Name and Scheduler Configuration

The rendered Service DNS name is:

```text
http://<fullname>.<namespace>.svc:<service.port>
```

For release `chrono` in namespace `chrono-system`, this resolves to:

```text
http://chrono-placement-webhook.chrono-system.svc:8888
```

## What Helm Does and Does Not Activate

`helm install` deploys the Chrono extender pod, Service, and (optionally) a ConfigMap containing `kube-scheduler-config.yaml`. **Helm does not reconfigure, mount into, or restart `kube-scheduler`.** Follow `scheduler/README.md` to activate the scheduler profile on your control plane.

## PodDisruptionBudget Behavior

`podDisruptionBudget.enabled` is `false` by default because a single-replica deployment with `minAvailable: 1` blocks voluntary node drains. When enabling PDB for multi-replica deployments, set `replicaCount >= 2` and specify either `maxUnavailable` or `minAvailable` (mutually exclusive).

## Health Probes

- Liveness: `GET /healthz` on port `http` (`8888`).
- Readiness: `GET /readyz` on port `http` (`8888`).

## Inspecting Rendered Resources and Troubleshooting

```powershell
helm lint .\helm\placement-webhook
helm template chrono .\helm\placement-webhook --namespace chrono-system
```

If pods fail readiness checks, inspect container logs (`kubectl logs -n chrono-system deploy/chrono-placement-webhook`) for `ConfigurationError` messages on `CHRONO_*` environment variables.
