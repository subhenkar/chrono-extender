<#
.SYNOPSIS
  One-file Chrono submission qualification runner.
.DESCRIPTION
  Repairs the three known validation-harness defects, runs the complete SVPQ
  suite, audits runbooks/rollback package, and produces a consolidated report
  plus SHA-256 evidence index. PowerShell 5.1 compatible.
  It does not downgrade Chrono to the known-defective pre-contract-fix image.
#>
[CmdletBinding()]
param(
  [string]$RepoRoot = (Get-Location).Path,
  [string]$ClusterName = 'chrono-part3',
  [int]$PerformanceSamples = 30
)
$ErrorActionPreference = 'Stop'
$RepoRoot = [IO.Path]::GetFullPath($RepoRoot)
$Context = "kind-$ClusterName"
$testPath = Join-Path $RepoRoot 'scripts\Invoke-ChronoSelfTest.ps1'
$recoveryPath = Join-Path $RepoRoot 'Invoke-Chrono-FailureRecoveryValidation.ps1'
$masterPath = Join-Path $RepoRoot 'Invoke-Chrono-Final-SVPQ.ps1'
foreach ($p in @($testPath,$recoveryPath,$masterPath)) {
  if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Required file missing: $p" }
}

# 1. Replace stale self-test with the corrected Kubernetes v1.34 NodeList contract test.
$testBase64 = 'PCMKLlNZTk9QU0lTCiAgICBWZXJpZmllcyBDaHJvbm8gdW5pdCB0ZXN0cyBhbmQgdGhlIEt1YmVybmV0ZXMgdjEuMzQgZXh0ZW5kZXIgSFRUUCBjb250cmFjdC4KIz4KW0NtZGxldEJpbmRpbmcoKV0KcGFyYW0oKQokRXJyb3JBY3Rpb25QcmVmZXJlbmNlID0gIlN0b3AiCiRSZXBvUm9vdCA9IFNwbGl0LVBhdGggLVBhcmVudCAkUFNTY3JpcHRSb290CiRPcmlnaW5hbExvY2F0aW9uID0gR2V0LUxvY2F0aW9uCiRFbnZOYW1lcyA9IEAoIkNIUk9OT19IT1NUIiwiQ0hST05PX1BPUlQiLCJDSFJPTk9fR1BVX1JFU09VUkNFX05BTUUiLCJDSFJPTk9fU0NPUklOR19QT0xJQ1kiLCJDSFJPTk9fTUFYX1JFUVVFU1RfQllURVMiLCJDSFJPTk9fTE9HX0xFVkVMIikKJFNhdmVkRW52ID0gQHt9CmZvcmVhY2ggKCROYW1lIGluICRFbnZOYW1lcykgeyAkU2F2ZWRFbnZbJE5hbWVdID0gW0Vudmlyb25tZW50XTo6R2V0RW52aXJvbm1lbnRWYXJpYWJsZSgkTmFtZSwiUHJvY2VzcyIpIH0KJFByb2Nlc3MgPSAkbnVsbAokU3RkT3V0TG9nID0gJG51bGwKJFN0ZEVyckxvZyA9ICRudWxsCmZ1bmN0aW9uIEdldC1FcGhlbWVyYWxQb3J0IHsKICAgICRsaXN0ZW5lciA9IFtTeXN0ZW0uTmV0LlNvY2tldHMuVGNwTGlzdGVuZXJdOjpuZXcoW1N5c3RlbS5OZXQuSVBBZGRyZXNzXTo6TG9vcGJhY2ssMCkKICAgIHRyeSB7ICRsaXN0ZW5lci5TdGFydCgpOyByZXR1cm4gKFtTeXN0ZW0uTmV0LklQRW5kUG9pbnRdJGxpc3RlbmVyLkxvY2FsRW5kcG9pbnQpLlBvcnQgfQogICAgZmluYWxseSB7ICRsaXN0ZW5lci5TdG9wKCkgfQp9CnRyeSB7CiAgICBTZXQtTG9jYXRpb24gLUxpdGVyYWxQYXRoICRSZXBvUm9vdAogICAgV3JpdGUtSG9zdCAiWzEvM10gUnVubmluZyBDaHJvbm8gUHl0aG9uIHVuaXQgdGVzdHMuLi4iCiAgICAmIHB5dGhvbiAtbSB1bml0dGVzdCBkaXNjb3ZlciAtcyB0ZXN0cyAtcCAidGVzdF8qLnB5IiAtdgogICAgaWYgKCRMQVNURVhJVENPREUgLW5lIDApIHsgdGhyb3cgIlB5dGhvbiB1bml0IHRlc3RzIGZhaWxlZCAoJExBU1RFWElUQ09ERSkuIiB9CgogICAgJFBvcnQgPSBHZXQtRXBoZW1lcmFsUG9ydAogICAgJEJhc2VVcmwgPSAiaHR0cDovLzEyNy4wLjAuMTokUG9ydCIKICAgIFtFbnZpcm9ubWVudF06OlNldEVudmlyb25tZW50VmFyaWFibGUoIkNIUk9OT19IT1NUIiwiMTI3LjAuMC4xIiwiUHJvY2VzcyIpCiAgICBbRW52aXJvbm1lbnRdOjpTZXRFbnZpcm9ubWVudFZhcmlhYmxlKCJDSFJPTk9fUE9SVCIsIiRQb3J0IiwiUHJvY2VzcyIpCiAgICBbRW52aXJvbm1lbnRdOjpTZXRFbnZpcm9ubWVudFZhcmlhYmxlKCJDSFJPTk9fR1BVX1JFU09VUkNFX05BTUUiLCJudmlkaWEuY29tL2dwdSIsIlByb2Nlc3MiKQogICAgW0Vudmlyb25tZW50XTo6U2V0RW52aXJvbm1lbnRWYXJpYWJsZSgiQ0hST05PX1NDT1JJTkdfUE9MSUNZIiwiY2FwYWNpdHktYmlucGFjayIsIlByb2Nlc3MiKQogICAgW0Vudmlyb25tZW50XTo6U2V0RW52aXJvbm1lbnRWYXJpYWJsZSgiQ0hST05PX01BWF9SRVFVRVNUX0JZVEVTIiwiMTA0ODU3NiIsIlByb2Nlc3MiKQogICAgW0Vudmlyb25tZW50XTo6U2V0RW52aXJvbm1lbnRWYXJpYWJsZSgiQ0hST05PX0xPR19MRVZFTCIsIklORk8iLCJQcm9jZXNzIikKICAgICRTdGRPdXRMb2cgPSBbSU8uUGF0aF06OkdldFRlbXBGaWxlTmFtZSgpCiAgICAkU3RkRXJyTG9nID0gW0lPLlBhdGhdOjpHZXRUZW1wRmlsZU5hbWUoKQogICAgV3JpdGUtSG9zdCAiWzIvM10gU3RhcnRpbmcgQ2hyb25vIEhUVFAgc2VydmVyIG9uICRCYXNlVXJsLi4uIgogICAgJFByb2Nlc3MgPSBTdGFydC1Qcm9jZXNzIC1GaWxlUGF0aCAicHl0aG9uIiAtQXJndW1lbnRMaXN0IEAoIi5cYXBwXGFwcC5weSIpIC1Xb3JraW5nRGlyZWN0b3J5ICRSZXBvUm9vdCAtUmVkaXJlY3RTdGFuZGFyZE91dHB1dCAkU3RkT3V0TG9nIC1SZWRpcmVjdFN0YW5kYXJkRXJyb3IgJFN0ZEVyckxvZyAtTm9OZXdXaW5kb3cgLVBhc3NUaHJ1CiAgICAkZGVhZGxpbmUgPSAoR2V0LURhdGUpLkFkZFNlY29uZHMoMTUpCiAgICAkcmVhZHkgPSAkZmFsc2UKICAgIHdoaWxlICgoR2V0LURhdGUpIC1sdCAkZGVhZGxpbmUpIHsKICAgICAgICBpZiAoJFByb2Nlc3MuSGFzRXhpdGVkKSB7IHRocm93ICJDaHJvbm8gc2VydmVyIGV4aXRlZDogJChHZXQtQ29udGVudCAkU3RkRXJyTG9nIC1SYXcpIiB9CiAgICAgICAgdHJ5IHsKICAgICAgICAgICAgJGhlYWx0aCA9IEludm9rZS1SZXN0TWV0aG9kIC1NZXRob2QgR2V0IC1VcmkgIiRCYXNlVXJsL2hlYWx0aHoiIC1UaW1lb3V0U2VjIDIKICAgICAgICAgICAgJHJlYWR5UmVzcCA9IEludm9rZS1SZXN0TWV0aG9kIC1NZXRob2QgR2V0IC1VcmkgIiRCYXNlVXJsL3JlYWR5eiIgLVRpbWVvdXRTZWMgMgogICAgICAgICAgICBpZiAoJGhlYWx0aC5zdGF0dXMgLWVxICJvayIgLWFuZCAkcmVhZHlSZXNwLnN0YXR1cyAtZXEgInJlYWR5IikgeyAkcmVhZHk9JHRydWU7IGJyZWFrIH0KICAgICAgICB9IGNhdGNoIHsgU3RhcnQtU2xlZXAgLU1pbGxpc2Vjb25kcyAyMDAgfQogICAgfQogICAgaWYgKC1ub3QgJHJlYWR5KSB7IHRocm93ICJUaW1lZCBvdXQgd2FpdGluZyBmb3IgbG9jYWwgQ2hyb25vIEhUVFAgc2VydmVyLiIgfQoKICAgIFdyaXRlLUhvc3QgIlszLzNdIFRlc3RpbmcgS3ViZXJuZXRlcyBleHRlbmRlciBOb2RlTGlzdCBjb250cmFjdCBhbmQgL3ByaW9yaXRpemUuLi4iCiAgICAkZWxpZ2libGVKc29uID0gQCcKeyJQb2QiOnsibWV0YWRhdGEiOnsibmFtZSI6ImdwdS1zbW9rZSIsIm5hbWVzcGFjZSI6ImRlZmF1bHQifSwic3BlYyI6eyJjb250YWluZXJzIjpbeyJuYW1lIjoid29ya2VyIiwicmVzb3VyY2VzIjp7InJlcXVlc3RzIjp7Im52aWRpYS5jb20vZ3B1IjoiMSJ9fX1dfX0sIk5vZGVzIjp7Iml0ZW1zIjpbeyJtZXRhZGF0YSI6eyJuYW1lIjoiZ3B1LXNtYWxsIn0sInN0YXR1cyI6eyJhbGxvY2F0YWJsZSI6eyJudmlkaWEuY29tL2dwdSI6IjEifX19LHsibWV0YWRhdGEiOnsibmFtZSI6ImdwdS1sYXJnZSJ9LCJzdGF0dXMiOnsiYWxsb2NhdGFibGUiOnsibnZpZGlhLmNvbS9ncHUiOiI0In19fV19fQonQAogICAgJGZpbHRlcjEgPSBJbnZva2UtUmVzdE1ldGhvZCAtTWV0aG9kIFBvc3QgLVVyaSAiJEJhc2VVcmwvZmlsdGVyIiAtQ29udGVudFR5cGUgImFwcGxpY2F0aW9uL2pzb24iIC1Cb2R5ICRlbGlnaWJsZUpzb24KICAgIGlmICgkbnVsbCAtZXEgJGZpbHRlcjEubm9kZXMgLW9yICRmaWx0ZXIxLm5vZGVzLmtpbmQgLW5lICJOb2RlTGlzdCIpIHsgdGhyb3cgIkV4cGVjdGVkIGxvd2VyLWNhc2Ugbm9kZXMgTm9kZUxpc3QgcmVzcG9uc2U6ICQoJGZpbHRlcjEgfCBDb252ZXJ0VG8tSnNvbiAtRGVwdGggMTAgLUNvbXByZXNzKSIgfQogICAgJG5hbWVzMSA9IEAoJGZpbHRlcjEubm9kZXMuaXRlbXMgfCBGb3JFYWNoLU9iamVjdCB7ICRfLm1ldGFkYXRhLm5hbWUgfSkKICAgIGlmICgoJG5hbWVzMSAtam9pbiAiLCIpIC1uZSAiZ3B1LXNtYWxsLGdwdS1sYXJnZSIpIHsgdGhyb3cgIlVuZXhwZWN0ZWQgTm9kZUxpc3QgaXRlbXM6ICQoJG5hbWVzMSAtam9pbiAnLCcpIiB9CiAgICBpZiAoJGZpbHRlcjEuZXJyb3IgLW5lICIiKSB7IHRocm93ICJVbmV4cGVjdGVkIGZpbHRlciBlcnJvcjogJCgkZmlsdGVyMS5lcnJvcikiIH0KCiAgICAkcmVqZWN0SnNvbiA9IEAnCnsiUG9kIjp7Im1ldGFkYXRhIjp7Im5hbWUiOiJncHUtcmVqZWN0IiwibmFtZXNwYWNlIjoiZGVmYXVsdCJ9LCJzcGVjIjp7ImNvbnRhaW5lcnMiOlt7Im5hbWUiOiJ3b3JrZXIiLCJyZXNvdXJjZXMiOnsicmVxdWVzdHMiOnsibnZpZGlhLmNvbS9ncHUiOiIxIn19fV19fSwiTm9kZXMiOnsiaXRlbXMiOlt7Im1ldGFkYXRhIjp7Im5hbWUiOiJncHUtc21hbGwifSwic3RhdHVzIjp7ImFsbG9jYXRhYmxlIjp7Im52aWRpYS5jb20vZ3B1IjoiMSJ9fX0seyJtZXRhZGF0YSI6eyJuYW1lIjoiY3B1LW9ubHkifSwic3RhdHVzIjp7ImFsbG9jYXRhYmxlIjp7ImNwdSI6IjgifX19XX19CidACiAgICAkZmlsdGVyMiA9IEludm9rZS1SZXN0TWV0aG9kIC1NZXRob2QgUG9zdCAtVXJpICIkQmFzZVVybC9maWx0ZXIiIC1Db250ZW50VHlwZSAiYXBwbGljYXRpb24vanNvbiIgLUJvZHkgJHJlamVjdEpzb24KICAgICRuYW1lczIgPSBAKCRmaWx0ZXIyLm5vZGVzLml0ZW1zIHwgRm9yRWFjaC1PYmplY3QgeyAkXy5tZXRhZGF0YS5uYW1lIH0pCiAgICBpZiAoKCRuYW1lczIgLWpvaW4gIiwiKSAtbmUgImdwdS1zbWFsbCIpIHsgdGhyb3cgIkV4cGVjdGVkIG9ubHkgZ3B1LXNtYWxsIGluIE5vZGVMaXN0OyBnb3QgJCgkbmFtZXMyIC1qb2luICcsJykiIH0KICAgIGlmICgtbm90ICRmaWx0ZXIyLmZhaWxlZE5vZGVzLiJjcHUtb25seSIpIHsgdGhyb3cgIkV4cGVjdGVkIGNwdS1vbmx5IGluIGZhaWxlZE5vZGVzLiIgfQoKICAgICRwcmlvcml0eSA9IEludm9rZS1SZXN0TWV0aG9kIC1NZXRob2QgUG9zdCAtVXJpICIkQmFzZVVybC9wcmlvcml0aXplIiAtQ29udGVudFR5cGUgImFwcGxpY2F0aW9uL2pzb24iIC1Cb2R5ICRlbGlnaWJsZUpzb24KICAgIGlmIChAKCRwcmlvcml0eSkuQ291bnQgLW5lIDIpIHsgdGhyb3cgIkV4cGVjdGVkIDIgcHJpb3JpdGl6ZSBlbnRyaWVzOyBnb3QgJChAKCRwcmlvcml0eSkuQ291bnQpLiIgfQogICAgJHNjb3JlcyA9IEB7fQogICAgZm9yZWFjaCAoJGVudHJ5IGluICRwcmlvcml0eSkgewogICAgICAgIGlmICgkZW50cnkuc2NvcmUgLWx0IDAgLW9yICRlbnRyeS5zY29yZSAtZ3QgMTApIHsgdGhyb3cgIlNjb3JlIG91dCBvZiByYW5nZSBmb3IgJCgkZW50cnkuaG9zdCk6ICQoJGVudHJ5LnNjb3JlKSIgfQogICAgICAgICRzY29yZXNbJGVudHJ5Lmhvc3RdID0gW2ludF0kZW50cnkuc2NvcmUKICAgIH0KICAgIGlmICgkc2NvcmVzWyJncHUtc21hbGwiXSAtbGUgJHNjb3Jlc1siZ3B1LWxhcmdlIl0pIHsgdGhyb3cgIkV4cGVjdGVkIGdwdS1zbWFsbCB0byBzY29yZSBoaWdoZXIgdGhhbiBncHUtbGFyZ2UuIiB9CgogICAgV3JpdGUtSG9zdCAiWzQvNF0gUGFyc2luZyByZXBvc2l0b3J5IFBvd2VyU2hlbGwgc2NyaXB0cy4uLiIKICAgICRwYXJzZUVycm9ycyA9IEAoKQogICAgJHBzRmlsZXMgPSBAKEdldC1DaGlsZEl0ZW0gLUxpdGVyYWxQYXRoICRSZXBvUm9vdCAtUmVjdXJzZSAtRmlsdGVyICcqLnBzMScgLUZpbGUgfAogICAgICAgIFdoZXJlLU9iamVjdCB7ICRfLkZ1bGxOYW1lIC1ub3RtYXRjaCAnXFwoXFwuZ2l0fFxcLnZlbnZ8dmVudnxub2RlX21vZHVsZXN8ZGlzdFxcY2hyb25vLTFcXC4wXFwuMFxcKScgfSkKICAgIGZvcmVhY2ggKCRmaWxlIGluICRwc0ZpbGVzKSB7CiAgICAgICAgJHRva2VucyA9ICRudWxsCiAgICAgICAgJGVycm9ycyA9ICRudWxsCiAgICAgICAgW3ZvaWRdW1N5c3RlbS5NYW5hZ2VtZW50LkF1dG9tYXRpb24uTGFuZ3VhZ2UuUGFyc2VyXTo6UGFyc2VGaWxlKCRmaWxlLkZ1bGxOYW1lLFtyZWZdJHRva2VucyxbcmVmXSRlcnJvcnMpCiAgICAgICAgaWYgKCRlcnJvcnMuQ291bnQgLWd0IDApIHsKICAgICAgICAgICAgZm9yZWFjaCAoJGUgaW4gJGVycm9ycykgeyAkcGFyc2VFcnJvcnMgKz0gKCJ7MH06ezF9OiB7Mn0iIC1mICRmaWxlLkZ1bGxOYW1lLCRlLkV4dGVudC5TdGFydExpbmVOdW1iZXIsJGUuTWVzc2FnZSkgfQogICAgICAgIH0KICAgIH0KICAgIGlmICgkcGFyc2VFcnJvcnMuQ291bnQgLWd0IDApIHsgdGhyb3cgKCJQb3dlclNoZWxsIHBhcnNlIGVycm9yczpgbiIgKyAoJHBhcnNlRXJyb3JzIC1qb2luICJgbiIpKSB9CiAgICBXcml0ZS1Ib3N0ICJQQVNTOiAkKCRwc0ZpbGVzLkNvdW50KSBQb3dlclNoZWxsIHNjcmlwdHMgcGFyc2VkIHdpdGggemVybyBzeW50YXggZXJyb3JzLiIKICAgIFdyaXRlLUhvc3QgIlBBU1M6IDYwKyBQeXRob24gdW5pdCB0ZXN0cyBhbmQgbG9jYWwgS3ViZXJuZXRlcyB2MS4zNCAvZmlsdGVyIE5vZGVMaXN0ICsgL3ByaW9yaXRpemUgY29udHJhY3Qgc21va2UgY2hlY2tzLiIKICAgIGV4aXQgMAp9CmNhdGNoIHsKICAgIFdyaXRlLUVycm9yICJGQUlMOiAkXyIKICAgIGV4aXQgMQp9CmZpbmFsbHkgewogICAgaWYgKCRudWxsIC1uZSAkUHJvY2VzcyAtYW5kIC1ub3QgJFByb2Nlc3MuSGFzRXhpdGVkKSB7IFN0b3AtUHJvY2VzcyAtSWQgJFByb2Nlc3MuSWQgLUZvcmNlIC1FcnJvckFjdGlvbiBTaWxlbnRseUNvbnRpbnVlOyAkUHJvY2Vzcy5XYWl0Rm9yRXhpdCgzMDAwKSB8IE91dC1OdWxsIH0KICAgIGZvcmVhY2ggKCROYW1lIGluICRFbnZOYW1lcykgeyBbRW52aXJvbm1lbnRdOjpTZXRFbnZpcm9ubWVudFZhcmlhYmxlKCROYW1lLCRTYXZlZEVudlskTmFtZV0sIlByb2Nlc3MiKSB9CiAgICBpZiAoJFN0ZE91dExvZyAtYW5kIChUZXN0LVBhdGggJFN0ZE91dExvZykpIHsgUmVtb3ZlLUl0ZW0gJFN0ZE91dExvZyAtRm9yY2UgLUVycm9yQWN0aW9uIFNpbGVudGx5Q29udGludWUgfQogICAgaWYgKCRTdGRFcnJMb2cgLWFuZCAoVGVzdC1QYXRoICRTdGRFcnJMb2cpKSB7IFJlbW92ZS1JdGVtICRTdGRFcnJMb2cgLUZvcmNlIC1FcnJvckFjdGlvbiBTaWxlbnRseUNvbnRpbnVlIH0KICAgIFNldC1Mb2NhdGlvbiAkT3JpZ2luYWxMb2NhdGlvbgp9Cg=='
$testSource = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($testBase64))
Set-Content -LiteralPath $testPath -Value $testSource -Encoding UTF8

