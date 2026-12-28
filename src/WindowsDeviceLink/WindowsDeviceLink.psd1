@{
    RootModule        = 'WindowsDeviceLink.psm1'
    ModuleVersion     = '1.1.3'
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
WindowsDeviceLink 1.1.3
- Scale the Windows PE dashboard to fit the available screen space and DPI.
- Explain WAM sign-in window errors.
- On HTTP 401, reconnect a verified Interactive Graph session and retry only the failed Device Association GET once per lookup.
- Show the Graph SDK prompt immediately with Connect-WindowsDeviceLink -UseDeviceCode.
- Refresh the PowerShell Gallery description, search tags and icon.

The existing Function App remains compatible. No backend update is required.
See https://github.com/roryvossepoel/WindowsDeviceLink/blob/v1.1.3/docs/releases/1.1.3.md
'@
            RequireLicenseAcceptance = $false
        }
    }
}

