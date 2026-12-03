<#
.SYNOPSIS
    Undoes the regional settings changes made by Install-RegionalSettings.ps1.

.DESCRIPTION
    Reads the marker file in %LOCALAPPDATA%\IntuneTools and undoes what the install changed:
      - removes the language the install added to the language list (the user's other languages and
        keyboard layouts are kept)
      - restores the previous Regional format and "Recommended" setting, but only if the format is
        still the one the install set; a format the user has chosen since is left alone
    The time zone is not restored: it is machine-wide, so it affects every user of the device, and
    the previous value is usually the image default (for example Pacific).

    If every step succeeds, the marker and install log are removed. If a step fails, the marker is
    kept and the script exits with 1, so Intune reports the failure and the uninstall can be retried.
    If the install made no changes or the marker is missing, only the files are removed.

.NOTES
    Author  : Haakon Wibe
    License : MIT
    Context : Uninstall command for the user-context Intune Win32 app, without a console window
              (see the README for why the command looks like this):
              C:\Windows\Sysnative\conhost.exe --headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File Uninstall-RegionalSettings.ps1
#>

$ErrorActionPreference = "Stop"

$LogFolder = Join-Path $env:LOCALAPPDATA "IntuneTools"
$InstallLog = Join-Path $LogFolder "RegionalSettings.log"
$UninstallLog = Join-Path $LogFolder "RegionalSettings-Uninstall.log"
$MarkerFile = Join-Path $LogFolder "RegionalSettings.installed"
$PendingFile = Join-Path $LogFolder "RegionalSettings.pending"
$IntlKey = "HKCU:\Control Panel\International"
$OptOutName = "UserLocaleFromLanguageProfileOptOut"

if (-not (Test-Path $LogFolder)) {
    New-Item -Path $LogFolder -ItemType Directory -Force | Out-Null
}

function Write-Log {
    param([string]$Message)
    $entry = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
    Add-Content -Path $UninstallLog -Value $entry -Force
    Write-Host $entry
}

function Test-SameLanguage {
    # Windows can store a language tag without its default region, for example "nb" for nb-NO
    param([string]$Tag, [string]$Culture)
    if ($Tag -eq $Culture) {
        return $true
    }
    try {
        return [cultureinfo]::CreateSpecificCulture($Tag).Name -eq $Culture
    }
    catch {
        return $false
    }
}

$Failures = 0

# Runs one restore step; a failure is logged and counted, and the remaining steps still run
function Invoke-RestoreStep {
    param([string]$Description, [scriptblock]$Action)
    try {
        & $Action
    }
    catch {
        $script:Failures++
        Write-Log "WARNING: $Description failed: $($_.Exception.Message)"
    }
}

Write-Log "=========================================="
Write-Log "Regional Settings Uninstall Started ($env:USERDOMAIN\$env:USERNAME)"
Write-Log "=========================================="

$Marker = $null
if (Test-Path $MarkerFile) {
    try {
        $Marker = Get-Content -Path $MarkerFile -Raw | ConvertFrom-Json
    }
    catch {
        # Retrying can't fix an unreadable marker, so clean up instead of failing for ever
        Write-Log "WARNING: Marker file is unreadable, nothing can be restored: $($_.Exception.Message)"
    }
}
else {
    Write-Log "No marker file found, skipping restore"
}

if ($Marker -and $Marker.Action -eq "Applied") {
    $Prev = $Marker.PreviousSettings

    # Markers from earlier versions have no FormatApplied field and always changed the format
    if ($Marker.FormatApplied -ne $false) {
        # Earlier markers recorded LanguageListChanged and the culture instead of LanguageAdded
        $Added = if ($Marker.LanguageAdded) { $Marker.LanguageAdded } elseif ($Marker.LanguageListChanged) { $Marker.Culture } else { $null }

        if ($Added) {
            Invoke-RestoreStep "Removing $Added from the language list" {
                # Edit the list object itself: a plain array with one language left won't bind to -LanguageList
                $LanguageList = Get-WinUserLanguageList
                $Entry = $LanguageList | Where-Object { Test-SameLanguage $_.LanguageTag $Added } | Select-Object -First 1
                if (-not $Entry) {
                    Write-Log "$Added is no longer in the language list"
                }
                elseif (Test-SameLanguage $LanguageList[0].LanguageTag $Added) {
                    Write-Log "$Added is now the display language, leaving the language list as is"
                }
                else {
                    [void]$LanguageList.Remove($Entry)
                    Set-WinUserLanguageList -LanguageList $LanguageList -Force
                    Write-Log "Removed $Added from the language list"
                }
            }
        }
        else {
            Write-Log "Language list was not changed by the install, leaving it as is"
        }

        $CurrentFormat = (Get-ItemProperty -Path $IntlKey -ErrorAction SilentlyContinue).LocaleName
        if ($Marker.Culture -and $CurrentFormat -ne $Marker.Culture) {
            Write-Log "Regional format is now $CurrentFormat, not $($Marker.Culture) as the install set it, so the user's choice and the 'Recommended' setting are left as is"
        }
        else {
            Invoke-RestoreStep "Restoring regional format to $($Prev.Culture)" {
                Set-Culture -CultureInfo $Prev.Culture
                Write-Log "Restored regional format to $($Prev.Culture)"
            }

            Invoke-RestoreStep "Restoring the 'Recommended' regional format setting" {
                if ($null -ne $Prev.LocaleOptOut) {
                    Set-ItemProperty -Path $IntlKey -Name $OptOutName -Value ([int]$Prev.LocaleOptOut) -Type DWord -Force
                }
                else {
                    Remove-ItemProperty -Path $IntlKey -Name $OptOutName -ErrorAction SilentlyContinue
                }
                Write-Log "Restored 'Recommended' regional format setting"
            }
        }
    }

    if ($Marker.TimeZoneChanged) {
        Write-Log "Leaving the time zone as is: it applies to the whole device (before the install it was $($Prev.TimeZone))"
    }
}
elseif ($Marker) {
    Write-Log "Install made no changes, nothing to restore"
}

if ($Failures -gt 0) {
    Write-Log "Uninstall incomplete: $Failures step(s) failed. Keeping the marker so the uninstall can be retried."
    exit 1
}

Remove-Item -Path $MarkerFile -Force -ErrorAction SilentlyContinue
Remove-Item -Path $PendingFile -Force -ErrorAction SilentlyContinue
Write-Log "Removed marker file"

Remove-Item -Path $InstallLog -Force -ErrorAction SilentlyContinue
Write-Log "Removed install log"

Write-Log "Regional Settings Uninstall Completed"
exit 0