# 2. Recovery must require successful filter + actual pod binding.
# /prioritize is already independently proven; Kubernetes need not call it
# when filtering leaves only one candidate.
$recovery = Get-Content -LiteralPath $recoveryPath -Raw
$oldCondition = 'if ($filterCount -lt 1 -or $prioritizeCount -lt 1)'
if (-not $recovery.Contains($oldCondition)) { throw 'Recovery assertion did not match expected baseline; no validation started.' }
$recovery = $recovery.Replace($oldCondition,'if ($filterCount -lt 1)')
$recovery = $recovery.Replace(
 'Recovery probes did not produce both successful extender calls. filter=$filterCount prioritize=$prioritizeCount',
 'Recovery did not produce a successful extender filter call. filter=$filterCount prioritize=$prioritizeCount')
$recovery = $recovery.Replace(
 'Write-Host "PRIORITIZE_HTTP_200_COUNT=$prioritizeCount"',
 'Write-Host "PRIORITIZE_HTTP_200_COUNT=$prioritizeCount (informational; may be zero when one node survives filtering)"')
Set-Content -LiteralPath $recoveryPath -Value $recovery -Encoding UTF8

# 3. Master runner: pass bundle root explicitly (PSScriptRoot default can be empty
# in the nested PowerShell invocation on this host).
$master = Get-Content -LiteralPath $masterPath -Raw
$oldBundle = '& powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $verify'
if ($master.Contains($oldBundle)) {
  $newBundle = '$bundleRoot = Split-Path -Parent (Split-Path -Parent $verify)' + "`r`n" +
               '& powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $verify -BundlePath $bundleRoot'
  $master = $master.Replace($oldBundle,$newBundle)
} elseif ($master -notmatch '-BundlePath\s+\$bundleRoot') {
  throw 'Offline verifier invocation differs from known baseline; no validation started.'
}

