# Customer Change-Board Pack — Chrono v1.1

| Field | Value |
| :--- | :--- |
| **1. Change Title & Release ID** | Chrono GPU Scheduling Extender Upgrade to `[Target v1.1 Tag / Digest]` |
| **2. Business / Technical Purpose** | Deploy approved Chrono v1.1 release in air-gapped/restricted cluster |
| **3. Scope & Affected Components** | `chrono-system` Deployment/Service/ConfigMap; control-plane `kube-scheduler` (if config changed) |
| **4. Out-of-Scope Items** | Physical GPU driver/device-plugin changes; unrelated workloads |
| **5. Current & Target Versions** | Current: `[Customer to complete]` -> Target: `[Target v1.1 — Approval required]` |
| **6. Deployment Topology** | `[Customer to complete: self-managed kubeadm / approved profile]` |
| **7. Planned Change Sequence** | Per `release/RELEASE-AND-ROLLBACK.md` Section 4 |
| **8. Expected Impact** | Brief Chrono pod replacement (`RollingUpdate`); `gpu-scheduler` pods remain `Pending` if extender is briefly unavailable (`ignorable: false`) |
| **9. Risk Assessment** | Controlled via offline SHA-256 verification and mandatory onsite rollback artifacts |
| **10. Preconditions & Dependencies** | `V1.1-RELEASE-CHECKLIST.md` (`REL-01`..`REL-08`) complete |
| **11. Offline Transfer & Integrity** | Verified via `.\scripts\verify-offline-bundle.ps1` |
| **12. Onsite Rollback Confirmation** | Location: `[Customer to complete]` / SHA-256 verified: `[Approval required]` |
| **13. Rollback Triggers & Authority** | Triggers/thresholds: `[Customer to complete]`; Authority: Service Owner + Change Approver |
| **14. Validation Plan** | `runbooks/POST-DEPLOYMENT-VALIDATION.md` |
| **15. Observation Window** | `[Customer to complete — e.g., duration and signals]` |
| **16. Communications & Escalation** | `[Customer to complete — operator/approver channels]` |
| **17. Change Window** | `[Customer to complete — UTC start/end]` |
| **18. Required Approvals** | Customer Change Board: `[Approval required]` / Service Owner: `[Approval required]` |
| **19. Go / No-Go Decision** | `[ ] GO  [ ] NO-GO` — Signed: `[Approval required]` |
| **20. Completion & Closure Evidence** | Attach `offline/evidence/<timestamp>/` and `helm status chrono -n chrono-system` |
