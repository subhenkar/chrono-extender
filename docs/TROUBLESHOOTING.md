# Chrono Troubleshooting Guide

| Symptom | Likely Cause | Diagnostic Command | Resolution |
| :--- | :--- | :--- | :--- |
| Pod stays `Pending` (`gpu-scheduler`) | Chrono down, Service unreachable, or `kube-scheduler` config mismatch | `kubectl describe pod <pod> -n <ns>` and `kubectl logs -n chrono-system deploy/chrono-placement-webhook` | Verify Chrono `/readyz`, Service endpoints, and `kube-scheduler` `--config` |
| `ImagePullBackOff` on Chrono pod | Image not imported into local registry or wrong tag/digest | `kubectl describe pod -n chrono-system -l app.kubernetes.io/name=placement-webhook` | Re-run `load-image.ps1` and confirm `image.repository`/`tag`/`digest` |
| Chrono pod `CrashLoopBackOff` | Invalid `CHRONO_*` env var (`ConfigurationError`) | `kubectl logs -n chrono-system deploy/chrono-placement-webhook` | Fix invalid env var in `values.yaml` and run `helm upgrade` |
| `NodeNames`-only warning in Chrono logs | `nodeCacheCapable: true` in `KubeSchedulerConfiguration` | `kubectl logs -n chrono-system deploy/chrono-placement-webhook` | Set `nodeCacheCapable: false` in `kube-scheduler-config.yaml` and restart scheduler |
| HTTP `400` on `/filter` or `/prioritize` | Pod-level `spec.resources` or malformed GPU quantity | Check Chrono `WARNING` log line (`reason=...`) | Remove unsupported `spec.resources` or fix integer GPU quantity |
