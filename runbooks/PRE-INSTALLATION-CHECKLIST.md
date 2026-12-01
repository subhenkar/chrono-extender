# Runbook: Pre-Installation Checklist

1. **Purpose:** Verify target cluster readiness, bundle integrity, control-plane access, and onsite rollback artifacts before installing or upgrading Chrono.
2. **Required Permissions & Prerequisites:** Cluster-admin or namespace + control-plane host access; Helm v3, `kubectl`, and offline bundle present at target site.
3. **Impact / Risk:** Read-only check; zero cluster impact. Skipping checks risks an unrecoverable or non-functional scheduler change.
4. **Exact Commands:**
   ```powershell
   .\scripts\verify-offline-bundle.ps1 -BundlePath "<target-bundle-path>"
   kubectl version
   kubectl get nodes -o wide
   helm list -n chrono-system
   ```
   Confirm onsite rollback artifacts exist and pass SHA-256 verification (`release\artifacts\rollback\<previous-release>\SHA256SUMS`).
   Confirm approved `release\CUSTOMER-CHANGE-BOARD-PACK.md` is signed by **Customer Change Approver** and **Platform Operator**.
5. **Expected Output:** `PASS: All bundle files verified`, healthy Kubernetes nodes, and verified rollback package present onsite.
6. **Failure Conditions & Next Action:** If bundle verification fails, rollback artifacts are missing, or change approval is absent, **ABORT** and escalate to **Service Owner** and **Change Approver**.
7. **Evidence to Retain:** `verify-offline-bundle.ps1` output, `kubectl get nodes` output, pre-change `kube-scheduler` config backup, and signed change pack.
8. **Cleanup / Recovery:** None (read-only).
