# Chrono Offline Bundle Guide

## Contents

- `images/chrono-image.tar`: Exported `chrono/placement-webhook:1.0.0` container image.
- `charts/placement-webhook-1.0.0.tgz`: Packaged Helm chart.
- `config/kind-config.yaml`: `kind` cluster topology with `kube-scheduler` `--config` wiring.
- `config/kube-scheduler-config.yaml`: Canonical `KubeSchedulerConfiguration`.
- `scripts/`: Offline verification, registry/image loading, kind cluster creation, deployment, network isolation, scheduling validation, and evidence collection scripts.
- `bundle-manifest.json` & `SHA256SUMS`: Integrity manifest and SHA-256 checksums.

## Prerequisites (Windows 11 Workstation)

- Docker Desktop running (`linux/amd64` containers)
- `kind`, `kubectl`, `helm` (v3), and `git` on `PATH`
- PowerShell 5.1+

## Workflow

1. Build bundle (connected): `.\scripts\build-offline-bundle.ps1 -Version "1.0.0" -OutputDirectory ".\dist\chrono-1.0.0"`
2. Verify bundle: `.\scripts\verify-offline-bundle.ps1 -BundlePath ".\dist\chrono-1.0.0"`
3. Create kind cluster + local registry: `.\offline\scripts\create-kind-cluster.ps1 -BundlePath ".\dist\chrono-1.0.0"`
4. Deploy offline: `.\scripts\deploy-offline.ps1 -BundlePath ".\dist\chrono-1.0.0"`
5. Run network-isolated validation:
   - `.\offline\scripts\block-outbound-network.ps1 -Enable`
   - `.\offline\scripts\run-scheduling-validation.ps1 -BundlePath ".\dist\chrono-1.0.0"`
   - `.\offline\scripts\block-outbound-network.ps1 -Disable`
6. Collect evidence: `.\offline\scripts\collect-validation-evidence.ps1 -OutputDirectory ".\offline\evidence"`
7. Cleanup: `.\scripts\validate-local-cluster.ps1 -Cleanup`
