# Chrono Integration Tests

## Overview

Validates end-to-end Kubernetes `kube-scheduler` to Chrono extender integration in a local `kind` cluster using synthetic `nvidia.com/gpu` node resources.

## Test Topology

- `control-plane` node running `kube-scheduler` with `--config=/etc/kubernetes/chrono-scheduler-config.yaml` (`schedulerName: gpu-scheduler`).
- `chrono-part3-worker` patched with synthetic `nvidia.com/gpu: "1"` (small capacity class).
- `chrono-part3-worker2` patched with synthetic `nvidia.com/gpu: "4"` (large capacity class).
- Chrono `placement-webhook` deployed via the bundled Helm chart in `chrono-system` using the local registry (`localhost:5001/chrono/placement-webhook:1.0.0`).

## Expected Scheduling Behavior

1. For a pod requesting `nvidia.com/gpu: "1"` with `schedulerName: gpu-scheduler`:
   - `kube-scheduler` calls Chrono `/filter` and `/prioritize`.
   - Under `capacity-binpack`, `chrono-part3-worker` (capacity 1, score 10) is preferred over `chrono-part3-worker2` (capacity 4, score 0).
   - The pod binds to `chrono-part3-worker`.
2. For a pod requesting `nvidia.com/gpu: "2"`:
   - Native GPU resource-fit and Chrono `/filter` exclude `chrono-part3-worker` (capacity 1) and bind the pod to `chrono-part3-worker2` (capacity 4).

## Proof Boundary

No physical NVIDIA GPU or device plugin is installed. Successful pod binding proves `kube-scheduler` invoked Chrono and bound the pod to the expected synthetic GPU node; it does **not** prove physical GPU execution.
