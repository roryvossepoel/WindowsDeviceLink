function Test-WindowsDeviceLinkRuntime {
    <#
    .SYNOPSIS
    Performs a read-only validation of a Windows.Management.Service.dll candidate.

    .DESCRIPTION
    Checks a runtime candidate without changing device or tenant state. The command never generates
    a DeviceLink, never creates/removes a tenant association, never resets firmware and never
    invokes ConfigureDeviceLinkAsync.

    The command validates:
    - file presence;
    - PE machine architecture;
    - file/product version;
    - Authenticode status;
    - host process architecture;
    - direct DeviceLink runtime activation through the existing native probe.

    Native ARM64 Windows PE uses a separate Windows PowerShell process to check
    the supplied local runtime. Full Windows uses registered WinRT activation.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$DllPath
    )

    $environment = if (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') { 'WindowsPE' } else { 'Windows' }
    $architecture = Get-WindowsDeviceLinkHostArchitecture
    $hostArchitecture = $architecture.ProcessArchitecture
    $operatingSystemArchitecture = $architecture.OSArchitecture
    $resolvedPath = $null

    try {
        $resolvedPath = (Resolve-Path -LiteralPath $DllPath -ErrorAction Stop).Path
    }
    catch {
        return [pscustomobject]@{
            PSTypeName              = 'Windows.DeviceLink.RuntimeProbe'
            State                   = 'RuntimeMissing'
            Ready                   = $false
            Environment             = $environment
            HostArchitecture        = $hostArchitecture
            DllPath                 = $DllPath
            DllPresent              = $false
            DllArchitecture         = $null
            PeMachine               = $null
            FileVersion             = $null
            ProductVersion          = $null
            SignatureStatus         = $null
            MicrosoftSigned         = $false
            SignatureNote           = $null
            LoadActivationSucceeded = $false
            NativeProbe             = $null
            NativeErrorCode         = $null
            BlockingReason          = 'Windows.Management.Service.dll was not found at the supplied path.'
        }
    }

    $file = Get-Item -LiteralPath $resolvedPath -ErrorAction Stop
    $pe = Get-WindowsDeviceLinkPeMachine -Path $resolvedPath

    $signatureStatus = $null
    $microsoftSigned = $false
    $signatureNote = $null
    try {
        $signature = Get-AuthenticodeSignature -LiteralPath $resolvedPath -ErrorAction Stop
        $signatureStatus = [string]$signature.Status
        $microsoftSigned = $signature.Status -eq 'Valid' -and $signature.SignerCertificate -and $signature.SignerCertificate.Subject -match 'Microsoft'
        if ($signature.Status -eq 'NotSigned') {
            $signatureNote = 'No embedded Authenticode signature was detected. Windows catalog signing can still apply and is not evaluated by this probe.'
        }
    }
    catch {
        $signatureStatus = 'Unavailable'
        $signatureNote = 'Authenticode inspection was unavailable in the current environment.'
    }

    $isEmulatedAmd64OnArm64 = $hostArchitecture -eq 'AMD64' -and $operatingSystemArchitecture -eq 'ARM64'
    $isAmd64Host = $architecture.Is64BitProcess -and $hostArchitecture -eq 'AMD64' -and
        $operatingSystemArchitecture -eq 'AMD64'
    $isArm64Host = $architecture.Is64BitProcess -and $hostArchitecture -eq 'ARM64' -and
        $operatingSystemArchitecture -eq 'ARM64'
    $hostSupported = $isAmd64Host -or $isArm64Host
    $dllArchCompatible = $pe.Architecture -eq $hostArchitecture

    if (-not $hostSupported) {
        return [pscustomobject]@{
            PSTypeName              = 'Windows.DeviceLink.RuntimeProbe'
            State                   = 'UnsupportedHostArchitecture'
            Ready                   = $false
            Environment             = $environment
            HostArchitecture        = $hostArchitecture
            DllPath                 = $resolvedPath
            DllPresent              = $true
            DllArchitecture         = $pe.Architecture
            PeMachine               = $pe.Machine
            FileVersion             = $file.VersionInfo.FileVersion
            ProductVersion          = $file.VersionInfo.ProductVersion
            SignatureStatus         = $signatureStatus
            MicrosoftSigned         = $microsoftSigned
            SignatureNote           = $signatureNote
            LoadActivationSucceeded = $false
            NativeProbe             = $null
            NativeErrorCode         = $null
            BlockingReason          = if ($isEmulatedAmd64OnArm64) { 'An emulated AMD64 PowerShell process cannot use the ARM64 Windows DeviceLink runtime. Start native ARM64 Windows PowerShell or PowerShell 7 ARM64.' } else { 'Run native 64-bit PowerShell matching the AMD64 or ARM64 operating system.' }
        }
    }

    if (-not $dllArchCompatible) {
        return [pscustomobject]@{
            PSTypeName              = 'Windows.DeviceLink.RuntimeProbe'
            State                   = 'WrongArchitecture'
            Ready                   = $false
            Environment             = $environment
            HostArchitecture        = $hostArchitecture
            DllPath                 = $resolvedPath
            DllPresent              = $true
            DllArchitecture         = $pe.Architecture
            PeMachine               = $pe.Machine
            FileVersion             = $file.VersionInfo.FileVersion
            ProductVersion          = $file.VersionInfo.ProductVersion
            SignatureStatus         = $signatureStatus
            MicrosoftSigned         = $microsoftSigned
            SignatureNote           = $signatureNote
            LoadActivationSucceeded = $false
            NativeProbe             = $null
            NativeErrorCode         = $null
            BlockingReason          = if ($pe.Error) { $pe.Error } else { "The supplied DLL architecture '$($pe.Architecture)' does not match the supported host architecture '$hostArchitecture'." }
        }
    }

    # Direct DLL activation is only exercised in Windows PE. On full Windows, DeviceLink
    # is a registered WinRT component and probing the system DLL through its private
    # activation factory is unnecessary and has been observed to terminate PowerShell
    # with a native access violation on some builds.
    if ($environment -eq 'Windows') {
        $systemDll = Join-Path $env:SystemRoot 'System32\Windows.Management.Service.dll'
        $isSystemRuntime = $false
        try {
            $isSystemRuntime = ([IO.Path]::GetFullPath($resolvedPath)).TrimEnd('\') -ieq ([IO.Path]::GetFullPath($systemDll)).TrimEnd('\')
        }
        catch { }

        if ($isSystemRuntime) {
            $probe = [WinPEDeviceLink.Native.DeviceLinkClient]::TestRegistered()
            $activationMode = 'RegisteredWinRT'
        }
        else {
            return [pscustomobject]@{
                PSTypeName              = 'Windows.DeviceLink.RuntimeProbe'
                State                   = 'InspectionOnly'
                Ready                   = $false
                Environment             = $environment
                HostArchitecture        = $hostArchitecture
                DllPath                 = $resolvedPath
                DllPresent              = $true
                DllArchitecture         = $pe.Architecture
                PeMachine               = $pe.Machine
                FileVersion             = $file.VersionInfo.FileVersion
                ProductVersion          = $file.VersionInfo.ProductVersion
                SignatureStatus         = $signatureStatus
                MicrosoftSigned         = $microsoftSigned
                SignatureNote           = $signatureNote
                ActivationMode          = 'NotAttempted'
                LoadActivationSucceeded = $false
                NativeProbe             = $null
                NativeErrorCode         = $null
                BlockingReason          = 'Direct DLL activation is intentionally not attempted on full Windows. Use Windows PE for administrator-supplied runtime validation.'
            }
        }
    }
    elseif ($isArm64Host) {
        $activationMode = 'DirectDll'
        # WinPE may lack the catalog or the Authenticode provider. An explicit
        # validation failure must never fall back to the in-process loader.
        $blocked = $null
        if (-not (Test-WindowsDeviceLinkLocalRuntimeFile -File $file)) {
            $blocked = 'Select a local, original Windows.Management.Service.dll on the ARM64 WinPE device.'
        }
        elseif ($signatureStatus -eq 'Valid') {
            $microsoftSigned = $signature.SignerCertificate -and
                $signature.SignerCertificate.Subject -match '(?:^|,\s*)O=Microsoft Corporation(?:,|$)'
            if (-not $microsoftSigned) { $blocked = 'The ARM64 runtime signature is not from Microsoft.' }
        }
        elseif ($signatureStatus -notin @('NotSigned', 'Unavailable', 'UnknownError')) {
            $blocked = "The ARM64 runtime signature check failed ($signatureStatus)."
        }
        else {
            $signatureNote = "WinPE could not confirm the ARM64 runtime signature ($signatureStatus). Use a trusted Microsoft copy."
        }

        if ($blocked) {
            $activationMode = 'NotAttempted'
            $probe = [pscustomobject]@{ Success = $false; Message = $blocked }
        }
        else {
            $probe = Invoke-WindowsDeviceLinkArm64Probe -Path $resolvedPath
        }
    }
    else {
        $probe = [WinPEDeviceLink.Native.DeviceLinkClient]::Test($resolvedPath)
        $activationMode = 'DirectDll'
    }

    $nativeMessage = [string]$probe.Message
    $nativeErrorCode = $null

    if ($nativeMessage -match '(?i)HRESULT\s+0x([0-9A-F]{8})') {
        $nativeErrorCode = '0x' + $matches[1].ToUpperInvariant()
    }
    elseif ($nativeMessage -match '(?i)(?:Win32Exception|Win32\b|error)\D+(\d+)') {
        $nativeErrorCode = [string]$matches[1]
    }
    elseif ($nativeMessage -match '\((\d+)\)') {
        $nativeErrorCode = [string]$matches[1]
    }

    if ($probe.Success) {
        $state = 'Ready'
        $reason = $null
    }
    elseif ($activationMode -eq 'NotAttempted') {
        $state = 'InvalidRuntime'
        $reason = $nativeMessage
    }
    elseif ($nativeMessage -match '(?i)LoadLibraryEx failed' -and $nativeMessage -match '(?:\b126\b|module could not be found)') {
        $state = 'DependencyMissing'
        $reason = 'LoadLibraryEx could not resolve the supplied runtime or one of its dependencies.'
    }
    elseif ($nativeMessage -match '(?i)LoadLibraryEx failed') {
        $state = 'LoadFailed'
        $reason = $nativeMessage
    }
    else {
        $state = 'ActivationFailed'
        $reason = $nativeMessage
    }

    [pscustomobject]@{
        PSTypeName              = 'Windows.DeviceLink.RuntimeProbe'
        State                   = $state
        Ready                   = [bool]$probe.Success
        Environment             = $environment
        HostArchitecture        = $hostArchitecture
        DllPath                 = $resolvedPath
        DllPresent              = $true
        DllArchitecture         = $pe.Architecture
        PeMachine               = $pe.Machine
        FileVersion             = $file.VersionInfo.FileVersion
        ProductVersion          = $file.VersionInfo.ProductVersion
        SignatureStatus         = $signatureStatus
        MicrosoftSigned         = $microsoftSigned
        SignatureNote           = $signatureNote
        ActivationMode          = $activationMode
        LoadActivationSucceeded = [bool]$probe.Success
        NativeProbe             = $nativeMessage
        NativeErrorCode         = $nativeErrorCode
        BlockingReason          = $reason
    }
}
