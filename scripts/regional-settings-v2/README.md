# Regional Settings Deployment for Autopilot

Fixes date, time and number formats and the time zone on new Windows devices where the user's OOBE choices leave them wrong. One user-context Win32 app, no required parameters, not tied to any device brand.

## Markets and defaults

The app assumes an OEM image prepared for its market: the market's language (or languages) and English are preinstalled, and the keyboard is the market's layout. The user may pick English or another preinstalled language in OOBE, and the app works whichever is selected.

The built-in country table follows Microsoft's per-market defaults for Windows:

- **Keyboard**: each country's list includes the default layout for its culture, from [Default input profiles (input locales) in Windows](https://learn.microsoft.com/windows-hardware/manufacture/desktop/default-input-locales-for-windows-language-packs), plus layouts devices often ship with, such as US and US-International.
- **Time zone**: the country's default, from [Default time zones](https://learn.microsoft.com/windows-hardware/manufacture/desktop/default-time-zones). A country that spans several zones (the USA) gets none.

The countries are a sample, picked to give a good spread of languages, keyboard layouts and regional variants across the Nordics, Western and Central Europe, Türkiye, the Americas and India. It includes one language in several countries (English in the UK, Ireland, the USA and India; Spanish in Spain, Peru and Chile), countries with two cultures (nb-NO and nn-NO, fi-FI and sv-FI), and a country whose default keyboard is US-International (the Netherlands). Add, remove or change rows to match your own markets; see [Country table](#country-table).

## The problem

The user picks a display language in OOBE, then a country and a keyboard. Windows leaves **Regional format** on *Recommended*, which follows the display language. With English (US) and Norway, dates and times come out as MDY with AM/PM, and the Settings dropdown only lists English variants, so the user can't pick Norwegian formats there. (The legacy Control Panel can.) The time zone is usually corrected later by an Intune policy.

`Set-Culture` and `Set-WinUserLanguageList` only change the profile they run in, so the fix has to run as the user. It diagnoses and remedies in one step.

### Why not a device app that diagnoses?

Devices are **pre-provisioned**. Device-targeted apps run in the technician phase, before the reseal, and the user only selects language, region and keyboard in OOBE after the device has shipped. A device-phase check would see the OEM defaults. The user phase (ESP account setup) is the first point where the user's choices exist in their own profile, so the app runs there. The same app works for standard user-driven enrollment.

## How it works

The script reads the user's profile and does nothing unless both of these are true:

1. The country (GeoId) is in the built-in table
2. A keyboard layout matching that country is installed

Then two rules are evaluated independently:

**Regional format**: applied when the format is not one of the country's cultures **and** the user has not deliberately opted out of *Recommended* (`UserLocaleFromLanguageProfileOptOut` is not `1`). The culture is the country's culture in the display language if it has one (Swedish in Finland gets `sv-FI`), otherwise the country's default. In this order:

```powershell
Set-WinUserLanguageList -LanguageList ...     # Append the culture (skip with -SkipLanguageList)
Set-Culture -CultureInfo $Culture             # Regional format (date/time/number)
Set-ItemProperty HKCU:\Control Panel\International UserLocaleFromLanguageProfileOptOut 1   # Leave "Recommended"
```

The culture is added to the language list so it shows up in the Settings dropdown. It gets the user's own keyboard layout, not the culture's default (`nl-NL` defaults to US-International, `es-PE` to Latin American), so the layout stays the same. The user does see a second input language in the taskbar switcher (for example ENG and NOB), and Win+Space switches between them. Use `-SkipLanguageList` if you don't want that. A failure while changing the list is logged and the script carries on, because an error there would otherwise fail the ESP over a dropdown entry.

The home location is not changed: it is the GeoId the user picked, which is how the country was found.

**Time zone**: applied when the country has a single dominant time zone and the current one differs (the image default, for example Pacific, is the typical case):

```powershell
Set-TimeZone -Id $TimeZone                    # Skip with -SkipTimeZone
```

This runs in the user's session. It uses the "Change the time zone" right, which Users have by default. If a policy removes it, the script logs a warning and carries on. Automatic time zone can still correct the zone later. The USA has no entry because it spans several zones.

The display language is **not** part of either rule and is never changed, so it works whichever preinstalled language the user picks. If neither rule applies, nothing changes and the reason is logged.

### Country table

Defined in `$Countries` in `Install-RegionalSettings.ps1`. 00020409 is US-International. The first culture is the default; any other is used when the display language matches it, and a format that is already any of them is left alone.

| Country | GeoId | Cultures | Keyboard layouts (KLID) | Time zone |
|---------|-------|----------|-------------------------|-----------|
| Norway | 177 | nb-NO, nn-NO | 00000414, 0001043B | W. Europe Standard Time |
| Sweden | 221 | sv-SE | 0000041D, 0000040B, 0002083B | W. Europe Standard Time |
| Denmark | 61 | da-DK | 00000406 | Romance Standard Time |
| Finland | 77 | fi-FI, sv-FI | 0000040B, 0000041D, 0001083B | FLE Standard Time |
| UK | 242 | en-GB | 00000809 | GMT Standard Time |
| Ireland | 68 | en-IE | 00000809, 00001809 | GMT Standard Time |
| Türkiye | 235 | tr-TR | 0000041F, 0001041F | Turkey Standard Time |
| Netherlands | 176 | nl-NL | 00000413, 00020409, 00000409 | W. Europe Standard Time |
| Albania | 6 | sq-AL | 0000041C, 00020409, 00000409 | Central Europe Standard Time |
| Poland | 191 | pl-PL | 00000415, 00010415, 00020409, 00000409 | Central European Standard Time |
| Germany | 94 | de-DE | 00000407, 00010407 | W. Europe Standard Time |
| France | 84 | fr-FR | 0000040C, 0001040C | Romance Standard Time |
| Italy | 118 | it-IT | 00000410, 00010410 | W. Europe Standard Time |
| Spain | 217 | es-ES | 0000040A, 0001040A | Romance Standard Time (mainland) |
| Portugal | 193 | pt-PT | 00000816 | GMT Standard Time (mainland) |
| Croatia | 108 | hr-HR | 0000041A, 00000424 | Central European Standard Time |
| USA | 244 | en-US | 00000409, 00020409 | not set (several zones) |
| Peru | 187 | es-PE | 0000080A, 00000409 | SA Pacific Standard Time |
| Chile | 46 | es-CL | 0000080A, 00000409 | Pacific SA Standard Time (mainland) |
| India | 113 | en-IN | 00004009, 00000409 | India Standard Time |

For Netherlands, Albania, Poland, Peru, Chile and India the US keyboard (00000409) doesn't identify the country by itself; the region (GeoId) does. 00004009 is English (India), the Windows default for en-IN. Finnish and Swedish (0000040B, 0000041D) are the same layout, as are Croatian and Slovenian (0000041A, 00000424), so either counts. 0001040C is the newer French (Standard, AZERTY) layout. Spain, Portugal and Chile have island or remote regions in other zones; the mainland zone is set and automatic time zone can correct it.

The values are read from the user's profile: `Get-WinHomeLocation`, `Get-Culture`, `Get-WinUserLanguageList`, `HKCU\Keyboard Layout\Preload` (resolved through `Substitutes`) and the per-language input methods under `HKCU\Control Panel\International\User Profile`.

## Win32 app

### 1. Package the files

```powershell
IntuneWinAppUtil.exe -c ".\scripts\regional-settings-v2" -s "Install-RegionalSettings.ps1" -o ".\output"
```

### 2. Create Win32 app in Intune

| Setting | Value |
|---------|-------|
| Name | `Regional Settings` |
| Install command | `%SystemRoot%\Sysnative\conhost.exe --headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File Install-RegionalSettings.ps1` |
| Uninstall command | `C:\Windows\Sysnative\conhost.exe --headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File Uninstall-RegionalSettings.ps1` |
| Install behavior | **User** |
| Detection rule | Script: `Detect-RegionalSettings.ps1` (leave *Run script as 32-bit process* and *Enforce signature check* at **No**) |

Add `-SkipLanguageList` to the install command to leave the user's language list untouched, and `-SkipTimeZone` to never change the time zone.

#### No console window

The app runs in the user's session, so a plain `powershell.exe` command opens a PowerShell window on the user's desktop for as long as the script runs. The commands above avoid that:

- `conhost.exe --headless` runs PowerShell without any console window. `-WindowStyle Hidden` is not enough: the window is shown first and only hidden once PowerShell has started, so it still flashes.
- The Intune Management Extension is a 32-bit process and `conhost.exe` only exists in the 64-bit System32, so the path goes through `Sysnative`. PowerShell then runs as 64-bit too. The uninstall command spells out `C:\Windows` because Intune doesn't expand environment variables there.
- `-NonInteractive` makes a prompt fail instead of waiting for ever in a window nobody can see.
- conhost always returns exit code 0, so Intune doesn't see the script's own exit code. The detection rule still reports failures: the install writes the marker last, so a failed run shows as *not detected after installation* (0x87D1041C), and a failed uninstall keeps the marker, so the app is still detected. The cause is in the log.
- `--headless` is an undocumented conhost switch, and malware uses the same trick to hide PowerShell, so some security products alert on it. If yours does, allow this command line, or use `powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File ...` and accept the brief flash. That keeps the script's exit code.

### 3. Assignment

- Assign to **Users** as **Required**
- In the ESP profile, set "Block device use until required apps are installed" to *Selected* and include the app, or use *All*, so it finishes before the first desktop

### Timing: getting it in place before the first desktop

The script itself takes a few seconds, so any delay is in when Intune starts it. If the fix only appears minutes after the first desktop:

- Check that the app is in the ESP profile's tracked-apps list (see above). Otherwise the ESP doesn't wait for it and Intune installs it in the background afterwards.
- Check `C:\ProgramData\Microsoft\IntuneManagementExtension\Logs\IntuneManagementExtension.log` for when the app started, and compare with the log time in `RegionalSettings.log`.
- A sync of an already-enrolled device tests the script, not the ESP timing. Test on a fresh enrollment.

Processes that were already running keep the old formats until restarted, but the shell and new apps read the new values.

### Time zone: complement with an Intune policy

The script sets the time zone from the country once. For ongoing correct behaviour, also configure automatic time zone in Intune: allow location services and let Windows set the time zone automatically, targeted at the **device** so it applies during the device ESP phase. Automatic time zone needs the policy to have applied and a location fix, so it can take minutes (sometimes a reboot) to kick in. The script's explicit setting covers that gap.

### Run once, and the rules version

The marker `%LOCALAPPDATA%\IntuneTools\RegionalSettings.installed` is the detection rule, so Intune doesn't run the app again once it exists. It is written last, so a failed run is retried, and it is also written when nothing needed changing. Each user gets their own run.

The marker records `RulesVersion`. When you change the country table or the rules, raise `$RulesVersion` in **both** `Install-RegionalSettings.ps1` and `Detect-RegionalSettings.ps1`, then update the app content in Intune:

- Users whose run changed nothing (`Action: None`), for example because their keyboard wasn't in the table yet, are evaluated again under the new rules. Anyone who has changed their format by hand since is still left alone because of the opt-out check.
- Users whose run changed settings (`Action: Applied`) are not run again. Their marker holds the only record of the original values.

Markers written before versioning count as version 1.

If a run fails after the first change, the settings from before it are kept in `RegionalSettings.pending`. The retry decides from those and saves them as the previous settings, so it doesn't mistake its own partial changes for the user's starting point.

### Uninstall

`Uninstall-RegionalSettings.ps1` undoes what the install changed:

- It removes the language the install added from the language list. The user's other languages and keyboard layouts are kept. If that language has become the display language, it stays.
- It restores the previous Regional format and *Recommended* setting, but only if the format is still the one the install set. If the user has picked another format since, that choice stays.
- It leaves the time zone alone. The time zone applies to the whole device, and the previous value is usually the image default.

If every step succeeds, it removes the marker and install log. If a step fails, it keeps the marker and exits with 1, so Intune shows the failure and the uninstall can run again. If the install made no changes, it only removes the files.

### Files and logs

```
%LOCALAPPDATA%\IntuneTools\RegionalSettings.installed      # Marker / detection (holds observed values and previous settings)
%LOCALAPPDATA%\IntuneTools\RegionalSettings.pending        # Only while a failed run is waiting for its retry
%LOCALAPPDATA%\IntuneTools\RegionalSettings.log            # Install log (removed on uninstall)
%LOCALAPPDATA%\IntuneTools\RegionalSettings-Uninstall.log  # Uninstall log (persists)
```

The `Observed:` line in the log shows the display language, regional format, GeoId, keyboard layouts, language list, opt-out flag and time zone the script saw. The `Result (registry):` line shows the values actually stored (`Get-Culture` is cached inside the running process, so it isn't used).

## Testing

Run in Windows PowerShell as the signed-in user (not elevated as another account):

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\Install-RegionalSettings.ps1
Get-Content "$env:LOCALAPPDATA\IntuneTools\RegionalSettings.log"
powershell.exe -ExecutionPolicy Bypass -File .\Uninstall-RegionalSettings.ps1   # roll back
```

Once a run has changed settings, running the install again does nothing: it keeps that marker so the original values aren't lost. Run the uninstall first to test again.

New processes pick up the formats immediately; a sign-out and sign-in refreshes everything. Test both pre-provisioned and standard user-driven enrollment, with different display languages selected in OOBE.

## Language packs

This app never changes the display language. To switch the OS language, use the apps in [language-packs](../language-packs/).
