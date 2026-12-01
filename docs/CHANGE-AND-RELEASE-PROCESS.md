# Chrono Change and Release Process

## Mandatory Gates

1. **Part 1–3 Regression & Offline Validation:** Unit tests (`test_*.py`), image verification, Helm lint/render, and `kind` scheduling validation must pass on the release candidate.
2. **Dual-Track Packaging:** Both the forward release bundle (`v1.1`) and the previous approved release's **rollback package** must be built, checksummed, transferred, and verified onsite **before** any production change begins.
3. **Onsite Rollback Artifact Gate:** Rollout is strictly prohibited if the previous approved image, chart, values, and scheduler configuration are missing or fail SHA-256 verification at the target site.
4. **Customer Change-Board Approval:** Written approval in `release/CUSTOMER-CHANGE-BOARD-PACK.md` (with approved maintenance window, observation window, and numeric rollback thresholds) is required prior to execution.
5. **Dual-Track Rollback:** Rollback procedures must cover both `helm rollback` (or redeployment) and external `kube-scheduler` configuration restoration.
