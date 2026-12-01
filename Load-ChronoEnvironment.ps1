[CmdletBinding()]
param(
    [string]$EnvFile
)

$ErrorActionPreference = "Stop"

# Resolve the script directory safely for both normal and dot-sourced execution.
$scriptRoot = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptRoot)) {
    $invokedPath = $MyInvocation.MyCommand.Path
    if (-not [string]::IsNullOrWhiteSpace($invokedPath)) {
        $scriptRoot = Split-Path -Parent $invokedPath
    } else {
        $scriptRoot = (Get-Location).Path
    }
}

if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    $EnvFile = Join-Path $scriptRoot ".env"
} elseif (-not [IO.Path]::IsPathRooted($EnvFile)) {
    $EnvFile = Join-Path $scriptRoot $EnvFile
}

function Expand-WindowsEnvironmentVariables {
    param([Parameter(Mandatory)][string]$Value)
    return [Environment]::ExpandEnvironmentVariables($Value.Trim())
}

if (-not (Test-Path -LiteralPath $EnvFile -PathType Leaf)) {
    throw "Chrono environment file not found: $EnvFile"
}

$config = @{}
foreach ($line in Get-Content -LiteralPath $EnvFile) {
    $trimmed = $line.Trim()
    if (-not $trimmed -or $trimmed.StartsWith("#")) { continue }
    $separator = $trimmed.IndexOf("=")
    if ($separator -lt 1) { continue }
    $key = $trimmed.Substring(0, $separator).Trim()
    $value = $trimmed.Substring($separator + 1).Trim()
    $config[$key] = Expand-WindowsEnvironmentVariables $value
}

$searchRoots = @()
foreach ($key in @("CHRONO_WINGET_LINKS", "CHRONO_WINGET_PACKAGES")) {
    if ($config.ContainsKey($key) -and (Test-Path -LiteralPath $config[$key] -PathType Container)) {
        $searchRoots += $config[$key]
    }
}

$defaultLinks = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links"
if ((Test-Path -LiteralPath $defaultLinks -PathType Container) -and $searchRoots -notcontains $defaultLinks) {
    $searchRoots += $defaultLinks
}

$toolPaths = @{}
$packageRoot = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages"

foreach ($tool in @("helm.exe", "kind.exe")) {
    $found = $null

    foreach ($root in $searchRoots) {
        $candidate = Join-Path $root $tool
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            $found = (Get-Item -LiteralPath $candidate).DirectoryName
            break
        }
    }

    if (-not $found -and (Test-Path -LiteralPath $packageRoot -PathType Container)) {
        $match = Get-ChildItem -LiteralPath $packageRoot -Filter $tool -File -Recurse -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($match) { $found = $match.DirectoryName }
    }

    if ($found) {
        $toolPaths[$tool] = $found
        if (($env:Path -split ";") -notcontains $found) {
            $env:Path = "$found;$env:Path"
        }
    }
}

Write-Host "`nChrono local environment (current PowerShell session only)" -ForegroundColor Cyan
$missing = @()
foreach ($tool in @("helm.exe", "kind.exe")) {
    $commandName = [IO.Path]::GetFileNameWithoutExtension($tool)
    $command = Get-Command $commandName -ErrorAction SilentlyContinue
    if ($command) {
        Write-Host ("{0}: {1}" -f $commandName, $command.Source) -ForegroundColor Green
    } else {
        Write-Host ("{0}: NOT FOUND" -f $commandName) -ForegroundColor Red
        $missing += $tool
    }
}

if ($missing.Count -gt 0) {
    throw "Could not locate required executable(s): $($missing -join ', '). Check WinGet installation and .env paths."
}

Write-Host "`nVersion checks:" -ForegroundColor Cyan
helm version
kind version

Write-Host "`nEnvironment loaded. No machine/user PATH or execution policy was changed." -ForegroundColor Green
