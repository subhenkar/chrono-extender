# Chrono v1.0.0 Rollback Instructions

1. Verify all files in this directory against `SHA256SUMS` before starting rollback.
2. Import `chrono-image.tar` into the target local registry (`docker load -i chrono-image.tar`).
3. Roll back the Helm release (`helm rollback chrono <previous-revision> -n chrono-system --wait --timeout 120s`) or redeploy `placement-webhook-1.0.0.tgz` with `values.yaml`.
4. Restore `kube-scheduler-config.yaml` on control-plane nodes if scheduler configuration changed, then verify `/healthz`, `/readyz`, and `kube-scheduler` logs per `runbooks/ROLLBACK.md`.
