# WinPE Bring Your Own DLL (BYO-DLL)

WindowsDeviceLink supports Windows PE, but the PowerShell Gallery package intentionally does **not** include `Windows.Management.Service.dll`.

`Windows.Management.Service.dll` is a Microsoft Windows binary. Redistribution rights for this specific file have not been confirmed, so WindowsDeviceLink does not redistribute it in public packages.

WindowsDeviceLink calls this WinPE compatibility path **Bring Your Own DLL (BYO-DLL)**. The abbreviation avoids confusion with *Bring Your Own Device*. BYO-DLL is not required on full Windows 11 because Windows provides and registers the runtime. The same compatible Microsoft binary can be activated directly in WinPE. Microsoft has not documented whether or when WinPE will provide native DeviceLink runtime support.

## Windows 11

No action is required. On full Windows 11, WindowsDeviceLink uses the registered Windows Runtime and the system copy at:

```text
C:\Windows\System32\Windows.Management.Service.dll
```

## Windows PE

Supply a compatible copy matching the native WinPE architecture. Use AMD64 for
AMD64 WinPE. For ARM64 WinPE, use the 1.2.0-preview1 module with native ARM64
Windows PowerShell 5.1 and an original ARM64 DLL on trusted local storage.
The ARM64 activation check starts a separate PowerShell process and respects
the execution policy. The 1.1.3 release supports ARM64 on full Windows only.

The easiest option is to place the file here after installing/downloading the module:

```text
<module-root>\Runtime\Windows.Management.Service.dll
```

You can then run:

```powershell
Test-WindowsDeviceLinkSupport
Get-WindowsDeviceLink
```

Alternatively, leave the Runtime folder empty and provide the DLL explicitly:

```powershell
Test-WindowsDeviceLinkSupport -WindowsManagementServicePath 'X:\Path\Windows.Management.Service.dll'

Get-WindowsDeviceLink -WindowsManagementServicePath 'X:\Path\Windows.Management.Service.dll'
```

Use a DLL from a properly licensed Windows source and ensure the architecture/build is compatible with the WinPE environment. WindowsDeviceLink validates the file signature where possible and performs a native activation probe before using it.
