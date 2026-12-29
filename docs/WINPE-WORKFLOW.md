# Windows PE workflow and support boundaries

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

Prepare a physical device for Intune in **AMD64 WinPE** or
[ARM64 WinPE](#arm64-winpe). Complete the association in
Windows 11. ARM64 WinPE support starts with version 1.2.0.

[Install on AMD64](INSTALLATION.md#amd64-windows-pe) · [Install on ARM64](INSTALLATION.md#arm64-windows-pe) · [Supply the DLL](#bring-your-own-dll-byo-dll) · [Run the example](#example-pre-associate-from-windows-pe) · [Check capabilities](#support-matrix)

## Recommended deployment flow

![The device creates an identity, Intune stores a record and Windows 11 completes the binding](images/device-association-lifecycle.svg)

| Stage | What to do | Expected result |
|---|---|---|
| Boot WinPE | Load PowerShell, the module and a compatible runtime. [Verify support](INSTALLATION.md#verify-winpe-support). | The runtime activates with `DirectDll`. |
| Prepare the device | Generate the identity and pre-associate it with the intended tenant. | Intune shows a pre-associated record. A local `2/4` alone cannot prove this. |
| Boot or install Windows 11 | Use [current installation media](#windows-11-oobe-version-requirement) and connect to the network during OOBE. | Windows completes the binding. Check the tenant record and local state. |

A technician can also request completion from the Windows 11 OOBE Autopilot menu.
Check MDM enrollment separately after setup.

## Bring Your Own DLL (BYO-DLL)

Windows PE does not ship `Windows.Management.Service.dll` in the validated stock AMD64 image.

WindowsDeviceLink calls the compatibility path for this limitation **Bring Your Own DLL (BYO-DLL)**. The module and PowerShell Gallery package do not include, download or redistribute this Microsoft binary. `BYO-DLL` is used instead of `BYOD` to avoid confusion with the established *Bring Your Own Device* term.

- **Full Windows 11** provides and registers its own runtime.
- **AMD64 WinPE** requires a compatible AMD64 DLL.
- **ARM64 WinPE** requires a compatible ARM64 DLL on trusted local storage and native ARM64 Windows PowerShell 5.1.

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

## ARM64 WinPE

Follow the [ARM64 installation steps](INSTALLATION.md#arm64-windows-pe)
to check the supplied runtime and open `Show-WindowsDeviceLink`. Use **Sign in**
with DeviceCode. Verify the target tenant, enter an optional name, select
**Pre-associate** and check the record with **Refresh cloud**. To revise a
name while the record is still pre-associated, use **Apply name**.

In a [lab build for #74](https://github.com/roryvossepoel/WindowsDeviceLink/issues/74)
on one physical Surface Laptop (7th Edition), the dashboard activated a supplied
ARM64 DLL, read the local identity and exported the CSV. Direct DeviceCode
pre-association and a subsequent name change were confirmed in Intune.
Restarting into the existing Windows 11 OOBE installation completed association.
After the operator assigned a device preparation policy without a naming template,
`hostname` returned the revised name. In a [separate fresh OOBE test](../TESTING.md#individual-name-and-policy-template-in-oobe),
Windows used the individual name with a different policy template configured.
Neither test covered enrollment completion. The ARM64 WinPE Backend and
offboarding workflows remain unverified.

## What has been validated in AMD64 Windows PE

Version 1.1.3 introduced changes to the [dashboard layout](GUI.md#windows-11-and-windows-pe)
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

The following discovery results come from AMD64 WinPE. The DeviceLinkManager runtime activated directly in that environment.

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

Verify the cloud record, then boot into Windows 11 OOBE or install a current Windows 11 image. Windows completes the association during network-connected OOBE.

## Cleaning up from Windows PE

For WinPE, cleanup was tested on AMD64 only. Tenant-side and local state remain separate.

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

Both WinPE columns assume a compatible administrator-supplied runtime.
The ARM64 column reflects the physical lab run above.

| Capability | Windows 11 | AMD64 WinPE | ARM64 WinPE |
|---|---|---|---|
| Runtime activation | Yes | Yes | Yes |
| Generate/read DeviceLink identity | Yes | Yes | Read verified |
| Export DeviceLink CSV | Yes | Yes | Yes |
| Inspect local firmware state | Yes | Yes | Base identity observed |
| Reset local firmware state | Yes | Yes | Untested |
| Query tenant Device Association | Yes | Yes | Direct DeviceCode |
| Create pre-association | Yes | Yes | Direct DeviceCode |
| Change an assigned name before association | Yes | Untested here | Direct DeviceCode |
| Remove tenant Device Association | Yes | Yes | Untested |
| Native discovery | Yes | Experimental, fails at `RequestDiscoveryUrlAsync` | Unsupported |
| Native completion / `ConfigureDeviceLinkAsync` | Yes | Unsupported | Unsupported |
| Automatic association during Windows 11 OOBE | Yes | Boot Windows 11 | Boot Windows 11 |

## Why this split is intentional

Windows PE is primarily a deployment environment. Its most useful Device Association role is to establish the device identity and pre-association **before** Windows 11 is installed.

Windows 11 OOBE is the native environment designed to complete Device Association.

WindowsDeviceLink therefore treats:

- **WinPE** as a preparation and lifecycle-management environment;
- **full Windows / OOBE** as the validated native association-completion environment.

This boundary keeps the WinPE implementation useful without requiring unsupported transplantation of Windows components.
