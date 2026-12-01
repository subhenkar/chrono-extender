# Runbook: Upgrade

1. **Purpose:** Perform a controlled upgrade of Chrono to an approved target release (e.g., `v1.1`).
2. **Required Permissions & Prerequisites:** Completed `PRE-INSTALLATION-CHECKLIST.md`, signed `CUSTOMER-CHANGE-BOARD-PACK.md`, and verified onsite rollback artifacts.
3. **Impact / Risk:** Brief pod replacement during `RollingUpdate`; scheduler disruption only if `kube-scheduler-config.yaml` changes.
4. **Exact Commands:**
   ```powershell
   # 1. Verify forward and rollback bundles
   .\scripts\verify-offline-bundle.ps1 -BundlePath "<forward-bundle-path>"
   .\scripts\verify-offline-bundle.ps1 -BundlePath "<rollback-bundle-path>"

   # 2. Backup current Helm values and scheduler config
   helm get values chrono -n chrono-system -o yaml | Set-Content .\backup-values.yaml -Encoding utf8

   # 3. Import new image and upgrade Helm release
   .\offline\scripts\load-image.ps1 -BundlePath "<forward-bundle-path>"
   .\offline\scripts\deploy-chrono-offline.ps1 -BundlePath "<forward-bundle-path>" -Namespace chrono-system -ReleaseName chrono
   ```
   Apply `kube-scheduler-config.yaml` changes only if required by the target release.
5. **Expected Output:** New Chrono pod Ready; `POST-DEPLOYMENT-VALIDATION.md` passes; customer-approved observation window (`[Customer to complete]`) completes cleanly.
6. **Failure Conditions & Next Action:** If any rollback trigger fires, execute `runbooks/ROLLBACK.md`.
7. **Evidence to Retain:** `backup-values.yaml`, bundle verification logs, `helm history chrono -n chrono-system`, and validation evidence.
8. **Cleanup / Recovery:** Execute `runbooks/ROLLBACK.md` if hold/abort is declared.
