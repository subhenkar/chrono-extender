# Chrono SVPQ firewall correction

Replace this repository file:

`offline/scripts/block-outbound-network.ps1`

with the file at the same path in this package.

## What changed

- Adds IPv6 global-unicast blocking (`2000::/3`) alongside the existing IPv4 public ranges.
- Keeps the rule name `Chrono-Part3-Block-Outbound`, so the orchestrator's `-Enable` and `-Disable` calls remain compatible.
- Uses `-Profile Any` and `-Protocol Any`.
- Removes only the Chrono-specific rule; it does not alter unrelated firewall rules.
- Preserves loopback, RFC1918, IPv4 link-local, IPv6 link-local, and IPv6 unique-local ranges.
- Verifies that the rule was created enabled, outbound, and with Block action.
- Does not disable the network adapter or change DNS settings.

## Apply

Open PowerShell **as Administrator**, change to the repository root, and replace the file. Then use the normal process-scoped execution-policy bypass if required.

Enable:
```powershell
.\offline\scripts\block-outbound-network.ps1 -Enable
```

Disable:
```powershell
.\offline\scripts\block-outbound-network.ps1 -Disable
```

The end-to-end orchestrator already invokes `-Disable` in its `finally` block after the scheduling validation section. If the run is forcibly interrupted, manually run the Disable command from an elevated PowerShell window.

## Important qualification boundary

This rule blocks public IPv4 ranges and IPv6 global-unicast destinations from the Windows host. It does not, by itself, prove that every possible egress path from Docker Desktop/WSL2/Hyper-V is blocked. The existing in-cluster HTTPS probe is still required. Record the rule state and probe result as evidence. Do not claim a complete air-gap solely from the presence of this host firewall rule.
