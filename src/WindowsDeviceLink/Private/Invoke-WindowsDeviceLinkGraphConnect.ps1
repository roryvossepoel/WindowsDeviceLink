function Invoke-WindowsDeviceLinkGraphConnect {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateNotNull()][hashtable]$Parameters,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$MethodName,
        [AllowNull()][string[]]$SensitiveValue,
        [scriptblock]$RequestScript
    )

    try {
        if ($RequestScript) {
            return & $RequestScript $Parameters $MethodName
        }
        Connect-MgGraph @Parameters -ErrorAction Stop
    }
    catch {
        $detail = Protect-WindowsDeviceLinkSensitiveText -Text ([string]$_.Exception.Message) -SensitiveValue $SensitiveValue
        if ($MethodName -eq 'Interactive' -and
            $detail -match '(?i)(a window handle must be configured|parent.window.handles)') {
            # Microsoft Graph PowerShell uses WAM for default-client Interactive
            # sign-in on Windows. The SDK may fail before presenting its UI when
            # a usable parent window handle is unavailable, e.g. in an elevated host.
            # Do not silently downgrade authentication or change persistent
            # Graph SDK options. Explicit DeviceCode is an existing supported route.
            throw 'Microsoft Graph Interactive sign-in could not open the Windows Web Account Manager (WAM) window because the required parent window handle is unavailable. No cloud change was made. Reopen WindowsDeviceLink with -Method DeviceCode, or use the existing Backend mode. Browser-based Interactive sign-in requires a custom public client registration with the correct redirect URI and an explicit Graph SDK WAM configuration; the default Graph client cannot disable WAM.'
        }
        if ([string]::IsNullOrWhiteSpace($detail)) {
            throw "Microsoft Graph authentication failed using method '$MethodName'."
        }
        throw "Microsoft Graph authentication failed using method '$MethodName'. $detail"
    }
}
