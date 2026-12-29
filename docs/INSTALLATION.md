# WindowsDeviceLink installation guide

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

Use the [Windows 11 steps](#quick-start---windows-11) on a running PC.
For boot media, choose [AMD64 Windows PE](#amd64-windows-pe) or the
[ARM64 Windows PE preview](#arm64-windows-pe-preview) and
[supply the runtime DLL](#bring-your-own-dll-byo-dll-in-winpe).
If setup fails, start with [troubleshooting](#troubleshooting).

> [!IMPORTANT]
> [WindowsDeviceLink 1.1.3](https://www.powershellgallery.com/packages/WindowsDeviceLink/1.1.3)
> is an unsigned release. The examples pin this version so the installed and imported
> module match. For local builds, [import the extracted package](#test-a-source-package).

The module update does not require a new Function App deployment. Assigned device
names require a backend with the naming capability introduced in [1.1.0](releases/1.1.0.md).
See the [validation record](../TESTING.md) for the versions and environments tested.

## Quick start - Windows 11

Run 64-bit Windows PowerShell 5.1 as administrator:

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

Install-Module WindowsDeviceLink `
    -Repository PSGallery `
    -RequiredVersion 1.1.3 `
    -Force

Import-Module WindowsDeviceLink -RequiredVersion 1.1.3 -Force

Get-Module WindowsDeviceLink |
    Select-Object Name,Version,Path

Test-WindowsDeviceLinkSupport
```

Confirm that `Version` is `1.1.3` and `Supported` is `True`. If support fails,
inspect `Reason` and `DllSource`. Continue with the [first cloud lookup](GUI.md#first-cloud-lookup)
or the [PowerShell walkthrough](../README.md#powershell-cli).

On full Windows 11 (AMD64 or ARM64), use native PowerShell with the system
runtime registered by Windows. Leave `-WindowsManagementServicePath` unset.

## Test a source package

For development, extract a validated module package from Module CI to a separate directory. The
module manifest belongs at the root of that directory. Import its exact path in a
fresh native Windows PowerShell 5.1 session:

```powershell
Import-Module 'C:\Temp\WindowsDeviceLink-1.1.3\WindowsDeviceLink.psd1' -Force

Get-Module WindowsDeviceLink | Select-Object Name,Version,Path
Get-Command Set-WindowsDeviceLinkDeviceName
```

This verifies the selected source package and its assigned-name command. It does not replace
an install/import and GUI-startup check of the actual Gallery package.
Backend naming requires Function code that advertises the naming capability; the
existing application settings can be retained. See [backend compatibility](BACKEND-CONFIGURATION.md).

## Understand PowerShellGet and PackageManagement first

`Install-Module`, `Save-Module`, `Find-Module` and related Gallery commands are provided by PowerShellGet. PowerShellGet uses PackageManagement for package-provider functionality.

Before troubleshooting WindowsDeviceLink, inspect what is actually available:

```powershell
Get-Module PowerShellGet,PackageManagement -ListAvailable |
    Sort-Object Name,Version -Descending |
    Select-Object Name,Version,Path
```

`-ListAvailable` shows modules installed on disk. It does **not** tell you which version is currently loaded in the PowerShell process.

Check the loaded versions separately:

```powershell
Get-Module PowerShellGet,PackageManagement |
    Select-Object Name,Version,Path
```

And check which module provides `Install-Module`:

```powershell
Get-Command Install-Module |
    Select-Object Name,Source,Version
```

This distinction matters when multiple PowerShellGet versions are present. A PowerShell session can have an older version loaded even when a newer version exists on disk, or vice versa.

## Stable and prerelease packages

Stable `1.1.3` installs without `-AllowPrerelease`. To deliberately include previews
when selecting a package, add `-AllowPrerelease`:

```powershell
Install-Module WindowsDeviceLink `
    -Repository PSGallery `
    -AllowPrerelease
```

If `Install-Module` does not recognize `-AllowPrerelease`, the active PowerShellGet version is too old for this workflow. Inspect `Get-Command Install-Module` and the available PowerShellGet versions before continuing.

## TLS and PowerShell Gallery connectivity

The PowerShell Gallery requires TLS 1.2 or later. In older/minimal Windows PowerShell environments, explicitly selecting TLS 1.2 can avoid repository connectivity failures:

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
```

Check repository registration:

```powershell
Get-PSRepository
```

Check package discovery without installing anything:

```powershell
Find-Module WindowsDeviceLink `
    -Repository PSGallery |
    Select-Object Name,Version,Repository,PublishedDate
```

## NuGet provider

Some Windows PowerShell / PackageManagement environments prompt to install or update the NuGet provider when Gallery operations are first used.

Inspect providers with:

```powershell
Get-PackageProvider -ListAvailable
```

If PackageManagement explicitly reports that the NuGet provider is missing, install it from a trusted network connection:

```powershell
Install-PackageProvider NuGet -Force
```

Do not add provider-install commands to deployment automation unless the environment actually requires them. Prefer preparing WinPE with known PowerShellGet/PackageManagement dependencies in advance.

## Clean verification after installation

After installation:

```powershell
Import-Module WindowsDeviceLink -RequiredVersion 1.1.3 -Force

Get-Module WindowsDeviceLink |
    Select-Object Name,Version,Path

Get-Command -Module WindowsDeviceLink |
    Sort-Object Name |
    Select-Object Name
```

For `1.1.3`, verify the exported command set directly:

```powershell
Get-Command -Module WindowsDeviceLink |
    Sort-Object Name |
    Select-Object Name
```

The module includes the read-only `Test-WindowsDeviceLinkRuntime` diagnostic for validating an administrator-supplied runtime DLL before using DeviceLink identity workflows.

Then run:

```powershell
Test-WindowsDeviceLinkSupport | Format-List *
```

## ARM64 Windows PE preview

Use the **1.2.0-preview1** source package for this path. The Gallery commands
for 1.1.3 below apply to AMD64 WinPE only.

1. Prepare native ARM64 boot media with the Windows ADK and WinPE add-on.
   Use [Microsoft's PowerShell setup](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpe-adding-powershell-support-to-windows-pe?view=windows-11)
   with `arm64` paths. Add `WinPE-WMI`, `WinPE-NetFX`, `WinPE-Scripting` and
   `WinPE-PowerShell` in that order. Use [matching components](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpe-add-packages--optional-components-reference?view=windows-11)
   from the same ADK build and include their language packages.
2. In the preview's successful [Module CI run](https://github.com/roryvossepoel/WindowsDeviceLink/actions/workflows/ci.yml),
   download `WindowsDeviceLink-candidate-<sha>` and extract the complete module
   to `E:\WindowsDeviceLink`. Supply an original, compatible ARM64
   `Windows.Management.Service.dll` from a licensed Windows source on trusted
   local storage. Adjust both example paths to match your media.
3. Boot the physical device into ARM64 WinPE. In a fresh native Windows
   PowerShell 5.1 session, check the exact package and runtime before signing in.

```powershell
$module = Import-Module 'E:\WindowsDeviceLink\WindowsDeviceLink.psd1' -PassThru -ErrorAction Stop
$module | Select-Object Version, Path, @{Name='Prerelease'; Expression={$_.PrivateData.PSData.Prerelease}}

$dll = 'E:\Runtime\Windows.Management.Service.dll'
Test-WindowsDeviceLinkRuntime -DllPath $dll | Format-List *
Test-WindowsDeviceLinkSupport -WindowsManagementServicePath $dll | Format-List *
```

Look for version `1.2.0` with `Prerelease` set to `preview1`, `ARM64` for both
host and DLL, `DirectDll` activation, `Ready = True` and `Supported = True`.
On failure, check `BlockingReason`, `NativeErrorCode` and `Reason`. The
activation check runs in a separate PowerShell process that honors the
execution policy. Check that the complete module is present and its scripts
can run under your policy. To avoid repeated process launches during a refresh,
the module reuses a successful check for up to 15 seconds when the local path
and SHA-256 hash are unchanged.

Once the checks pass, open the dashboard in the same session.

```powershell
Show-WindowsDeviceLink -Method DeviceCode -WindowsManagementServicePath $dll
```

Choose **Sign in**, verify the tenant and select **Pre-associate**.
Use **Refresh cloud** to confirm the record before booting Windows 11.
See the [ARM64 lab results](WINPE-WORKFLOW.md#arm64-winpe-preview).

## AMD64 Windows PE

Windows PE needs more preparation than full Windows.

At a high level:

```text
AMD64 Windows PE
    -> Windows PowerShell support
    -> PackageManagement / PowerShellGet
    -> TLS 1.2 and PSGallery connectivity
    -> WindowsDeviceLink from PSGallery
    -> Bring Your Own DLL (BYO-DLL)
    -> user-supplied Windows.Management.Service.dll
    -> Test-WindowsDeviceLinkSupport
```

### PowerShell support in WinPE

WindowsDeviceLink currently targets 64-bit Windows PowerShell 5.1-compatible environments. Build WinPE with the PowerShell-related optional components and their dependencies appropriate to the ADK/WinPE version you use.

After booting WinPE, inspect the environment rather than assuming it is correct:

```powershell
$PSVersionTable

Get-Module PowerShellGet,PackageManagement -ListAvailable |
    Select-Object Name,Version,Path

Get-Command Install-Module |
    Select-Object Name,Source,Version
```

### Validated WinPE PowerShellGet environment

The Gallery smoke tests were performed in AMD64 WinPE with PowerShellGet `2.2.5` active. Multiple versions were present in the image, including the older inbox `1.0.0.1`, so checking the active command source was important.

### Current WinPE install behavior for unsigned packages

The module remains unsigned. Earlier preview testing in AMD64 WinPE established that normal `Install-Module ... -AllowPrerelease -Force` can fail with `InvalidModuleAuthenticodeSignature`, while `Find-Module`, `Save-Module`, direct import, and installation with `-SkipPublisherCheck` work.

This is documented as a WinPE installation limitation/workaround for the unsigned package, not as a WindowsDeviceLink runtime failure.

### Recommended WinPE installation for 1.1.3

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

Install-Module WindowsDeviceLink `
    -Repository PSGallery `
    -RequiredVersion 1.1.3 `
    -SkipPublisherCheck `
    -Force
```

`-SkipPublisherCheck` bypasses PowerShellGet's publisher check. Use it only when you intentionally trust the package source and understand the tradeoff. It is **not** required for the validated Windows 11 installation.

The SignPath Foundation application was reviewed but not approved at this stage because the project does not yet have enough external adoption/visibility signals. Code signing can be revisited as the project grows.

### WinPE fallback: Save-Module + Import-Module

If `Install-Module` is undesirable or fails, `Save-Module` is also validated:

```powershell
New-Item -ItemType Directory -Path X:\Temp -Force | Out-Null

Save-Module WindowsDeviceLink `
    -Path X:\Temp `
    -Repository PSGallery `
    -RequiredVersion 1.1.3 `
    -Force
```

Then import the saved version explicitly. For version `1.1.3`, the saved folder is `1.1.3`:

```powershell
Import-Module 'X:\Temp\WindowsDeviceLink\1.1.3\WindowsDeviceLink.psd1' -Force
```

## Bring Your Own DLL (BYO-DLL) in WinPE

The PowerShell Gallery package intentionally does **not** redistribute Microsoft's `Windows.Management.Service.dll`.

WindowsDeviceLink calls this WinPE compatibility path **Bring Your Own DLL (BYO-DLL)**. The abbreviation avoids confusion with the established *Bring Your Own Device* meaning of BYOD. It is needed because the validated stock AMD64 WinPE image doesn't include the DeviceLink runtime DLL. It does not apply to full Windows 11, where Windows already provides and registers the runtime.

The same compatible Microsoft binary used by Windows 11 can be activated directly in WinPE. Microsoft has not documented whether or when WinPE will include and register this runtime natively, so the project doesn't characterize BYO-DLL as temporary or permanent.

Match the DLL to the native WinPE architecture. Use AMD64 for AMD64 media and ARM64 for the [ARM64 preview](#arm64-windows-pe-preview). Place the file in the corresponding module's Runtime directory:

```text
<WindowsDeviceLink module directory>\Runtime\Windows.Management.Service.dll
```

For example:

```text
X:\Program Files\WindowsPowerShell\Modules\WindowsDeviceLink\1.1.3\Runtime\Windows.Management.Service.dll
```

Or pass the DLL explicitly to commands that expose `-WindowsManagementServicePath`.

WindowsDeviceLink does not provide, download, or redistribute this DLL. Obtain it only from a properly licensed Microsoft Windows source and keep its architecture/build compatible with the WinPE image.

See [`../src/WindowsDeviceLink/Runtime/README.md`](../src/WindowsDeviceLink/Runtime/README.md).

## Verify WinPE support

If the DLL is in the module's `Runtime` folder, run the following check.
For a separate DLL, pass the same `-WindowsManagementServicePath` to each
command that needs the runtime.

```powershell
Test-WindowsDeviceLinkSupport | Format-List *
```

Without the user-supplied DLL, a WinPE result can correctly report:

```text
Supported      : False
Environment    : WindowsPE
Architecture   : AMD64
ActivationMode : DirectDll
```

After supplying a compatible DLL, the validated result reports support with direct-DLL activation. Identity generation/readout and the WinPE pre-association workflow have been validated on physical AMD64 hardware. Native DeviceLink discovery/completion in WinPE is not currently a supported workflow; see [WINPE-WORKFLOW.md](WINPE-WORKFLOW.md).

## Validate status and health

Local diagnostics:

```powershell
Get-WindowsDeviceLinkStatus | Format-List *

Get-WindowsDeviceLinkStatus |
    Test-WindowsDeviceLinkHealth |
    Format-List *
```

Optional tenant correlation:

```powershell
Get-WindowsDeviceLinkStatus `
    -Online `
    -Method DeviceCode `
    -TenantId '<tenant-id>' |
    Test-WindowsDeviceLinkHealth |
    Format-List *
```

These paths have been validated in both Windows 11 and AMD64 WinPE.

## Firmware-state commands do not expose raw JWT data

After importing the module, firmware state can be inspected with:

```powershell
Get-WindowsDeviceLinkFirmwareState
```

Only the validated safe `DeviceLinkCreationTimeUtc` timestamp is decoded. Raw `DeviceLinkId` and JWT contents are not returned.

For a non-destructive reset test:

```powershell
Reset-WindowsDeviceLinkFirmwareState -WhatIf
```

Do not run the reset without `-WhatIf` unless you intentionally want to reset the local DeviceLink identity/association firmware state.

## Troubleshooting

### `Install-Module` is not recognized

PowerShellGet is missing or not available in the current PowerShell session.

Check:

```powershell
Get-Module PowerShellGet -ListAvailable
```

### `-AllowPrerelease` is not recognized

The active `Install-Module` command is from an older PowerShellGet version.

Check:

```powershell
Get-Command Install-Module |
    Select-Object Name,Source,Version
```

### Multiple PowerShellGet versions are shown

This is normal on some Windows/WinPE images. `-ListAvailable` shows what exists on disk. `Get-Module PowerShellGet` shows what is loaded. `Get-Command Install-Module` shows which module/version supplies the command you are actually invoking.

### PSGallery cannot be reached

Check TLS and repository registration:

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Get-PSRepository
Find-Module WindowsDeviceLink -Repository PSGallery
```

### NuGet provider error

Inspect PackageManagement providers:

```powershell
Get-PackageProvider -ListAvailable
```

Only install/update the NuGet provider if PackageManagement reports that it is required.

### `InvalidModuleAuthenticodeSignature` in WinPE

For the unsigned 1.1.3 package in AMD64 WinPE, use this workaround if PowerShellGet reports a publisher-check error.

```powershell
Install-Module WindowsDeviceLink `
    -Repository PSGallery `
    -RequiredVersion 1.1.3 `
    -SkipPublisherCheck `
    -Force
```

Validated fallback:

```powershell
Save-Module WindowsDeviceLink `
    -Path X:\Temp `
    -Repository PSGallery `
    -RequiredVersion 1.1.3 `
    -Force
```

then import the saved manifest directly.

### `Test-WindowsDeviceLinkSupport` is False in WinPE

First check whether the runtime DLL exists:

```powershell
Get-Module WindowsDeviceLink |
    Select-Object Name,Version,Path
```

Locate that version's `Runtime` directory and verify:

```powershell
Test-Path '<module-directory>\Runtime\Windows.Management.Service.dll'
```

If the DLL is absent, supply a compatible Microsoft copy or pass `-WindowsManagementServicePath` explicitly.

### Module path points to a development checkout

For a Gallery smoke test, make sure `Get-Module WindowsDeviceLink` points to the installed/saved Gallery package rather than a GitHub checkout. Remove the currently loaded module and import the intended package explicitly if necessary.

## Security notes

- Prefer PSGallery over arbitrary download locations.
- Do not publish or log DeviceLink payloads, raw firmware JWT data, tenant secrets, API keys, certificate private keys, serial-number test data, or exported identity files.
- `-SkipPublisherCheck` reduces a publisher-verification control. It is a current WinPE workaround for the unsigned package, not the preferred long-term state.
- If trusted code signing is added later, the WinPE installation path should be retested without `-SkipPublisherCheck`.
- The separately supplied Microsoft DLL remains subject to Microsoft's licensing and redistribution terms.

## Related documentation

- [`WINPE-WORKFLOW.md`](WINPE-WORKFLOW.md)
- [`FIRMWARE-STATE.md`](FIRMWARE-STATE.md)
- [`ONLINE-METHODS.md`](ONLINE-METHODS.md)
- [`REMOVE-ASSOCIATION.md`](REMOVE-ASSOCIATION.md)
- [`../TESTING.md`](../TESTING.md)
