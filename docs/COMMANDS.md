# WindowsDeviceLink command reference

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

The module exports 23 commands. See the [FAQ](FAQ.md) for examples.
Check your installed version's syntax in Windows PowerShell 5.1.

```powershell
Get-Command -Module WindowsDeviceLink
Get-Command Set-WindowsDeviceLinkTenant -Syntax
Get-Help Show-WindowsDeviceLink -Full
```

[Check support](#check-support) · [Connect](#connect-and-open-the-gui) · [Inspect](#inspect-a-device-or-tenant) · [Diagnose](#diagnose-an-association) · [Assign](#assign-and-complete) · [Offboard](#offboard-a-device)

## Check support

| Command | When to use it |
| --- | --- |
| `Test-WindowsDeviceLinkSupport` | Check architecture and runtime activation. Read `Reason` if `Supported` is false. |
| `Test-WindowsDeviceLinkRuntime` | Pass a runtime DLL with `-DllPath` to check version, architecture, signature status and activation. |
| `Test-WindowsDeviceLinkPreflight` | Check elevation, firmware access, TPM, Secure Boot, runtime and identity before completion. |

## Connect and open the GUI

| Command | When to use it |
| --- | --- |
| `Show-WindowsDeviceLink` | Open the [operator dashboard](GUI.md) as administrator. Direct sign-in defaults to `Interactive` on Windows 11 and `DeviceCode` in WinPE, including [ARM64](INSTALLATION.md#arm64-windows-pe). On Windows 11, set `-ScalePercent` (100–300) to override automatic [dashboard scaling](GUI.md#windows-11-and-windows-pe). |
| `Connect-WindowsDeviceLink` | Sign in to Microsoft Graph with delegated permissions. Use `-UseDeviceCode` for the Graph SDK device-code prompt. |
| `Get-WindowsDeviceLinkBackendTenant` | List tenants and capabilities from your [Azure Function](AZURE-BACKEND.md) using `-BackendUri` and a `SecureString` key. |

## Inspect a device or tenant

| Command | When to use it |
| --- | --- |
| `Get-WindowsDeviceLinkFirmwareState` | Inspect the four DeviceLink UEFI variables and creation timestamp. |
| `Get-WindowsDeviceLink` | Retrieve the local identity. Add `-OutputDirectory` to save a Windows-generated CSV. |
| `Export-WindowsDeviceLinkCsv` | Pipe in a DeviceLink object to export a CSV. Supply a folder for `-DestinationPath`. |
| `Get-WindowsDeviceLinkLocalAssociation` | Compare registry and JWT tenant hints for the current identity offline. Check `ConflictDetected`. |
| `Get-WindowsDeviceLinkStatus` | Inspect runtime, identity and firmware. Add `-Online -Method Interactive` for Direct lookup or supply the Backend URI and key. |
| `Get-WindowsDeviceLinkAssociation` | Look up one Direct tenant record by either `-SerialNumber` or `-AssociationId`. Specify `-Method Interactive` or `-Method DeviceCode`. |

> [!NOTE]
> Windows can create a base identity when a command retrieves it. After a
> reset, verify `0/4` with `Get-WindowsDeviceLinkFirmwareState` before you
> run status, preflight or another command that requests the identity.

## Diagnose an association

| Command | When to use it |
| --- | --- |
| `Test-WindowsDeviceLinkHealth` | Classify a status object. Without pipeline input, the command collects local status only. |
| `Get-WindowsDeviceLinkRepairPlan` | Turn a health assessment into a [repair recommendation](LIFECYCLE-REPAIR.md) without applying changes. |
| `Test-WindowsDeviceLinkAssociationJwt` | Check token structure, time and identity claims without exposing the token. Signature verification is unavailable. |
| `Test-WindowsDeviceLinkDiscovery` | Test network discovery on Windows 11 without starting configuration. |

To include the signed-in tenant in a repair plan, run the following pipeline.

```powershell
Get-WindowsDeviceLinkStatus -Online -Method Interactive |
    Test-WindowsDeviceLinkHealth |
    Get-WindowsDeviceLinkRepairPlan |
    Format-List *
```

## Assign and complete

Choose **one** of the first three commands for pre-association. All three
accept an optional [`-DeviceName`](ASSIGNED-DEVICE-NAME-PLAN.md).
Review the [assignment modes](TENANT-ASSIGNMENT-MODES.md) before a move.

| Command | Effect |
| --- | --- |
| `Set-WindowsDeviceLinkTenant` | Direct checks one tenant and creates a missing pre-association when eligible. Backend searches the catalog and can create, retain, move or explicitly repair a record. |
| `Initialize-WindowsDeviceLink` | Register a verified `LocalOnly` device. Add `-Associate` to complete on Windows 11. The initializer blocks implicit tenant moves. |
| `Register-WindowsDeviceLink` | Pipe in a DeviceLink object to create a pre-association through Direct sign-in or `-Method Webhook`. |
| `Set-WindowsDeviceLinkDeviceName` | Supply the tenant and association ID. The default is `Preassociated`. Backend always requires the serial number. For an [associated device](ASSIGNED-DEVICE-NAME-PLAN.md#associated-devices), supply `-ExpectedAssociationState Associated` and `-SerialNumber` in either mode. The [clear action in 1.2.2](ASSIGNED-DEVICE-NAME-PLAN.md#clear-an-individual-assignment) accepts `-DeviceName ''` with `-SerialNumber` to remove the individual assignment for the next enrollment. |
| `Complete-WindowsDeviceLinkAssociation` | On supported Windows 11, complete an existing pre-association and verify the local firmware and JWT. In [WinPE](WINPE-WORKFLOW.md), leave completion to Windows during OOBE. |

> [!WARNING]
> With `Set-WindowsDeviceLinkTenant`, Backend **New** and **Move** replace
> the local identity. **Move** also removes the source record. A same-tenant
> **Repair** replaces the cloud record using the current identity. Preview
> the decision with `-WhatIf` and verify the device and tenants first.

## Offboard a device

Follow the [offboarding guide](OFFBOARDING.md) for the current state.
For an associated device, end MDM enrollment, clear and verify local state,
then remove the cloud record. For a pre-associated device, cloud removal is
sufficient. Use `-WhatIf` to preview either command and `-Confirm` to request
a prompt before the change.

| Command | Effect |
| --- | --- |
| `Remove-WindowsDeviceLinkAssociation` | Delete the tenant record. Direct accepts a serial number or association ID. Backend resolves the source by serial number. Omitting the target uses the local serial number. |
| `Reset-WindowsDeviceLinkFirmwareState` | Remove and verify the local DeviceLink UEFI variables. Use `-PassThru` to inspect the result. The tenant record remains in place. |

Classic Autopilot registration, Intune managed-device records and Entra
device objects have separate lifecycles.
