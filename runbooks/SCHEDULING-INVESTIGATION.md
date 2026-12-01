# Runbook: Scheduling Investigation

1. **Purpose:** Investigate why a GPU pod remains `Pending`, is rejected, or binds to an unexpected node.
2. **Required Permissions & Prerequisites:** `kubectl` read access to target workload namespace, `chrono-system`, `kube-system`, and cluster `nodes`.
3. **Impact / Risk:** Read-only investigation. **Do not infer live free GPU capacity from `Node.status.allocatable` alone.**
4. **Exact Commands:**
   ```powershell
   kubectl get pod <pod-name> -n <namespace> -o yaml
   kubectl describe pod <pod-name> -n <namespace>
   kubectl get nodes -o custom-columns="NAME:.metadata.name,GPU_ALLOC:.status.allocatable.nvidia\.com/gpu"
   kubectl logs -n kube-system -l component=kube-scheduler --tail=200
   kubectl logs -n chrono-system -l app.kubernetes.io/name=placement-webhook --tail=200
   ```
5. **Expected Output:** Pod specifies `schedulerName: gpu-scheduler`, valid integer `nvidia.com/gpu` request, and Chrono logs show `POST /filter status=200` and `POST /prioritize status=200`.
6. **Failure Conditions & Next Action:**
   - `schedulerName` != `gpu-scheduler` -> workload bypassed Chrono.
   - HTTP `400` in Chrono logs -> invalid GPU quantity or unsupported `spec.resources`.
   - Extender timeout/unreachable (`ignorable: false`) -> run `HEALTH-AND-DIAGNOSTICS.md`.
7. **Evidence to Retain:** Pod YAML, pod events, node `allocatable` table, and scheduler/Chrono logs.
8. **Cleanup / Recovery:** None (read-only).
