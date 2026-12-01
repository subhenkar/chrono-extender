# Chrono Architecture and Operational Boundaries

## Scheduling Responsibility Boundary

- **Kubernetes `kube-scheduler` (`ignoredByScheduler: false`):** Authoritative for native `Node` resource-fit and pod-to-GPU allocation accounting.
- **Chrono Extender:** Performs an explicit GPU feasibility check against `Node.status.allocatable[CHRONO_GPU_RESOURCE_NAME]` (`POST /filter`) and deterministic `capacity-binpack` scoring (`POST /prioritize`, integer 0..10).
- **Non-Ledger Boundary:** `Node.status.allocatable` is total advertised capacity, not live unallocated GPU capacity. Chrono never computes `free_gpu = allocatable - sum(pods)` and never inspects physical GPU hardware, drivers, or temperatures.

## Deployment & Validation Boundaries

1. **Helm vs. Scheduler Activation:** `helm install` deploys the Chrono Deployment, Service, and optional ConfigMap. It does **not** mount the config into or restart `kube-scheduler`.
2. **Synthetic GPU Tests:** Binding a pod to a `kind` worker patched with synthetic `nvidia.com/gpu` proves the control-plane scheduling path, **not** physical GPU execution.
3. **Offline Bundle vs. Air-Gap Certification:** `SHA256SUMS` and `bundle-manifest.json` prove artifact integrity; local `kind` firewall isolation is a controlled simulation, not customer-site air-gap certification.
4. **Rollback Readiness:** A rollback plan is incomplete until the previous release's image, chart, values, and scheduler configuration are physically present and checksum-verified at the target site.
