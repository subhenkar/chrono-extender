# Runbook: Incident Response

1. **Purpose:** Triage, preserve evidence, contain, and recover from Chrono scheduling or extender availability incidents.
2. **Required Permissions & Prerequisites:** Platform Operator, Kubernetes Administrator, Service Owner, and Change Approver roles.
3. **Impact / Risk:** With `ignorable: false`, a Chrono outage blocks scheduling for `gpu-scheduler` pods (running pods are unaffected).
4. **Exact Commands (Triage & Evidence Preservation First):**
   ```powershell
   .\offline\scripts\collect-validation-evidence.ps1 -OutputDirectory ".\offline\evidence"
   kubectl get pods,svc,endpoints -n chrono-system
   kubectl logs -n chrono-system -l app.kubernetes.io/name=placement-webhook --previous --tail=200
   ```
   - **Severity:** `Sev-1` if GPU scheduling is halted cluster-wide; `Sev-2` if degraded/intermittent timeouts; `Sev-3` if non-blocking warning.
   - **Containment:** Restart failed Chrono pod (`kubectl rollout restart deploy/chrono-placement-webhook -n chrono-system`) or initiate `runbooks/ROLLBACK.md` upon **Service Owner** + **Change Approver** authorization.
5. **Expected Output:** Evidence preserved before any destructive action; Chrono `/readyz` restored or rollback executed.
6. **Failure Conditions & Next Action:** If Chrono cannot be restored, revert `kube-scheduler` `--config` per `runbooks/ROLLBACK.md` to restore native scheduling.
7. **Evidence to Retain:** Timestamped directory under `offline/evidence/`, incident decision log, and postmortem input.
8. **Cleanup / Recovery:** Run `runbooks/POST-DEPLOYMENT-VALIDATION.md` and schedule postmortem review.
