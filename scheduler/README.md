# Chrono `kube-scheduler` Configuration & Activation Guide

## Overview

`scheduler/kube-scheduler-config.yaml` defines a `kubescheduler.config.k8s.io/v1` `KubeSchedulerConfiguration` with profile `gpu-scheduler` wired to the Chrono extender Service (`http://chrono-placement-webhook.chrono-system.svc:8888`).

Key settings:

- `managedResources[0].name`: `nvidia.com/gpu` with `ignoredByScheduler: false` so native `kube-scheduler` resource accounting remains authoritative.
- `nodeCacheCapable: false` so `kube-scheduler` sends full `Nodes.items` objects with `status.allocatable`.
- `ignorable: false` and `httpTimeout: 5s` so scheduler requests fail closed rather than silently bypassing Chrono policy.
- `weight: 5` (configurable baseline; tune with workload evidence).

## Rendering vs. Activating Configuration

1. **Rendering**: `helm install` or `helm template` renders the `KubeSchedulerConfiguration` into a ConfigMap (`<fullname>-scheduler-config`) or standalone YAML.
2. **Mounting / Supplying**: The control-plane `kube-scheduler` process must have filesystem access to that YAML file.
3. **Starting / Restarting**: `kube-scheduler` must be launched with `--config=/path/to/kube-scheduler-config.yaml`.
4. **Verification**: Confirm `kube-scheduler` logs show profile `gpu-scheduler` loaded and pods with `spec.schedulerName: gpu-scheduler` trigger `/filter` and `/prioritize` requests to Chrono.

## Activation Profiles

### Profile A — Self-Managed `kubeadm` / Static-Pod Control Plane

1. Extract the rendered configuration:
   `kubectl get configmap chrono-placement-webhook-scheduler-config -n chrono-system -o jsonpath='{.data.kube-scheduler-config\.yaml}' > /etc/kubernetes/chrono-scheduler-config.yaml`
2. Place `/etc/kubernetes/chrono-scheduler-config.yaml` on each control-plane node.
3. Update `/etc/kubernetes/manifests/kube-scheduler.yaml` (see `scheduler/examples/kubeadm-kube-scheduler-patch.yaml`) to mount the file read-only and pass `--config=/etc/kubernetes/chrono-scheduler-config.yaml`.
4. Ensure `kube-scheduler` can resolve `chrono-placement-webhook.chrono-system.svc:8888` (if `kube-scheduler` runs with `hostNetwork: true`, verify CoreDNS/cluster-DNS or ClusterIP reachability from the control-plane host network).
5. Allow kubelet to reconcile the static pod and verify `kube-scheduler` health and logs.
6. Submit a test workload with `spec.schedulerName: gpu-scheduler` and confirm Chrono receives `/filter` and `/prioritize` calls.

### Profile B — Managed Kubernetes Control Plane (EKS, AKS, GKE, etc.)

Managed control planes generally do not expose `kube-scheduler` flags or static pod manifests. Chrono extender integration on a managed cluster is only possible if the cloud provider explicitly supports custom `KubeSchedulerConfiguration` extenders or an approved custom scheduler deployment profile. Confirm provider support before deploying.

### Profile C — Local `kind` Cluster Integration (Part 3)

Local `kind` cluster provisioning, synthetic GPU node setup, and live `kube-scheduler` to Chrono scheduling proof are implemented and validated in **Part 3**.

## Transport Trust Boundary (TLS)

The Part 2 deployment profile uses plain HTTP (`http://...`) inside the cluster network. Do not configure `https://` without provisioning a CA-signed certificate, mounting it into Chrono, and configuring `tlsConfig` in `KubeSchedulerConfiguration`.