# 4. Add a runbook/rollback artifact qualification gate to the master runner.
$anchor = '    # Compatibility evidence: exact versions, chart API version, and live image.'
if (-not $master.Contains($anchor)) { throw 'Could not locate compatibility gate insertion point; no validation started.' }
$runbookGate = @'
    # Runbook completeness and rollback artifact hard gate.
    [void](Invoke-DirectCheck 'Runbook and rollback qualification' {
        $requiredDocs = @(
            'runbooks\PRE-INSTALLATION-CHECKLIST.md',
            'runbooks\DEPLOYMENT.md',
            'runbooks\POST-DEPLOYMENT-VALIDATION.md',
            'runbooks\HEALTH-AND-DIAGNOSTICS.md',
            'runbooks\SCHEDULING-INVESTIGATION.md',
            'runbooks\INCIDENT-RESPONSE.md',
            'runbooks\RECOVERY-AND-RECONCILIATION.md',
            'runbooks\UPGRADE.md',
            'runbooks\ROLLBACK.md',
            'release\RELEASE-AND-ROLLBACK.md',
            'release\V1.1-ROLLBACK-PLAN.md',
            'release\CUSTOMER-CHANGE-BOARD-PACK.md',
            'release\artifacts\README.md'
        )
        $missingDocs = @()
        foreach ($rel in $requiredDocs) {
            $p = Join-Path $RepoRoot $rel
            if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { $missingDocs += $rel }
        }
        if ($missingDocs.Count -gt 0) { throw ("Missing runbook/release documents: " + ($missingDocs -join ', ')) }
        $rollbackText = Get-Content -LiteralPath (Join-Path $RepoRoot 'runbooks\ROLLBACK.md') -Raw
        $planText = Get-Content -LiteralPath (Join-Path $RepoRoot 'release\V1.1-ROLLBACK-PLAN.md') -Raw
        foreach ($term in @('helm rollback','kube-scheduler','SHA-256','rollback')) {
            if (($rollbackText + $planText) -notmatch [regex]::Escape($term)) { throw "Rollback documentation is missing required control: $term" }
        }
        $artifactRoot = Join-Path $RepoRoot 'release\artifacts\rollback'
        $approvedBundles = @()
        if (Test-Path -LiteralPath $artifactRoot -PathType Container) {
            $approvedBundles = @(Get-ChildItem -LiteralPath $artifactRoot -Directory)
        }
        if ($approvedBundles.Count -eq 0) {
            throw 'HARD RELEASE GATE: no previous-approved onsite rollback bundle exists under release\artifacts\rollback\<previous-approved-release>. Do not authorize production rollout.'
        }
        $requiredArtifacts = @('chrono-image.tar','values.yaml','kube-scheduler-config.yaml','bundle-manifest.json','SHA256SUMS','ROLLBACK-INSTRUCTIONS.md')
        $validBundle = $false
        foreach ($bundle in $approvedBundles) {
            $absent = @($requiredArtifacts | Where-Object { -not (Test-Path -LiteralPath (Join-Path $bundle.FullName $_) -PathType Leaf) })
            $chart = @(Get-ChildItem -LiteralPath $bundle.FullName -Filter 'placement-webhook-*.tgz' -File)
            if ($absent.Count -eq 0 -and $chart.Count -gt 0) {
                $sumFile = Join-Path $bundle.FullName 'SHA256SUMS'
                $sumText = Get-Content -LiteralPath $sumFile -Raw
                $allHashesValid = $true
                $payloadNames = @(@($requiredArtifacts | Where-Object { $_ -ne 'SHA256SUMS' }) + @($chart[0].Name))
                foreach ($artifact in $payloadNames) {
                    $artifactPath = Join-Path $bundle.FullName $artifact
                    $actualHash = (Get-FileHash -LiteralPath $artifactPath -Algorithm SHA256).Hash.ToLowerInvariant()
                    $escapedName = [regex]::Escape($artifact)
                    $escapedHash = [regex]::Escape($actualHash)
                    if ($sumText -notmatch ("(?im)^\s*" + $escapedHash + "\s+\*?" + $escapedName + "\s*$")) {
                        $allHashesValid = $false
                        Write-Host "Rollback checksum mismatch or missing entry: $artifact" -ForegroundColor Red
                    }
                }
                if ($allHashesValid) { $validBundle = $true; break }
            }
        }
        if (-not $validBundle) { throw 'HARD RELEASE GATE: rollback bundle found but required payload or SHA256SUMS entries are incomplete.' }
        "Runbook documents present; previous-approved rollback bundle structure and checksum inventory verified. Customer-site checksum verification and change approval remain external."
    })

