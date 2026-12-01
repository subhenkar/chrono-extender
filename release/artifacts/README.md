# Release & Rollback Artifacts Convention

Binary release archives are stored in the customer-authorized artifact transfer location (not committed to Git). Expected layout:

```text
release/artifacts/
├── v1.1/
│   ├── chrono-image.tar
│   ├── placement-webhook-<chart-version>.tgz
│   ├── values.yaml
│   ├── kube-scheduler-config.yaml
│   ├── bundle-manifest.json
│   ├── SHA256SUMS
│   ├── RELEASE-NOTES.md
│   └── rendered/placement-webhook.yaml
└── rollback/<previous-approved-release>/
    ├── chrono-image.tar
    ├── placement-webhook-<chart-version>.tgz
    ├── values.yaml
    ├── kube-scheduler-config.yaml
    ├── bundle-manifest.json
    ├── SHA256SUMS
    └── ROLLBACK-INSTRUCTIONS.md
```

Never store kubeconfig files, credentials, private keys, or unredacted secrets in `release/artifacts/`.
