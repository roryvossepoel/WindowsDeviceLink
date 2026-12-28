# Device Association offboarding

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

Use this guide when a device leaves a tenant or changes owners. Check whether
the device is **Pre-associated** or **Associated** before removing anything.
For a [tenant move](#tenant-move), choose Direct or Backend first. A Backend
Move needs the source record in place.

> [!IMPORTANT]
> Device Association is separate from classic Windows Autopilot registration. This workflow removes Windows Autopilot device preparation **Device Association** state. It does not remove a classic Autopilot hardware-hash registration.

## Decision flow

Confirm the source tenant, device serial number and association ID. Use
[local and online status](ONLINE-METHODS.md#combined-online-status) together.
A failed cloud lookup leaves the state unknown.

```mermaid
flowchart TD
    A{"Association state?"}
    A -->|"Pre-associated"| B["Delete cloud association"]
    A -->|"Associated"| C["End MDM enrollment"]
    A -->|"Unknown or conflicting"| F["Stop and investigate"]
    C --> D["Clear and verify UEFI state"]
    D --> B
    B --> E["Verify association removed"]
```

The Direct commands below use Interactive sign-in on Windows 11. In AMD64
Windows PE, use `-Method DeviceCode` when tenant policy permits it. Supply
`-TenantId` for an explicit source tenant. If you omit `-SerialNumber` and
`-AssociationId`, the removal command looks up the local device by serial number.

## Pre-associated device

A pre-associated device has a tenant-side record. Windows has yet to complete
the association and write tenant affinity to UEFI. The expected state is
`2/4` firmware variables and a `preassociated` cloud record.

Preview removal and check the resolved record. This lookup requires sign-in.

```powershell
Remove-WindowsDeviceLinkAssociation -Method Interactive -WhatIf
```

If the target is correct, request confirmation before deleting the record.

```powershell
Remove-WindowsDeviceLinkAssociation -Method Interactive -Confirm
```

Alternatively, in the Intune admin center, go to **Devices** → **Enrollment** →
**Device association** → **Devices**. Select the verified record and choose
**Delete**. Repeat the lookup in the source tenant to verify removal.
No firmware reset is required for this state.

## Associated device

> [!NOTE]
> Removing the tenant-side Device Association does not immediately remove local tenant-identifying metadata. Live validation showed that a `4/4` device retained both the Association JWT `tenantId` and the current-LinkId registry `TenantIdHint` after cloud deletion. Use `Get-WindowsDeviceLinkLocalAssociation` to inspect this local state.

An associated device typically has `4/4` firmware variables, an Association
JWT and an `associated` cloud record. The local tenant affinity can survive
Windows reset, reinstallation and enrollment removal. Deleting only the
cloud record leaves the local association in place.

### 1. Remove MDM enrollment

As part of the normal decommissioning process, first ensure that the device is no longer enrolled with its MDM provider.

If the device remains enrolled, the MDM provider can attempt to associate it again on a subsequent check-in.

### 2. Clear the local Device Link UEFI state

Open an elevated Windows PowerShell session on the intended device. Preview
the reset before changing firmware.

```powershell
Reset-WindowsDeviceLinkFirmwareState -WhatIf
```

After reviewing the target, run the reset and confirm the prompt. `-PassThru`
returns the verified state.

```powershell
Reset-WindowsDeviceLinkFirmwareState -PassThru
```

The reset removes four DeviceLink variables from UEFI namespace
`{B3DE75DA-819C-4FD5-9F01-C3D49E8CBBD7}`.

- `DeviceLinkId`
- `DeviceLinkJwtCompressed`
- `DeviceLinkJwtLastWrite`
- `DeviceLinkCreationTimeUtc`

Verify that all four report `Present = False` immediately after reset (`0/4`).
Stop if any remain or verification fails.

> [!NOTE]
> A reboot alone may leave the device at 0/4. A later Device Link identity retrieval, such as `Get-WindowsDeviceLink`, can materialize a new base identity (2/4). Seeing `DeviceLinkId` and `DeviceLinkCreationTimeUtc` return later does not mean the old tenant association was restored.

### 3. Delete the tenant-side Device Association record

Once local cleanup is verified, preview removal in the source tenant.

```powershell
Remove-WindowsDeviceLinkAssociation -Method Interactive -WhatIf
```

Check the resolved record against the original association. If it matches,
remove it and confirm the prompt.

```powershell
Remove-WindowsDeviceLinkAssociation -Method Interactive -Confirm
```

Alternatively, follow the [Intune admin center steps](#pre-associated-device).
Verify the result with a fresh serial-number lookup in the same tenant.
If removal times out, check the cloud state before trying again.

## Associated-device flow

| Checkpoint | Expected result |
|---|---|
| MDM | Enrollment has ended. |
| Local firmware | Reset verification reports `0/4` before a new identity is generated. |
| Cloud | A successful lookup in the source tenant returns no matching association. |

## Local cleanup after an ownership transfer

If a device was transferred to a private owner and the organization removed the cloud
registration but left the local association behind, the new owner can reset the local
DeviceLink state without signing in to the former tenant.

Open Windows PowerShell using **Run as administrator**, start `Show-WindowsDeviceLink`,
and choose **Reset local**. Both Direct `Interactive` and `DeviceCode` support this,
including the default method when none is specified. Read the local-only warning and
explicitly confirm. **No** is the default. No cloud lookup or authentication is performed
by this action. Backend mode keeps its existing cloud-check requirement.

The CLI also supports a local reset. Review the confirmation before proceeding.

```powershell
Reset-WindowsDeviceLinkFirmwareState
```

This resets local firmware only. It cannot confirm that the organization removed its
cloud record, and it does not remove any remaining cloud registration or MDM enrollment.
Any remaining organization-side records must still be handled by that organization.

## What the firmware reset does not remove

Historical `HKLM:\SOFTWARE\Microsoft\Provisioning\AutopilotSettings\<LinkId>_TenantIdHint` and `_DiscoveryUrl` entries can also remain after the UEFI DeviceLink variables are reset. These stale entries are not active tenant affinity by themselves. WindowsDeviceLink only considers a registry hint when its LinkId prefix exactly matches the **current** UEFI `DeviceLinkId`.

The following objects and settings have their own lifecycle and remain after a
local firmware reset.

- Intune managed-device record
- Microsoft Entra ID device
- TPM ownership
- Classic Windows Autopilot registration
- Tenant-side Device Association record

## Windows reset or reinstall is not offboarding

Windows reset, reinstallation and enrollment removal can all leave the UEFI
association intact. Follow the [state-specific steps](#decision-flow) to offboard.

## Tenant move

End any existing MDM enrollment before transferring the device. Confirm both
tenants and choose one [assignment mode](TENANT-ASSIGNMENT-MODES.md).

- **Direct.** Follow the cleanup steps for the source state above. Verify
  removal, then sign in to the target tenant, pre-associate the intended
  device identity and verify the target record. A reboot alone may leave
  firmware at `0/4` until Windows retrieves a new identity.
- **Backend.** Leave the source record in place. Preview the assignment with
  `Set-WindowsDeviceLinkTenant` and `-WhatIf`. For a confirmed Move, the client
  renews the local identity. The Function verifies the source, removes the
  old record, verifies removal and creates the target record. Check the
  result before proceeding. If the operation is interrupted, perform a fresh
  lookup before another change.

Complete the association in supported Windows 11. In Windows PE, stop after
pre-association and let Windows complete the association during OOBE.

See [FIRMWARE-STATE.md](FIRMWARE-STATE.md) for firmware behavior and [REMOVE-ASSOCIATION.md](REMOVE-ASSOCIATION.md) for tenant-side deletion details.

## Microsoft documentation

- [Remove a Windows Autopilot device association](https://learn.microsoft.com/autopilot/device-preparation/device-association/remove-association)
- [Device association lifecycle management](https://learn.microsoft.com/autopilot/device-preparation/device-association/lifecycle-management)
