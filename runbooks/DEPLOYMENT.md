# Runbook: Deployment

1. **Purpose:** Deploy Chrono (`placement-webhook`) from the verified offline bundle and activate the `gpu-scheduler` profile on self-managed control planes.
2. **Required Permissions & Prerequisites:** Completed `PRE-INSTALLATION-CHECKLIST.md`; target image imported into cluster registry; control-plane host access for `kube-scheduler`.
3. **Impact / Risk:** Low risk for Helm install in `chrono-system`; **medium/high risk** when modifying `/etc/kubernetes/manifests/kube-scheduler.yaml` (restarts `kube-scheduler`).
4. **Exact Commands:**
   ```powershell
   .\offline\scripts\load-image.ps1 -BundlePath "<bundle-path>"
   .\offline\scripts\deploy-chrono-offline.ps1 -BundlePath "<bundle-path>" -Namespace chrono-system -ReleaseName chrono
   ```
   > **WARNING:** `helm upgrade --install` deploys Chrono and renders the ConfigMap, but **does not activate `kube-scheduler`**. Follow `scheduler\README.md` Profile A to mount `kube-scheduler-config.yaml` and pass `--config=/etc/kubernetes/chrono-scheduler-config.yaml` on control-plane nodes.
5. **Expected Output:** `deployment "chrono-placement-webhook" successfully rolled out` and `kube-scheduler` running with `--config=/etc/kubernetes/chrono-scheduler-config.yaml`.
6. **Failure Conditions & Next Action:** If rollout stalls or `kube-scheduler` fails to restart, execute `runbooks/ROLLBACK.md` immediately.
7. **Evidence to Retain:** Helm output, `kubectl get pods,svc,endpoints -n chrono-system`, and `kube-scheduler` pod spec/logs.
8. **Cleanup / Recovery:** Follow `runbooks/ROLLBACK.md`.
