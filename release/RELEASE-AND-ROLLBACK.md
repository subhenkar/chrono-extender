# Chrono v1.1 Release and Rollback Plan

## 1. Release Identity

A v1.1 release is uniquely identified across:
- Application version (`app/chrono/__init__.py` `__version__`)
- Container image tag and SHA-256 digest (`chrono/placement-webhook:<version>@sha256:<digest>`)
- Helm chart `version` and `appVersion` (`helm/placement-webhook/Chart.yaml`)
- Offline bundle version, `bundle-manifest.json`, and `SHA256SUMS`
- Git release commit and rendered manifest (`rendered/placement-webhook.yaml`)

## 2. Connected-Side Release Preparation

1. Confirm clean release commit and run `Test-ChronoPart1.ps1`.
2. Build and verify the v1.1 image (`build-chrono-image.ps1`, `verify-chrono-image.ps1`).
3. Validate Helm chart (`validate-chrono-chart.ps1`).
4. Build and verify the v1.1 offline bundle (`build-offline-bundle.ps1`).
5. Package and verify the **previous approved release's rollback bundle** (`release/artifacts/rollback/<previous-release>/`).
6. Complete `release/CUSTOMER-CHANGE-BOARD-PACK.md` and obtain change-board approval.

## 3. Target-Site Transfer & Pre-Change Gate

1. Transfer both the v1.1 forward bundle and the rollback bundle via the customer-authorized offline transfer path.
2. Run `.\scripts\verify-offline-bundle.ps1` on **both** bundles after transfer.
3. **Hard Gate:** If the onsite rollback artifact is missing, incomplete, or fails SHA-256 verification, **ABORT** immediately.
4. Back up current Helm values (`helm get values chrono -n chrono-system`) and host `kube-scheduler` configuration.

## 4. Rollout Sequence

> Note: Chrono's single-service `ClusterIP` + `Deployment` topology uses `RollingUpdate`; no automated canary controller is present.

1. Record pre-change state (`collect-validation-evidence.ps1`).
2. Import v1.1 image (`load-image.ps1`).
3. Apply Helm upgrade (`deploy-chrono-offline.ps1`).
4. Update `kube-scheduler-config.yaml` and reconcile `kube-scheduler` **only if** the release changes scheduler configuration.
5. Verify `/healthz`, `/readyz`, `kube-scheduler` `--config`, and controlled scheduling validation (`POST-DEPLOYMENT-VALIDATION.md`).
6. Monitor customer-approved observation window (`[Customer to complete]`), then record Go/No-Go closure.
