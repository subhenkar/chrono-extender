# Chrono Engineering Decisions Log

This is the authoritative engineering decision record for Chrono.

## Accepted Decisions (Parts 1–3)

1. **ED-001 — Native Scheduler Accounting (`ignoredByScheduler: false`):** Kubernetes `kube-scheduler` remains authoritative for pod-to-GPU allocation accounting. Chrono evaluates `Node.status.allocatable` for feasibility filtering and `capacity-binpack` scoring without maintaining a separate GPU allocation ledger.
2. **ED-002 — Python 3.12+ Standard-Library Runtime:** Chrono uses only the Python standard library (`http.server.ThreadingHTTPServer`) with zero third-party runtime dependencies and zero runtime file writes, enabling `readOnlyRootFilesystem: true` and UID/GID `10001:10001`.
3. **ED-003 — Strict Integer GPU Quantities & Container Semantics:** `parse_gpu_quantity` accepts only non-negative integers and ASCII digit strings. Init sidecars (`restartPolicy: Always`) use cumulative accounting; pod-level `spec.resources` is explicitly rejected with HTTP 400.
4. **ED-004 — Non-Ignorable Extender (`ignorable: false`, `httpTimeout: 5s`, `nodeCacheCapable: false`):** Extender failures fail closed rather than silently bypassing GPU placement policy, and `kube-scheduler` sends full `Nodes.items` objects.
5. **ED-005 — Digest-Pinned Base Image & Immutable Release Tags:** `Dockerfile` pins `python:3.12-slim` by SHA-256 index digest; `latest` and `dev` tags are rejected by build scripts and Helm templates.
6. **ED-006 — Optional PDB (`enabled: false` by default):** Single-replica default deployments disable PDB to avoid blocking voluntary node drains.
7. **ED-007 — `kind` Scheduler Activation & Synthetic GPU Fixture (Part 3):** Local validation uses `extraMounts` + `kubeadmConfigPatches` (`--config=/etc/kubernetes/chrono-scheduler-config.yaml`) on `kindest/node:v1.34.0`, `kubectl patch node --subresource=status`, and scoped Windows Firewall rule `Chrono-Part3-Block-Outbound`.

## Part 4 Operational & Release Decisions

8. **ED-008 — Supported Production Topology & Transport Boundary:** Only self-managed control planes allowing `kube-scheduler --config` are directly supported; managed control planes require provider-verified extender support. In-cluster transport is plain HTTP unless customer-managed TLS is provisioned.
9. **ED-009 — Evidence-Only Postmortem Standard:** `incident/POSTMORTEM.md` cites only verified original files under `incident/evidence/` (kept byte-for-byte immutable) and explicitly labels `Confirmed`, `Inferred`, `Unknown`, and `Not evidenced`.
10. **ED-010 — Hard Onsite Rollback Artifact Gate & Change-Board Approval:** No v1.1 production rollout may start until the previous approved release's rollback artifacts are physically present and SHA-256 verified onsite and the customer change board approves `release/CUSTOMER-CHANGE-BOARD-PACK.md`.
