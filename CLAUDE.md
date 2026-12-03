# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Development Commands

### Prerequisites
```powershell
# Install required PowerShell modules
Install-Module Microsoft.Graph -Scope CurrentUser
```

### Running Scripts
The repository contains standalone PowerShell scripts that can be run directly:

```powershell
# Core device diagnostics
.\scripts\troubleshooting\Get-IntuneDeviceDiagnostics.ps1 -DeviceName LAPTOP-123

# MMP-C / linked (dual) enrollment diagnostics (run elevated, on the device)
.\scripts\troubleshooting\Invoke-MmpcDiagnostics.ps1 -DiscoverEndpoints -Json

# Compliance reporting
.\scripts\compliance\Get-IntuneComplianceReport.ps1 -OutputPath .\reports

# App packaging
.\scripts\apps\intunewin-builder\New-IntuneAppPackageFromInstaller.ps1 -InstallerPath .\setup.exe -OutputPath .\out

# Device cleanup (preview mode)
.\scripts\devices\Invoke-StaleDeviceCleanup.ps1 -DaysInactive 60 -WhatIf

# Autopilot migration (dry run)
.\scripts\Add-AutopilotCorporateIdentifiers.ps1 -FilterByManufacturer "Dell" -DryRun
```

### Testing Scripts
Always test scripts with `-DryRun` or `-WhatIf` parameters before making changes:
```powershell
# Safe testing patterns
.\scripts\devices\Invoke-StaleDeviceCleanup.ps1 -WhatIf
.\scripts\Add-AutopilotCorporateIdentifiers.ps1 -DryRun
```

## Code Architecture

### Module Structure
The `modules/IntuneToolkit/` directory contains the shared PowerShell module used across all scripts:

- **Connection Management**: `Connect-IntuneGraph` with permission level presets (ReadOnly, Standard, Full)
- **Logging**: `Write-IntuneLog` for consistent structured logging
- **Device Operations**: `Get-IntuneDeviceCompliance`, `Get-BatchedIntuneDevices` for device management
- **Export Functions**: `Export-IntuneReport` supports CSV, JSON, HTML formats
- **Utilities**: `ConvertTo-FriendlySize`, `Test-AdminPrivileges`

### Permission Levels
Scripts use the IntuneToolkit module's permission presets:
- **ReadOnly**: Device/app/config read permissions only
- **Standard**: Read + device write permissions (most scripts)  
- **Full**: All permissions including privileged operations and group management

### Script Categories
- **apps/**: Win32 app packaging, deployment helpers, and Application ID lookup utilities
  - `intunewin-packager/`: IntuneWinAppUtil.exe wrapper with Explorer launcher
  - `intunewin-builder/`: Advanced .intunewin package builder with metadata extraction (-Init, -Browse)
  - `app-id-lookup/`: Microsoft app name/ID resolution scripts
- **bitlocker/**: Intune Win32 app for user-initiated BitLocker disable (Autopilot reset prep)
- **compliance/**: Compliance reporting and analysis
- **devices/**: Device lifecycle management (cleanup, diagnostics)
- **regional-settings/**: Intune Win32 app for configuring region, locale & timezone during Autopilot
- **regional-settings-v2/**: User-context Win32 app (no parameters) that fixes regional format and time zone after OOBE; brand-neutral, built-in country table (a sample of markets based on Microsoft's per-market defaults), pre-provisioning friendly. Raise `$RulesVersion` in both the install and detection scripts when the table or rules change. The documented install/uninstall commands start PowerShell through `Sysnative\conhost.exe --headless` (no console window); conhost always returns exit code 0, so failures must surface through the detection rule: keep writing the marker last in the install, and keep it on a failed uninstall
- **language-packs/**: Per-language Win32 apps for installing language packs during Autopilot (13 languages, each with install + detection script)
- **proactive-remediations/**: Intune Proactive Remediation packages (detection + remediation scripts)
- **troubleshooting/**: Deep device diagnostics with progressive detail levels, plus `Invoke-MmpcDiagnostics.ps1` for MMP-C / linked (dual) enrollment health (EPM/WinDC channel) — self-contained, runs locally, no Graph/module dependency
- **tools/cis-chrome-catalog/** (PowerShell 7): CIS Google Chrome Benchmark → Intune Settings Catalog policy builder (dry run by default, `-Create`, `-CompareTo`). Pure logic lives in `CisChromeCatalog.psm1`; Graph calls are thin wrappers. Tests: `Invoke-Pester .\tools\cis-chrome-catalog\tests` (offline, fixtures in `tests/fixtures`)

### Azure Functions
The `function-apps/app-dependency-manager/` contains a timer-triggered Azure Function that:
- Monitors for specific apps on managed devices
- Automatically adds associated users to Entra ID groups
- Uses managed identity authentication

## Development Guidelines

### Error Handling
All scripts use the IntuneToolkit module's logging functions. Error handling should:
- Use `Write-IntuneLog` for structured logging
- Include try-catch blocks for Graph API calls
- Support `-WhatIf` for destructive operations
- Provide clear error messages with context

### Graph API Usage
- Always use `Connect-IntuneGraph` with appropriate permission levels
- Leverage `Get-BatchedIntuneDevices` for large device queries
- Use `Test-GraphConnection` to verify connectivity before operations
- Include retry logic for transient failures

### Export Patterns
Use `Export-IntuneReport` for consistent output formats:
- JSON exports include metadata and timestamps
- Support multiple formats (CSV, JSON, HTML)
- Include timestamped filenames for version tracking

### Security Considerations
- Use least-privilege permission levels where possible
- Sanitize device identifiers in exported reports when sharing
- Test with `-DryRun` before destructive operations
- Store sensitive configuration in Azure Function app settings (not code)