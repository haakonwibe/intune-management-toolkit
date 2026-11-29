<#
.SYNOPSIS
    Detection script for the regional settings Win32 app (user context).

.DESCRIPTION
    Checks the marker file from a completed Install-RegionalSettings.ps1 run. The marker is written
    whether or not any change was needed, so the app runs once per user, with one exception: a run
    that changed nothing is evaluated again when $RulesVersion is higher than the version it ran
    under, so users skipped by an earlier country table pick up the new one. A run that changed
    settings is final.

.NOTES
    Author  : Haakon Wibe
    License : MIT
    Context : Used as Intune Win32 app detection rule (script) for an app installed in user context.
#>

# Must match $RulesVersion in Install-RegionalSettings.ps1. Markers without a version count as 1.
$RulesVersion = 2

$MarkerFile = Join-Path $env:LOCALAPPDATA "IntuneTools\RegionalSettings.installed"

if (-not (Test-Path $MarkerFile)) {
    Write-Host "Regional settings not processed: $MarkerFile not found"
    exit 1  # Not detected
}

try {
    $Marker = Get-Content -Path $MarkerFile -Raw | ConvertFrom-Json
}
catch {
    Write-Host "Regional settings marker is unreadable, running again: $MarkerFile"
    exit 1  # Not detected
}

$MarkerVersion = if ($Marker.RulesVersion) { [int]$Marker.RulesVersion } else { 1 }

if ($Marker.Action -eq "Applied" -or $MarkerVersion -ge $RulesVersion) {
    Write-Host "Regional settings processed: $MarkerFile exists ($($Marker.Action), rules version $MarkerVersion)"
    exit 0  # Detected
}

Write-Host "Regional settings processed under rules version $MarkerVersion without changes, evaluating again with version $RulesVersion"
exit 1  # Not detected
