# Incident Evidence Inventory

The original incident evidence files reside under `C:\ENSUC\chrono-extender\incident\evidence\` and are **immutable** (never edited, truncated, or reformatted). Because these files were not present in the Part 4 build sandbox, sizes, SHA-256 digests, and time ranges are marked `Pending local execution`.

## Baseline Evidence Files

| Filename | Size (Bytes) | SHA-256 Checksum | Evidence Type | Time Range Covered | Completeness Note |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `ALERT.txt` | *Pending local execution* | *Pending local execution* | Alert payload | *Pending* | Not present in build sandbox |
| `cron.log` | *Pending local execution* | *Pending local execution* | Cron execution log | *Pending* | Not present in build sandbox |
| `dcgm.log` | *Pending local execution* | *Pending local execution* | NVIDIA DCGM log | *Pending* | Not present in build sandbox |
| `deploy.log` | *Pending local execution* | *Pending local execution* | Deployment log | *Pending* | Not present in build sandbox |
| `describe-extender.txt` | *Pending local execution* | *Pending local execution* | `kubectl describe` output | *Pending* | Not present in build sandbox |
| `events.log` | *Pending local execution* | *Pending local execution* | Kubernetes events | *Pending* | Not present in build sandbox |
| `extender.log` | *Pending local execution* | *Pending local execution* | Chrono extender log | *Pending* | Not present in build sandbox |
| `kubelet-worker-2.log` | *Pending local execution* | *Pending local execution* | Kubelet log (worker-2) | *Pending* | Not present in build sandbox |
| `kubelet-worker-3.log` | *Pending local execution* | *Pending local execution* | Kubelet log (worker-3) | *Pending* | Not present in build sandbox |
| `metrics.txt` | *Pending local execution* | *Pending local execution* | Metrics snapshot | *Pending* | Not present in build sandbox |
| `scheduler.log` | *Pending local execution* | *Pending local execution* | `kube-scheduler` log | *Pending* | Not present in build sandbox |

## Local Checksum Command (Read-Only)

Run on `C:\ENSUC\chrono-extender` to populate exact sizes and SHA-256 checksums without modifying any evidence file:

```powershell
Get-ChildItem .\incident\evidence -File | Sort-Object Name | ForEach-Object {
    $Hash = (Get-FileHash -Path $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    [PSCustomObject]@{ File = $_.Name; Bytes = $_.Length; SHA256 = $Hash }
} | Format-Table -AutoSize
```
