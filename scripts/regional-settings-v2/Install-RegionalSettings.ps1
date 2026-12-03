<#
.SYNOPSIS
    Fixes date, time and number formats and the time zone for users whose OOBE choices leave them wrong.

.DESCRIPTION
    Runs as the signed-in user (ESP account setup phase) and does diagnosis and remedy in one step.

    On a new OEM image the user picks a display language in OOBE (English or another preinstalled
    language), then a country and a keyboard. Windows keeps Regional format on
    "Recommended", which follows the display language, so dates and times can end up in a
    non-local format (for example MDY and AM/PM in Norway) and the Settings dropdown only offers
    variants of the display language. The time zone also keeps the image default (for example
    Pacific) until automatic time zone catches up.

    The script reads the user's own profile, where the OOBE choices have been applied:
      - country / region (GeoId)
      - installed keyboard layouts
      - regional format
      - whether the user opted out of "Recommended"
      - time zone
    and does nothing unless the country is in the built-in table (a sample of markets, based on
    Microsoft's per-market Windows defaults) and a keyboard layout matching that country is
    installed. Then, independently:
      - Regional format: if it is not one of the country's cultures and the user has not deliberately
        opted out of "Recommended", it sets the culture (in the display language where the country
        has one, for example sv-FI for Swedish in Finland), opts out of "Recommended" so the explicit
        culture is used and (unless -SkipLanguageList) adds the culture to the user's language list
        with the user's own keyboard layout.
      - Time zone: if the country has a single dominant time zone and the current one differs, it sets
        it. Automatic time zone can still correct it later.
    The display language is irrelevant to the rules and is never changed. The home location is the
    GeoId the user picked, so it is never changed either.

    Previous values are saved to the marker file for uninstall. The marker is also the detection
    rule, so Intune runs this once per user. It is written even when nothing needed changing; such
    runs are re-evaluated when $RulesVersion is raised. If a run fails part-way, the settings from
    before it are kept in a pending file so the retry restores the right ones on uninstall.

    Pre-provisioning: run this in the user phase. A device-phase check would see the OEM defaults,
    because the user selects language, region and keyboard only after the reseal.

.PARAMETER SkipLanguageList
    Leaves the user's language list untouched when applying the regional format.

.PARAMETER SkipTimeZone
    Never changes the time zone.

.EXAMPLE
    .\Install-RegionalSettings.ps1

.EXAMPLE
    .\Install-RegionalSettings.ps1 -SkipLanguageList -SkipTimeZone

.NOTES
    Author  : Haakon Wibe
    License : MIT
    Context : Deploy via Intune Win32 app with install behavior "User", no required parameters.
              Changing the time zone needs the "Change the time zone" right (granted to Users by default).
              Install command, without a console window (see the README for why it looks like this):
              %SystemRoot%\Sysnative\conhost.exe --headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File Install-RegionalSettings.ps1
    Marker  : %LOCALAPPDATA%\IntuneTools\RegionalSettings.installed
    Log     : %LOCALAPPDATA%\IntuneTools\RegionalSettings.log
#>

[CmdletBinding()]
param(
    [Parameter()]
    [switch]$SkipLanguageList,

    [Parameter()]
    [switch]$SkipTimeZone
)

$ErrorActionPreference = "Stop"

# Raise when the country table or the rules change, together with $RulesVersion in
# Detect-RegionalSettings.ps1. Users whose earlier run changed nothing are then evaluated again.
# Markers written before versioning count as version 1.
$RulesVersion = 2

$LogFolder = Join-Path $env:LOCALAPPDATA "IntuneTools"
$LogPath = Join-Path $LogFolder "RegionalSettings.log"
$MarkerFile = Join-Path $LogFolder "RegionalSettings.installed"
$PendingFile = Join-Path $LogFolder "RegionalSettings.pending"
$IntlKey = "HKCU:\Control Panel\International"
$OptOutName = "UserLocaleFromLanguageProfileOptOut"

# Country table: a sample of markets picked for a spread of languages and variants, based on Microsoft's
# per-market Windows defaults ("Default input profiles" for keyboards, "Default time zones").
# GeoId, the cultures whose formats suit the country (the first is the default; another is used when the
# display language matches it), the keyboard layout IDs (KLID) that indicate the user is using that
# country's conventions, and the dominant Windows time zone (empty when the country spans several
# zones). 00020409 is US-International. Where devices often ship with a US-style keyboard, US (00000409)
# is accepted too, so the region (GeoId) identifies the country.
# Finnish and Swedish, and Croatian and Slovenian, are the same physical layout, so either counts.
$Countries = @(
    [pscustomobject]@{ Name = "Norway";      GeoId = 177; Cultures = @("nb-NO", "nn-NO"); Keyboards = @("00000414", "0001043B");                         TimeZone = "W. Europe Standard Time" }
    [pscustomobject]@{ Name = "Sweden";      GeoId = 221; Cultures = @("sv-SE");          Keyboards = @("0000041D", "0000040B", "0002083B");             TimeZone = "W. Europe Standard Time" }
    [pscustomobject]@{ Name = "Denmark";     GeoId = 61;  Cultures = @("da-DK");          Keyboards = @("00000406");                                     TimeZone = "Romance Standard Time" }
    [pscustomobject]@{ Name = "Finland";     GeoId = 77;  Cultures = @("fi-FI", "sv-FI"); Keyboards = @("0000040B", "0000041D", "0001083B");             TimeZone = "FLE Standard Time" }
    [pscustomobject]@{ Name = "UK";          GeoId = 242; Cultures = @("en-GB");          Keyboards = @("00000809");                                     TimeZone = "GMT Standard Time" }
    [pscustomobject]@{ Name = "Ireland";     GeoId = 68;  Cultures = @("en-IE");          Keyboards = @("00000809", "00001809");                         TimeZone = "GMT Standard Time" }
    [pscustomobject]@{ Name = "Turkiye";     GeoId = 235; Cultures = @("tr-TR");          Keyboards = @("0000041F", "0001041F");                         TimeZone = "Turkey Standard Time" }
    [pscustomobject]@{ Name = "Netherlands"; GeoId = 176; Cultures = @("nl-NL");          Keyboards = @("00000413", "00020409", "00000409");             TimeZone = "W. Europe Standard Time" }
    [pscustomobject]@{ Name = "Albania";     GeoId = 6;   Cultures = @("sq-AL");          Keyboards = @("0000041C", "00020409", "00000409");             TimeZone = "Central Europe Standard Time" }
    [pscustomobject]@{ Name = "Poland";      GeoId = 191; Cultures = @("pl-PL");          Keyboards = @("00000415", "00010415", "00020409", "00000409"); TimeZone = "Central European Standard Time" }
    [pscustomobject]@{ Name = "Germany";     GeoId = 94;  Cultures = @("de-DE");          Keyboards = @("00000407", "00010407");                         TimeZone = "W. Europe Standard Time" }
    [pscustomobject]@{ Name = "France";      GeoId = 84;  Cultures = @("fr-FR");          Keyboards = @("0000040C", "0001040C");                         TimeZone = "Romance Standard Time" }
    [pscustomobject]@{ Name = "Italy";       GeoId = 118; Cultures = @("it-IT");          Keyboards = @("00000410", "00010410");                         TimeZone = "W. Europe Standard Time" }
    [pscustomobject]@{ Name = "Spain";       GeoId = 217; Cultures = @("es-ES");          Keyboards = @("0000040A", "0001040A");                         TimeZone = "Romance Standard Time" }
    [pscustomobject]@{ Name = "Portugal";    GeoId = 193; Cultures = @("pt-PT");          Keyboards = @("00000816");                                     TimeZone = "GMT Standard Time" }
    [pscustomobject]@{ Name = "Croatia";     GeoId = 108; Cultures = @("hr-HR");          Keyboards = @("0000041A", "00000424");                         TimeZone = "Central European Standard Time" }
    [pscustomobject]@{ Name = "USA";         GeoId = 244; Cultures = @("en-US");          Keyboards = @("00000409", "00020409");                         TimeZone = $null }
    [pscustomobject]@{ Name = "Peru";        GeoId = 187; Cultures = @("es-PE");          Keyboards = @("0000080A", "00000409");                         TimeZone = "SA Pacific Standard Time" }
    [pscustomobject]@{ Name = "Chile";       GeoId = 46;  Cultures = @("es-CL");          Keyboards = @("0000080A", "00000409");                         TimeZone = "Pacific SA Standard Time" }
    [pscustomobject]@{ Name = "India";       GeoId = 113; Cultures = @("en-IN");          Keyboards = @("00004009", "00000409");                         TimeZone = "India Standard Time" }
)

if (-not (Test-Path $LogFolder)) {
    New-Item -Path $LogFolder -ItemType Directory -Force | Out-Null
}

function Write-Log {
    param([string]$Message)
    $entry = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
    Add-Content -Path $LogPath -Value $entry -Force
    Write-Host $entry
}

function Read-JsonFile {
    param([string]$Path)
    if (-not (Test-Path $Path)) {
        return $null
    }
    try {
        return Get-Content -Path $Path -Raw | ConvertFrom-Json
    }
    catch {
        Write-Log "WARNING: Ignoring unreadable $Path`: $($_.Exception.Message)"
        return $null
    }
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

function Write-Marker {
    param([System.Collections.IDictionary]$Content)
    $Content | ConvertTo-Json -Depth 4 | Set-Content -Path $MarkerFile -Force
    Remove-Item -Path $PendingFile -Force -ErrorAction SilentlyContinue
    Write-Log "Created marker file: $MarkerFile"
}

function Get-KeyboardLayouts {
    $Layouts = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    # Preload entries can be language-based IDs (e.g. d0010409) that Substitutes maps to the real layout
    $Preload = Get-ItemProperty -Path "HKCU:\Keyboard Layout\Preload" -ErrorAction SilentlyContinue
    $Substitutes = Get-ItemProperty -Path "HKCU:\Keyboard Layout\Substitutes" -ErrorAction SilentlyContinue
    if ($Preload) {
        foreach ($Entry in $Preload.PSObject.Properties | Where-Object { $_.Name -match '^\d+$' }) {
            $Id = [string]$Entry.Value
            $Resolved = if ($Substitutes -and $Substitutes.PSObject.Properties[$Id]) { [string]$Substitutes.$Id } else { $Id }
            [void]$Layouts.Add($Resolved)
        }
    }

    # Per-language input methods look like "0409:00000414" (English language, Norwegian layout)
    foreach ($Language in Get-ChildItem -Path "$IntlKey\User Profile" -ErrorAction SilentlyContinue) {
        foreach ($Property in (Get-ItemProperty -Path $Language.PSPath).PSObject.Properties) {
            if ($Property.Name -match '^[0-9A-Fa-f]{4}:([0-9A-Fa-f]{8})$') {
                [void]$Layouts.Add($Matches[1])
            }
        }
    }

    return @($Layouts)
}

Write-Log "=========================================="
Write-Log "Regional Settings Started ($env:USERDOMAIN\$env:USERNAME), rules version $RulesVersion"
Write-Log "SkipLanguageList: $SkipLanguageList, SkipTimeZone: $SkipTimeZone"
Write-Log "=========================================="

try {
    # A marker from a run that changed settings holds the only record of the original values
    $Existing = Read-JsonFile $MarkerFile
    if ($Existing -and $Existing.Action -eq "Applied") {
        Write-Log "Settings were already applied ($($Existing.InstalledAt)), keeping that marker. Run Uninstall-RegionalSettings.ps1 first to start over."
        exit 0
    }

    $OptOut = (Get-ItemProperty -Path $IntlKey -Name $OptOutName -ErrorAction SilentlyContinue).$OptOutName
    $Observed = [ordered]@{
        DisplayLanguage = (Get-UICulture).Name
        RegionalFormat  = (Get-Culture).Name
        GeoId           = [int](Get-WinHomeLocation).GeoId
        KeyboardLayouts = @(Get-KeyboardLayouts)
        LanguageList    = @((Get-WinUserLanguageList).LanguageTag)
        LocaleOptOut    = $OptOut
        TimeZone        = (Get-TimeZone).Id
    }
    Write-Log ("Observed: DisplayLanguage={0}, RegionalFormat={1}, GeoId={2}, KeyboardLayouts={3}, LanguageList={4}, LocaleOptOut={5}, TimeZone={6}" -f `
            $Observed.DisplayLanguage, $Observed.RegionalFormat, $Observed.GeoId, ($Observed.KeyboardLayouts -join ", "), ($Observed.LanguageList -join ", "), $Observed.LocaleOptOut, $Observed.TimeZone)

    # The settings before any change. After an interrupted run the current values may already be partly
    # ours, so the decisions and the saved previous settings use the values saved before that run.
    $Pending = Read-JsonFile $PendingFile
    if ($Pending) {
        $Before = $Pending
        Write-Log "Resuming an interrupted run, using the settings saved before it: RegionalFormat=$($Before.Culture), LocaleOptOut=$($Before.LocaleOptOut), TimeZone=$($Before.TimeZone), LanguageList=$($Before.LanguageList -join ', ')"
    }
    else {
        $Before = [pscustomobject]@{
            Culture      = $Observed.RegionalFormat
            LocaleOptOut = $OptOut
            TimeZone     = $Observed.TimeZone
            LanguageList = $Observed.LanguageList
        }
    }

    $Country = $Countries | Where-Object { $_.GeoId -eq $Observed.GeoId } | Select-Object -First 1
    $MatchedKeyboards = @()
    if ($Country) {
        $MatchedKeyboards = @($Observed.KeyboardLayouts | Where-Object { $Country.Keyboards -contains $_ })
    }
    $Culture = $null
    $FormatNeeded = $false
    $TimeZoneNeeded = $false

    if (-not $Country) {
        $Reason = "GeoId $($Observed.GeoId) is not in the supported country table"
    }
    elseif ($MatchedKeyboards.Count -eq 0) {
        $Reason = "No $($Country.Name) keyboard layout is installed (expected one of $($Country.Keyboards -join ', '))"
    }
    else {
        $Findings = @()

        if ($Country.Cultures -contains $Before.Culture) {
            $Findings += "regional format $($Before.Culture) already suits $($Country.Name)"
        }
        elseif ($Before.LocaleOptOut -eq 1) {
            $Findings += "regional format $($Before.Culture) was chosen deliberately (opted out of 'Recommended')"
        }
        else {
            # The country's culture in the display language if it has one (Swedish in Finland gets sv-FI), else its default
            $DisplayLanguage = $Observed.DisplayLanguage.Split("-")[0]
            $Culture = $Country.Cultures | Where-Object { $_.Split("-")[0] -eq $DisplayLanguage } | Select-Object -First 1
            if (-not $Culture) {
                $Culture = $Country.Cultures[0]
            }
            $FormatNeeded = $true
            $Findings += "regional format is $($Before.Culture), expected $Culture"
        }

        if ($SkipTimeZone) {
            $Findings += "time zone change skipped (-SkipTimeZone)"
        }
        elseif (-not $Country.TimeZone) {
            $Findings += "$($Country.Name) has several time zones, leaving $($Observed.TimeZone)"
        }
        elseif ($Before.TimeZone -eq $Country.TimeZone) {
            $Findings += "time zone already $($Country.TimeZone)"
        }
        else {
            $TimeZoneNeeded = $true
            $Findings += "time zone is $($Before.TimeZone), expected $($Country.TimeZone)"
        }

        $Reason = "$($Country.Name) region and keyboard: " + ($Findings -join "; ")
    }

    if (-not ($FormatNeeded -or $TimeZoneNeeded)) {
        Write-Log "No change needed. $Reason"
        Write-Marker ([ordered]@{
                Action       = "None"
                RulesVersion = $RulesVersion
                Reason       = $Reason
                Observed     = $Observed
                InstalledAt  = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
            })
        exit 0
    }

    Write-Log "Changes needed. $Reason"

    # Saved before the first change so that a retry after a failure still knows the original values
    if (-not $Pending) {
        $Before | ConvertTo-Json -Depth 4 | Set-Content -Path $PendingFile -Force
    }

    $LanguageAdded = $null
    $TimeZoneChanged = $false

    if ($FormatNeeded) {
        # Order matters: the language list is changed first and Set-Culture and the opt-out come last,
        # so the explicit culture is the final value written.
        if ($SkipLanguageList) {
            Write-Log "Skipping language list change (-SkipLanguageList)"
        }
        else {
            # Not fatal: the list only makes the culture selectable in Settings, and an error here would fail the ESP
            try {
                $LanguageList = Get-WinUserLanguageList
                if ($LanguageList | Where-Object { Test-SameLanguage $_.LanguageTag $Culture }) {
                    Write-Log "Language list already contains $Culture, no change needed"
                }
                else {
                    # Give the new language the user's own layout rather than the culture's default (nl-NL
                    # defaults to US-International, es-PE to Latin American), so switching input language
                    # with Win+Space doesn't switch the keyboard layout
                    $NewLanguage = (New-WinUserLanguageList -Language $Culture)[0]
                    $NewLanguage.InputMethodTips.Clear()
                    foreach ($Layout in $MatchedKeyboards) {
                        $NewLanguage.InputMethodTips.Add(("{0:X4}:{1}" -f ([cultureinfo]$Culture).LCID, $Layout))
                    }
                    $LanguageList.Add($NewLanguage)
                    Set-WinUserLanguageList -LanguageList $LanguageList -Force
                    Write-Log "Added $Culture to the end of the language list with input $($NewLanguage.InputMethodTips -join ', ') (display language unchanged)"
                }

                # Also covers a retry where the interrupted run added it
                if (-not ($Before.LanguageList | Where-Object { Test-SameLanguage $_ $Culture })) {
                    $LanguageAdded = $Culture
                }
            }
            catch {
                Write-Log "WARNING: Could not add $Culture to the language list, continuing without it: $($_.Exception.Message)"
            }
        }

        Set-Culture -CultureInfo $Culture
        Write-Log "Set regional format to $Culture"

        # "Recommended" follows the display language; opt out to keep the explicit culture
        Set-ItemProperty -Path $IntlKey -Name $OptOutName -Value 1 -Type DWord -Force
        Write-Log "Opted out of 'Recommended' regional format"

        # Get-Culture is cached for the lifetime of this process, so verify against the registry instead
        $Applied = Get-ItemProperty -Path $IntlKey
        Write-Log "Result (registry): LocaleName=$($Applied.LocaleName), short date=$($Applied.sShortDate), short time=$($Applied.sShortTime)"
        if ($Applied.LocaleName -ne $Culture) {
            Write-Log "WARNING: LocaleName is $($Applied.LocaleName), expected $Culture"
        }
    }

    if ($TimeZoneNeeded) {
        # Not fatal: automatic time zone or an Intune policy can still correct it
        try {
            Set-TimeZone -Id $Country.TimeZone
            $TimeZoneChanged = $true
            Write-Log "Set time zone to $($Country.TimeZone)"
        }
        catch {
            Write-Log "WARNING: Could not set time zone to $($Country.TimeZone): $($_.Exception.Message)"
        }
    }

    Write-Marker ([ordered]@{
            Action           = "Applied"
            RulesVersion     = $RulesVersion
            Reason           = $Reason
            FormatApplied    = $FormatNeeded
            Culture          = $Culture
            LanguageAdded    = $LanguageAdded
            TimeZoneChanged  = $TimeZoneChanged
            Observed         = $Observed
            PreviousSettings = $Before
            InstalledAt      = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        })

    Write-Log "Regional settings completed"
    exit 0
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    Write-Log $_.ScriptStackTrace
    exit 1
}
