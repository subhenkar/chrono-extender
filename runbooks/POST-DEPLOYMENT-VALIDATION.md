# Runbook: Post-Deployment Validation

1. **Purpose:** Verify Chrono pod readiness, Service endpoints, health probes, and active `kube-scheduler` configuration after deployment or upgrade.
2. **Required Permissions & Prerequisites:** Read access to `chrono-system` and `kube-system` namespaces.
3. **Impact / Risk:** Read-only (plus optional controlled test pod in `chrono-test`). Distinguish control-plane scheduling validation from physical GPU workload execution.
4. **Exact Commands:**
   ```powershell
   helm status chrono -n chrono-system
   kubectl get deploy,pods,svc,endpoints -n chrono-system
   kubectl port-forward -n chrono-system svc/chrono-placement-webhook 18888:8888
   # In a second terminal:
   Invoke-RestMethod -Method Get -Uri http://127.0.0.1:18888/healthz
   Invoke-RestMethod -Method Get -Uri http://127.0.0.1:18888/readyz
   kubectl get pod -n kube-system -l component=kube-scheduler -o jsonpath="{.items[0].spec.containers[0].command}"
   ```
5. **Expected Output:** `status: deployed`, `1/1` Ready, non-empty Service endpoints, `{"status":"ok"}` and `{"status":"ready"}`, and `--config=/etc/kubernetes/chrono-scheduler-config.yaml` present on `kube-scheduler`.
6. **Failure Conditions & Next Action:** If endpoints are empty or probes fail, run `runbooks/HEALTH-AND-DIAGNOSTICS.md`.
7. **Evidence to Retain:** Probe responses, `helm status`, `kubectl get endpoints`, and `kube-scheduler` command output.
8. **Cleanup / Recovery:** Stop `kubectl port-forward` and delete any test pod in `chrono-test`.
