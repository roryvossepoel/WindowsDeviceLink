#requires -Version 5.1
# Internal worker. Test only activation, never generate a DeviceLink or contact a tenant.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try {
    . (Join-Path $PSScriptRoot '..\Get-WindowsDeviceLinkRuntimeInfo.ps1')
    $architecture = Get-WindowsDeviceLinkHostArchitecture
    if (-not (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') -or
        -not $architecture.Is64BitProcess -or $architecture.ProcessArchitecture -ne 'ARM64' -or
        $architecture.OSArchitecture -ne 'ARM64') {
        throw 'The activation check requires native ARM64 Windows PE.'
    }
    $executable = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if ((Get-WindowsDeviceLinkPeMachine -Path $executable).Architecture -ne 'ARM64') {
        throw 'The activation check requires an ARM64 PowerShell executable.'
    }

    $dll = Get-Item -LiteralPath $env:WDL_RUNTIME_PATH -ErrorAction Stop
    if (-not (Test-WindowsDeviceLinkLocalRuntimeFile -File $dll) -or
        (Get-WindowsDeviceLinkPeMachine -Path $dll.FullName).Architecture -ne 'ARM64') {
        throw 'Expected a local ARM64 Windows.Management.Service.dll.'
    }
    Add-Type -Path (Join-Path $PSScriptRoot '..\DeviceLinkNative.cs') -ErrorAction Stop
    if ($env:WDL_RUNTIME_SHA256 -notmatch '^[0-9A-F]{64}$' -or
        (Get-FileHash -LiteralPath $dll.FullName -Algorithm SHA256).Hash -ne $env:WDL_RUNTIME_SHA256) {
        throw 'The selected runtime changed during validation.'
    }
    $result = [WinPEDeviceLink.Native.DeviceLinkClient]::Test($dll.FullName, $true)
    if (-not $result.Success) { throw $result.Message }
    [Console]::WriteLine('READY ARM64 DirectDll IDeviceLinkUtilities')
    exit 0
}
catch {
    [Console]::Error.WriteLine(($_.Exception.GetBaseException().Message -replace '[\r\n]+',' '))
    exit 1
}
