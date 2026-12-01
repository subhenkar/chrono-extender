# Runbook: Health and Diagnostics

1. **Purpose:** Diagnose Chrono pod restarts, readiness failures, image pull errors, Service resolution issues, and `kube-scheduler` extender errors.
2. **Required Permissions & Prerequisites:** `kubectl` read access to `chrono-system` and `kube-system`.
3. **Impact / Risk:** Read-only diagnostic procedure.
4. **Exact Commands:**
   ```powershell
   kubectl get pods -n chrono-system -o wide
   kubectl describe pod -n chrono-system -l app.kubernetes.io/name=placement-webhook
   kubectl logs -n chrono-system -l app.kubernetes.io/name=placement-webhook --tail=200
   kubectl get events -n chrono-system --sort-by=.lastTimestamp
   kubectl logs -n kube-system -l component=kube-scheduler --tail=200
   ```
5. **Expected Output:** Running pod with `0` restarts, `Chrono v1.0.0 listening on 0.0.0.0:8888`, and no extender connection errors in `kube-scheduler` logs.
6. **Failure Conditions & Next Action:**
   - `ConfigurationError` in logs -> fix `CHRONO_*` values in `values.yaml`.
   - `ImagePullBackOff` -> verify local registry and `load-image.ps1`.
   - Note: Logs prove HTTP request handling (`POST /filter`, `POST /prioritize`), not physical GPU health.
7. **Evidence to Retain:** Pod description, Chrono logs, and `kube-scheduler` logs.
8. **Cleanup / Recovery:** None (read-only).
