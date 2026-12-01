<#
.SYNOPSIS
    Enables or disables Chrono-scoped outbound internet blocking for offline validation.

.DESCRIPTION
    Creates/removes only the Windows Firewall rule named Chrono-Part3-Block-Outbound.
    The rule blocks public IPv4 address ranges and IPv6 global-unicast space while
    preserving IPv4 RFC1918, IPv4 loopback/link-local, IPv6 loopback, IPv6
    link-local, and IPv6 unique-local traffic used by local cluster networking.

    This is a host-level outbound firewall rule. It does not disable the network
    adapter, change DNS configuration, or modify any other firewall rule.

    Requires an elevated (Administrator) PowerShell session.
#>

[CmdletBinding()]
param(
    [switch]$Enable,
    [switch]$Disable
)

$ErrorActionPreference = "Stop"
$RuleName = "Chrono-Part3-Block-Outbound"

if ($Enable -eq $Disable) {
    throw "Specify exactly one of -Enable or -Disable."
}

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $IsAdmin) {
    throw "Modifying Windows Firewall rules requires an elevated (Administrator) PowerShell session."
}

try {
    if ($Enable) {
        # Remove only a prior Chrono rule so repeated runs remain deterministic.
        $Existing = Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue
        if ($Existing) {
            $Existing | Remove-NetFirewallRule
        }

        # IPv4 public ranges. RFC1918, loopback, link-local, multicast, and
        # reserved high space are excluded so local cluster paths remain available.
        $IPv4PublicRanges = @(
            "1.0.0.0-9.255.255.255",
            "11.0.0.0-126.255.255.255",
            "128.0.0.0-169.253.255.255",
            "169.255.0.0-172.15.255.255",
            "172.32.0.0-192.167.255.255",
            "192.169.0.0-223.255.255.255"
        )

        # IPv6 global unicast allocation. This blocks ordinary public IPv6
        # internet destinations while preserving ::1, fe80::/10 link-local,
        # fc00::/7 unique-local, and ff00::/8 multicast.
        $IPv6PublicRanges = @(
            "2000::/3"
        )

        $BlockedRemoteRanges = @($IPv4PublicRanges) + @($IPv6PublicRanges)

        New-NetFirewallRule `
            -DisplayName $RuleName `
            -Description "Chrono SVPQ temporary outbound block: public IPv4 and IPv6 global-unicast destinations only." `
            -Direction Outbound `
            -Action Block `
            -Profile Any `
            -Protocol Any `
            -RemoteAddress $BlockedRemoteRanges `
            -Enabled True | Out-Null

        $Created = Get-NetFirewallRule -DisplayName $RuleName -ErrorAction Stop
        if (-not $Created -or $Created.Enabled -ne "True" -or $Created.Direction -ne "Outbound" -or $Created.Action -ne "Block") {
            throw "Chrono firewall rule was not created in the expected enabled outbound-block state."
        }

        Write-Host "PASS: Chrono outbound public-network block enabled." -ForegroundColor Green
        Write-Host "Rule: $RuleName"
        Write-Host "IPv4 ranges: $($IPv4PublicRanges.Count); IPv6 ranges: $($IPv6PublicRanges.Count)"
        Write-Host "Preserved: loopback, IPv4 RFC1918, IPv4 link-local, IPv6 link-local, IPv6 unique-local."
    }
    else {
        $Existing = Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue
        if ($Existing) {
            $Existing | Remove-NetFirewallRule
            Write-Host "PASS: Chrono outbound public-network block removed ($RuleName)." -ForegroundColor Green
        }
        else {
            Write-Host "No active firewall rule '$RuleName' found."
        }
    }
}
catch {
    Write-Error "FAIL: $_"
    throw
}
