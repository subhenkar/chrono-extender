# Runbook: Recovery and Reconciliation

1. **Purpose:** Reconcile desired vs. actual cluster state after a partial deployment, interrupted upgrade, failed rollback, or control-plane restart.
2. **Required Permissions & Prerequisites:** Cluster read/write access for **Platform Operator** and **Kubernetes Administrator**.
3. **Impact / Risk:** Read-only inspection first; targeted reconciliation only after ownership is confirmed.
4. **Exact Commands:**
   ```powershell
   helm list -n chrono-system -a
   helm history chrono -n chrono-system
   kubectl get all -n chrono-system -o wide
   kubectl get pod -n chrono-system -l app.kubernetes.io/name=placement-webhook -o jsonpath="{.items[0].spec.containers[0].image}"
   kubectl get pod -n kube-system -l component=kube-scheduler -o jsonpath="{.items[0].spec.containers[0].command}"
   ```
5. **Expected Output:** Clear comparison of Helm release revision, running container image, active `kube-scheduler` `--config`, and available onsite artifacts.
6. **Failure Conditions & Next Action:** Reconcile Helm release (`helm upgrade --install` or `helm rollback`) and `kube-scheduler` host config to match a single verified release version. Do not run destructive cleanup before capturing `collect-validation-evidence.ps1`.
7. **Evidence to Retain:** Reconciliation command outputs and timestamped `offline/evidence/` capture.
8. **Cleanup / Recovery:** Re-run `runbooks/POST-DEPLOYMENT-VALIDATION.md` once state is reconciled.
