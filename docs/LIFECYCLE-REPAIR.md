# DeviceLink lifecycle repair model

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

Use a repair plan to decide what to inspect next. The plan reads the health
assessment and leaves the device and tenant records unchanged.

## Public planning surface

`Get-WindowsDeviceLinkRepairPlan` converts a `Windows.DeviceLink.Health` assessment into a read-only `Windows.DeviceLink.RepairPlan` object.

The planner never registers, removes, resets, or reboots a device.

For a tenant-aware plan, collect local and cloud status in the intended tenant.

```powershell
Get-WindowsDeviceLinkStatus -Online -Method DeviceCode -TenantId '<tenant-id>' |
    Test-WindowsDeviceLinkHealth |
    Get-WindowsDeviceLinkRepairPlan |
    Format-List *
```

## Safety boundary

Health classification alone is never sufficient authorization for destructive lifecycle work.

The following flags always remain `False`.

- `RequiresCloudDelete`
- `RequiresFirmwareReset`
- `RequiresReboot`
- `DestructiveActionsAllowed`

Unknown, unsupported, cloud-error, firmware-error, incomplete and lifecycle-mismatch states always stop at investigation or re-check guidance.

## Safe non-destructive states

| Health state | Planner action | What to do |
|---|---|---|
| `LocalOnly` | `UseInitialize` | Use `Initialize-WindowsDeviceLink` only if you intend to pre-associate this device. |
| `Preassociated` | `NoAction` | No repair is needed. |
| `Associated` | `NoAction` | No repair is needed. |
| `LocalBaseIdentity` | `NoLocalRepair` | The local identity is healthy. Cloud state is still unknown. |
| `LocalCompleteFirmwareState` | `CheckCloudState` | Check the tenant record before making a lifecycle decision. |

## States that require investigation

Investigate the following states before taking any action.

- `CloudUnknown`
- `IncompleteFirmwareState`
- `CloudAssociationMissingWithCompleteFirmware`
- `PreassociatedUnexpectedFirmwareState`
- `AssociatedIncompleteFirmwareState`
- `UnclassifiedAssociationState`
- any future or unknown health state

These states must never trigger association removal or firmware reset solely because the state was observed.

## Explicit destructive lifecycle workflow

Confirm the device, tenant and exact association record before making a change.
If the lookup failed or the local and cloud states disagree, stop and investigate.
Choose the procedure that matches the intended outcome.

| Intention | Procedure |
|---|---|
| Offboard a [pre-associated device](OFFBOARDING.md#pre-associated-device) | Remove the tenant-side record and verify its absence. This step does not require a firmware reset. |
| Offboard an [associated device](OFFBOARDING.md#associated-device) | End MDM enrollment. Preview the local reset with `-WhatIf`, clear and verify the DeviceLink UEFI state, then remove and verify the cloud record. |
| [Move to another tenant](OFFBOARDING.md#tenant-move) | Choose the Direct or Backend procedure before removing anything. A Backend Move needs the existing source record to verify the transfer. |
| Investigate a stale record in the same tenant | Recheck after the expected lifecycle or reboot. [Backend repair](AZURE-BACKEND.md#reconcile) is a separate, explicit operation that replaces the cloud record. |

Only reboot when an administrator has authorized it. A reboot alone may leave
the firmware empty. When preparing a device for reuse, verify the new local
identity and the intended tenant association before proceeding.
