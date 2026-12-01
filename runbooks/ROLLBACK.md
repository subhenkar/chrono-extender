# Runbook: Rollback

1. **Purpose:** Restore the previous approved Chrono release (`v1.0.0` or prior approved revision) and external `kube-scheduler` configuration.
2. **Required Permissions & Prerequisites:** Authorization from **Service Owner** / **Change Approver**; verified onsite rollback package under `release\artifacts\rollback\<previous-release>\`.
3. **Impact / Risk:** Restores prior scheduling behavior; modifying `kube-scheduler` static pod restarts the scheduler briefly.
4. **Exact Commands (Dual-Track Rollback):**
   ```powershell
   # Track A — Application / Helm Rollback
   helm history chrono -n chrono-system
   helm rollback chrono <previous-revision> -n chrono-system --wait --timeout 120s
   # Or explicit redeployment from verified rollback bundle:
   # .\offline\scripts\load-image.ps1 -BundlePath ".\release\artifacts\rollback\<previous-release>"
   # .\offline\scripts\deploy-chrono-offline.ps1 -BundlePath ".\release\artifacts\rollback\<previous-release>"
   ```
   **Track B — Scheduler Configuration Rollback (Required if `kube-scheduler-config.yaml` changed):**
   Restore `/etc/kubernetes/chrono-scheduler-config.yaml` (or remove `--config` from `/etc/kubernetes/manifests/kube-scheduler.yaml` to revert to native scheduling) on each control-plane node and allow kubelet to reconcile `kube-scheduler`.
5. **Expected Output:** Prior image running (`kubectl get pod -n chrono-system -o jsonpath="{.items[0].spec.containers[0].image}"`), `/readyz` returns `200`, and `kube-scheduler` is healthy.
6. **Failure Conditions & Next Action:** If prior image/chart is missing, escalate immediately to **Kubernetes Administrator** and **Platform Operator**; do not delete namespaces or cluster resources.
7. **Evidence to Retain:** `helm history`, restored pod image, `kube-scheduler` logs, and rollback decision record.
8. **Cleanup / Recovery:** Run `runbooks/RECOVERY-AND-RECONCILIATION.md` if state remains inconsistent.
