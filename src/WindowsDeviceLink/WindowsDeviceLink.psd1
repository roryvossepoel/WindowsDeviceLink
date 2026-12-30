@{
    RootModule        = 'WindowsDeviceLink.psm1'
    ModuleVersion     = '1.2.2'
    GUID              = '776a2252-d4f4-495d-9445-ac3195ebbf46'
    Author            = 'Rory Vossepoel'
    CompanyName       = 'Community'
    Copyright         = '(c) 2026 Rory Vossepoel. MIT License.'
    Description       = 'Manage Microsoft Intune Device Association for Windows Autopilot device preparation. Use PowerShell or the GUI to pre-associate devices before OOBE, assign device names and move devices between tenants.'
    PowerShellVersion = '5.1'
    CompatiblePSEditions = @('Desktop')
    FunctionsToExport = @(
        'Complete-WindowsDeviceLinkAssociation'
        'Connect-WindowsDeviceLink'
        'Export-WindowsDeviceLinkCsv'
        'Get-WindowsDeviceLink'
        'Get-WindowsDeviceLinkAssociation'
        'Get-WindowsDeviceLinkBackendTenant'
        'Get-WindowsDeviceLinkFirmwareState'
        'Get-WindowsDeviceLinkLocalAssociation'
        'Get-WindowsDeviceLinkRepairPlan'
        'Get-WindowsDeviceLinkStatus'
        'Initialize-WindowsDeviceLink'
        'Register-WindowsDeviceLink'
        'Remove-WindowsDeviceLinkAssociation'
        'Reset-WindowsDeviceLinkFirmwareState'
        'Set-WindowsDeviceLinkDeviceName'
        'Set-WindowsDeviceLinkTenant'
        'Show-WindowsDeviceLink'
        'Test-WindowsDeviceLinkAssociationJwt'
        'Test-WindowsDeviceLinkDiscovery'
        'Test-WindowsDeviceLinkHealth'
        'Test-WindowsDeviceLinkPreflight'
        'Test-WindowsDeviceLinkRuntime'
        'Test-WindowsDeviceLinkSupport'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
    PrivateData       = @{
        PSData = @{
            Tags       = @('PowerShell', 'Windows', 'Windows11', 'WinPE', 'Intune', 'Autopilot', 'WindowsAutopilot', 'DevicePreparation', 'DeviceLink', 'DeviceAssociation', 'OOBE', 'MicrosoftGraph', 'AzureFunctions', 'Multitenant', 'Automation', 'Firmware', 'UEFI', 'Webhook', 'TPM', 'JWT')
            LicenseUri = 'https://github.com/roryvossepoel/WindowsDeviceLink/blob/main/LICENSE'
            ProjectUri = 'https://github.com/roryvossepoel/WindowsDeviceLink'
            IconUri    = 'https://raw.githubusercontent.com/roryvossepoel/WindowsDeviceLink/main/docs/images/windowsdevicelink-gallery.png'
            Prerelease = 'dpilab5'
            ReleaseNotes = @'
WindowsDeviceLink 1.2.2-dpilab5 (private preview)
- Fit Copy and Clear to their measured height and keep both buttons clear of the activity log.
- Match the status bar to the row text and reserve space for progress without changing the footer height.
- Fit the six row headings to their measured height while preserving the description baseline.
- Scale the dashboard, text and controls together on Windows 11 AMD64 and ARM64.
- Measure DPI on the window and support an optional Windows-only -ScalePercent override.
- Fit action labels and allow vertical scrolling on short displays.
- Uses the existing backend. No Function App update required.
'@
            RequireLicenseAcceptance = $false
        }
    }
}