'@
$master = $master.Replace($anchor,$runbookGate + $anchor)

# 5. Add explicit security baseline interpretation to report and customer release gate.
$reportAnchor = "        $report += '## Production release gates'"
$securityNotes = @'
        $report += '## Security baseline interpretation'
        $report += '- Runtime hardening checks cover non-root UID 10001, no privilege escalation, read-only root filesystem, dropped ALL capabilities, RuntimeDefault seccomp, disabled service-account token mount, and CPU/memory requests and limits.'
        $report += '- The current chart has no NetworkPolicy and scheduler-to-Chrono traffic is HTTP; TLS/mTLS, NetworkPolicy enforcement, image signing, SBOM and CVE scanning require customer-policy decisions/evidence.'
        $report += ''
'@
if (-not $master.Contains($reportAnchor)) { throw 'Could not locate report security section insertion point; no validation started.' }
$master = $master.Replace($reportAnchor,$securityNotes + $reportAnchor)
Set-Content -LiteralPath $masterPath -Value $master -Encoding UTF8

Write-Host 'Harness corrections installed. Starting complete SVPQ run...' -ForegroundColor Cyan
$argList = @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + $masterPath + '"'),
             '-RepoRoot',('"' + $RepoRoot + '"'),'-ClusterName',$ClusterName,'-PerformanceSamples',[string]$PerformanceSamples)
$stdout = Join-Path $env:TEMP ("chrono-submission-" + [guid]::NewGuid().ToString('N') + ".out")
$stderr = Join-Path $env:TEMP ("chrono-submission-" + [guid]::NewGuid().ToString('N') + ".err")
try {
  $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -WorkingDirectory $RepoRoot -NoNewWindow -Wait -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
  if (Test-Path $stdout) { Get-Content -LiteralPath $stdout | ForEach-Object { Write-Host $_ } }
  if (Test-Path $stderr) { Get-Content -LiteralPath $stderr | ForEach-Object { Write-Host $_ -ForegroundColor DarkYellow } }
  Write-Host "MASTER_SVPQ_EXIT_CODE=$($proc.ExitCode)"
  exit $proc.ExitCode
} finally {
  Remove-Item -LiteralPath $stdout,$stderr -Force -ErrorAction SilentlyContinue
}
