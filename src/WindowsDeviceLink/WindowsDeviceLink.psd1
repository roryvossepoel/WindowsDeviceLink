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
            Prerelease = ''
            ReleaseNotes = @'
WindowsDeviceLink 1.2.2
- On HTTP 401 during an Interactive association lookup, try to refresh the verified WAM session and retain the sign-in record for the one-time Graph reconnect.
- Clear an individual assignment with Clear name or Set-WindowsDeviceLinkDeviceName -DeviceName '' and the device serial number.
- Backend clearing requires ClearAssignedDeviceName. Direct mode uses the association only.
- Scale the dashboard to the opening monitor on Windows 11 AMD64 and ARM64.
- Use Show-WindowsDeviceLink -ScalePercent 150 to request a specific scale on Windows 11 (100-300).
- Fit the row headings, action buttons and status text to the available space. Keep the status bar visible while scrolling.
- Existing backends continue to support their original operations.
'@
            RequireLicenseAcceptance = $false
        }
    }
}

