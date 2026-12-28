# Windows PE workflow and support boundaries

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

Use **AMD64 Windows PE** to prepare a physical device for Intune before
installing Windows 11. Complete the association in Windows 11. ARM64 WinPE
remains [unsupported](https://github.com/roryvossepoel/WindowsDeviceLink/issues/74).

[Install the module](INSTALLATION.md#amd64-windows-pe) · [Supply the DLL](#bring-your-own-dll-byo-dll) · [Run the example](#example-pre-associate-from-windows-pe) · [Check capabilities](#support-matrix)

## Recommended deployment flow

![The device creates an identity, Intune stores a record and Windows 11 completes the binding](images/device-association-lifecycle.svg)

| Stage | What to do | Expected result |
|---|---|---|
| Boot WinPE | Load PowerShell, the module and a compatible runtime. [Verify support](INSTALLATION.md#verify-winpe-support). | The runtime activates on AMD64. |
| Prepare the device | Generate the identity and pre-associate it with the intended tenant. | Intune shows a pre-associated record. A local `2/4` alone cannot prove this. |
| Install Windows 11 | Use [current installation media](#windows-11-oobe-version-requirement) and connect to the network during OOBE. | Windows completes the binding. Check the tenant record and local state. |

A technician can also request completion from the Windows 11 OOBE Autopilot menu.
Check MDM enrollment separately after setup.

## Bring Your Own DLL (BYO-DLL)

Windows PE does not ship `Windows.Management.Service.dll` in the validated stock AMD64 image.

WindowsDeviceLink calls the compatibility path for this limitation **Bring Your Own DLL (BYO-DLL)**. The module and PowerShell Gallery package do not include, download or redistribute this Microsoft binary. `BYO-DLL` is used instead of `BYOD` to avoid confusion with the established *Bring Your Own Device* term.

BYO-DLL applies only when the target environment doesn't already provide a usable registered DeviceLink runtime:

- **Full Windows 11:** no BYO-DLL action is needed. Windows provides and registers the runtime.
- **Validated stock AMD64 WinPE:** the administrator supplies a compatible Microsoft-provided DLL.

The same compatible Microsoft binary used by Windows 11 can be activated directly in WinPE. Microsoft has not documented whether or when WinPE will include and register the DeviceLink runtime natively. WindowsDeviceLink therefore describes BYO-DLL as the current compatibility route without claiming that it is temporary or permanent. If native WinPE support appears later, the runtime-selection behavior can be reassessed.

Administrators may supply a compatible Microsoft-provided copy explicitly:

```powershell
Get-WindowsDeviceLink `
    -WindowsManagementServicePath 'E:\Windows.Management.Service.dll'
```

The runtime can also be placed in the module `Runtime` directory when appropriate for a controlled deployment image.

The administrator remains responsible for obtaining and using the Microsoft binary in accordance with Microsoft's licensing terms.

## Windows 11 OOBE version requirement

Use current Windows 11 installation media and service it with current cumulative updates before first boot. Microsoft explicitly recommends verifying that installation media contains the minimum required updates for Windows Autopilot device preparation.

The end-to-end WindowsDeviceLink validation on physical hardware produced these results:

| Windows 11 25H2 build | Observed Device Association OOBE behavior |
|---|---|
| `26200.9168` | Device Association wasn't picked up; generic OOBE was shown and the tenant record remained pre-associated. |
| `26200.9457` after `KB5129195` | OOBE automatically completed Device Association, local firmware changed from `2/4` to `4/4`, the tenant record changed to associated, and the assigned Device Preparation policy was used. |

These are project validation results, not a claim that `KB5129195` itself is the permanent minimum. For deployment media, use the latest supported cumulative update rather than pinning an imaging workflow to this single KB.

Microsoft requirements: <https://learn.microsoft.com/autopilot/device-preparation/requirements>

## What has been validated in AMD64 Windows PE

Version 1.1.3 adjusts the [dashboard layout](GUI.md#windows-11-and-windows-pe)
for WinPE display scaling. The [visual checks](../TESTING.md#winpe-layout-checks)
covered the preview UI without the runtime DLL. The runtime evidence below
comes from separate tests.

With an administrator-supplied compatible `Windows.Management.Service.dll`, the following has been validated on physical AMD64 hardware:

- direct DLL activation;
- DeviceLink runtime activation;
- TPM-backed DeviceLink identity generation/readout;
- Windows-generated DeviceLink CSV export;
- local DeviceLink firmware-state inspection;
- local DeviceLink firmware reset;
- tenant-side Device Association lookup;
- tenant-side pre-association;
- tenant-side Device Association removal;
- runtime and health diagnostics.

This makes Windows PE suitable for preparing a device before Windows installation.

## Native discovery and completion in Windows PE

WindowsDeviceLink research also validated that the DeviceLinkManager runtime can be directly activated in Windows PE.

However, native discovery currently stops at:

```text
RequestDiscoveryUrlAsync
HRESULT 0x81036C00
```

The following stages succeed before that failure:

```text
Load Windows.Management.Service.dll       OK
Activate DeviceLinkUtilities              OK
GetDeviceLinkInfoAsync                    OK
Activate DeviceLinkManager                OK
GetConfigureDeviceLinkResult              OK
RequestDiscoveryUrlAsync                  FAIL 0x81036C00
```

Windows PE intentionally contains a smaller Windows component set than full Windows. The research environment lacks several services, registrations and operating-system components that exist on full Windows. The project therefore does not attempt to transform Windows PE into a full Windows runtime by copying arbitrary system components.

The exact internal dependency represented by `0x81036C00` is not publicly documented.

### Current support statement

Native DeviceLink discovery/completion in Windows PE is therefore **experimental and not currently treated as a supported workflow**.

Follow the [recommended deployment flow](#recommended-deployment-flow) for imaging.

Full Windows remains the validated environment for explicitly invoking native DeviceLink discovery and `ConfigureDeviceLinkAsync` from WindowsDeviceLink.

## Example: pre-associate from Windows PE

Generate the identity:

```powershell
$deviceLink = Get-WindowsDeviceLink `
    -WindowsManagementServicePath 'E:\Windows.Management.Service.dll'
```

Then create the tenant-side pre-association:

```powershell
$deviceLink | Register-WindowsDeviceLink `
    -Method DeviceCode `
    -TenantId '<tenant-id>'
```

Expected state:

```text
Local firmware:       2/4
Tenant association:   preassociated
```

At this point the intended Windows PE task is complete. Install a sufficiently current Windows 11 image and allow OOBE to continue the Device Association lifecycle.

## Cleaning up from Windows PE

Tenant-side and local state remain separate.

Remove only the tenant-side Device Association:

```powershell
Remove-WindowsDeviceLinkAssociation `
    -SerialNumber '<serial-number>' `
    -Method DeviceCode `
    -TenantId '<tenant-id>'
```

Reset only the local DeviceLink firmware state:

```powershell
Reset-WindowsDeviceLinkFirmwareState
```

A local reset changes the device identity lifecycle and should be performed deliberately. It does not remove the tenant-side record automatically.

## Support matrix

| Capability | Full Windows | AMD64 WinPE + supplied runtime |
|---|---:|---:|
| Runtime validation | Yes | Yes |
| Generate/read DeviceLink identity | Yes | Yes |
| Export DeviceLink CSV | Yes | Yes |
| Inspect local firmware state | Yes | Yes |
| Reset local firmware state | Yes | Yes |
| Query tenant Device Association | Yes | Yes |
| Create pre-association | Yes | Yes |
| Remove tenant Device Association | Yes | Yes |
| Native discovery | Yes | Experimental / currently fails at `RequestDiscoveryUrlAsync` |
| Native completion / `ConfigureDeviceLinkAsync` | Yes | Not currently supported |
| Automatic association during Windows 11 OOBE | Yes | Happens after Windows installation |

## Why this split is intentional

Windows PE is primarily a deployment environment. Its most useful Device Association role is to establish the device identity and pre-association **before** Windows 11 is installed.

Windows 11 OOBE is the native environment designed to complete Device Association.

WindowsDeviceLink therefore treats:

- **WinPE** as a preparation and lifecycle-management environment;
- **full Windows / OOBE** as the validated native association-completion environment.

This boundary keeps the WinPE implementation useful without requiring unsupported transplantation of Windows components.
