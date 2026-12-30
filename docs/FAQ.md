# WindowsDeviceLink FAQ

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

| Task | Jump to |
| --- | --- |
| Check a device | [Current state](#what-state-is-the-device-in) · [Common states](#what-are-the-common-states) · [Local tenant](#can-windowsdevicelink-determine-the-tenant-locally) |
| Get started | [Operator GUI](#is-there-a-gui) · [Display scaling](#how-do-i-adjust-the-dashboard-scale) · [Backend sign-in](#does-the-backend-gui-always-prompt-for-an-api-key) · [Windows PE](#can-the-module-be-used-in-winpe) · [Export CSV](#how-do-i-get-the-local-identity-or-export-a-csv) |
| Prepare for OOBE | [Pre-associate](#how-do-i-pre-associate-a-device) · [Device name](#why-does-intune-show-associated-but-not-yet-named) · [Complete in Windows 11](#how-do-i-complete-an-existing-pre-association) · [Do both](#can-i-register-and-complete-in-one-command) · [Autopilot v1](#do-i-need-to-delete-the-autopilot-v1-object-before-transitioning-to-device-preparation) |
| Device naming | [Individual name or template](#which-name-does-windows-use-when-a-policy-template-is-also-set) · [Old name after restart](#why-does-oobe-still-show-the-old-name-after-a-restart) · [Change after association](#can-i-change-the-assigned-name-after-association) |
| Transfer or retire | [Offboard](#is-deleting-the-device-association-record-from-intune-enough-to-offboard-the-device) · [Remove a cloud record](#how-do-i-remove-only-the-cloud-record) · [Reset local state](#how-do-i-reset-only-the-local-identity) · [Move tenants](#how-do-i-move-a-device-to-another-tenant) |
| Investigate | [Diagnostics](#what-should-i-run-before-troubleshooting) · [Timings](#how-long-do-the-common-operations-take) · [Preview a change](#can-i-use--whatif) · [Command effects](#which-command-changes-which-layer) |

Use native 64-bit **Windows PowerShell 5.1** as administrator on the target
device. Replace placeholders with your own values. For Direct cloud operations,
check [Graph permissions and sign-in](APP-REGISTRATION.md) first.

<a id="start-here-what-state-is-the-device-in"></a>

## What state is the device in?

For local status, run the first command. To include the selected tenant,
run the second. Direct mode uses the signed-in tenant unless you supply
`-TenantId '<tenant-guid>'`.

```powershell
Get-WindowsDeviceLinkStatus | Format-List *
Get-WindowsDeviceLinkStatus -Online -Method DeviceCode | Format-List *
```

Check `CloudChecked` before interpreting `AssociationState`. A successful
`NotAssociated` lookup found no match in the tenant checked. If the state is
`Unknown`, inspect `AssociationError` and resolve the lookup before making
changes. A Direct lookup covers one tenant at a time.

> [!TIP]
> Immediately after a firmware reset, run `Get-WindowsDeviceLinkFirmwareState`
> first. A status check requests the identity and can cause Windows to create
> a new one.

## What are the common states?

Pass online status to `Test-WindowsDeviceLinkHealth` to see the health state
and a recommended action.

```powershell
Get-WindowsDeviceLinkStatus -Online -Method DeviceCode |
    Test-WindowsDeviceLinkHealth |
    Format-List State, Severity, Summary, RecommendedAction
```

<a id="localonly"></a>
<a id="preassociated"></a>
<a id="associated"></a>

| Health state | UEFI variables | Tenant record | What to do |
| --- | --- | --- | --- |
| `LocalOnly` | [`2/4`](#what-does-firmware-24-mean) | No match in the checked tenant | Confirm the target tenant before registering. |
| `Preassociated` | `2/4` | `preassociated` | Let Windows finish during OOBE or complete on supported Windows 11. |
| `Associated` | [`4/4`](#what-does-firmware-44-mean) | `associated` | Check the local association token if troubleshooting. Verify Intune enrollment separately. |

Without an online check, `2/4` and `4/4` can only establish local state.
If the firmware is incomplete or disagrees with the cloud, review a
[repair plan](#what-should-i-run-before-troubleshooting) before changing either.

## Can WindowsDeviceLink determine the tenant locally?

Yes, if the device has local evidence. This command works offline.

```powershell
Get-WindowsDeviceLinkLocalAssociation | Format-List *
```

It compares the `tenantId` claim in `DeviceLinkJwtCompressed` with the
`<LinkId>_TenantIdHint` value under
`HKLM:\SOFTWARE\Microsoft\Provisioning\AutopilotSettings`. Only a hint with
the current UEFI `DeviceLinkId` prefix counts. Historical hints are ignored.

| `TrustLevel` | Evidence |
| --- | --- |
| `CorrelatedLocalSources` | Registry hint and association token agree. |
| `StructurallyObservedJwtClaim` | Only the token contains a tenant ID. |
| `LocalRegistryHint` | Only the current registry hint contains a tenant ID. |
| `Conflict` | The two sources disagree. `ConflictDetected` is true and `TenantId` is empty. |
| `Unavailable` | Neither source identifies a tenant. |

Local hints can outlive a cloud record. Verify the current tenant online
before moving or removing a device. [Token signature verification](#does-windowsdevicelink-validate-the-cryptographic-jwt-signature)
is unavailable.

## Is there a GUI?

Yes. Open the dashboard to inspect local and cloud state, export a CSV,
pre-associate a device, assign a name or manage offboarding. The activity
pane shows progress.

```powershell
Show-WindowsDeviceLink
```

Direct mode defaults to `Interactive` on Windows 11 and `DeviceCode` in
Windows PE. To request a device code on Windows 11, run
`Show-WindowsDeviceLink -Method DeviceCode`.

To load a tenant list, choose **one** of these [configuration options](CONFIGURATION.md).
The third example assumes `$config` contains the JSON text.

```powershell
Show-WindowsDeviceLink -Configuration 'E:\Config\devicelink.json'
Show-WindowsDeviceLink -Configuration 'https://config.example.com/devicelink.json'
Show-WindowsDeviceLink -Configuration $config
```

One configured tenant displays a fixed name. Multiple tenants enable a
selector. Displaying those names requires no additional Graph permissions.
A tenant-specific client ID overrides a shared client ID. Use `-Configuration`
on its own for tenant and client settings. Backend obtains its catalog from
the Function App. See the [GUI guide](GUI.md) for all launch options.

## How do I adjust the dashboard scale?

On Windows 11, open version 1.2.2 on the intended monitor. The dashboard reads
the window DPI at startup. Close and reopen it after changing the Windows
display scale. For a one-time override, try `Show-WindowsDeviceLink -ScalePercent 150`.
The [dashboard guide](GUI.md#windows-11-and-windows-pe) explains the range and
screen-width limit. Windows PE calculates its own scale.

## Does the Backend GUI always prompt for an API key?

No. `Read-Host` in the examples collects the key. If you already have the key
as a `SecureString`, pass it with `-BackendApiKey` and `-BackendUri`. The GUI
can then open without a key prompt or operator sign-in.

Use the [launcher example](GUI.md#launch-the-backend-gui-without-an-api-key-prompt)
in a private script. Keep the key out of source control and WinPE images.
Tenant selection and GUI actions still require an operator. For unattended
work, use the [Backend CLI](TENANT-ASSIGNMENT-MODES.md#gui-and-cli-are-different-operator-surfaces)
with a securely supplied key and an explicit target tenant.

## Can the module be used in WinPE?

Yes. WindowsDeviceLink 1.2.0 and later support pre-association on native
[AMD64](INSTALLATION.md#amd64-windows-pe) and [ARM64](INSTALLATION.md#arm64-windows-pe)
WinPE. Supply a compatible `Windows.Management.Service.dll` that matches the
architecture. Place it in the module's `Runtime` folder or pass its local path
explicitly. The project does not distribute the Microsoft DLL.

```powershell
Show-WindowsDeviceLink -WindowsManagementServicePath 'X:\Runtime\Windows.Management.Service.dll'
```

1. Inspect the local identity, verify the intended tenant and choose **Pre-associate**.
2. Check for a `preassociated` tenant record, then boot or install Windows 11.
3. Connect to the network during the out-of-box experience (OOBE). Windows completes Device Association.

[Both WinPE paths](WINPE-WORKFLOW.md#support-matrix) have lab coverage for
lookup and CSV export. WinPE offboarding was tested on AMD64 only.
**Associate** is disabled in WinPE. In AMD64 testing, native discovery
failed at `RequestDiscoveryUrlAsync` with `0x81036C00`.
Use full Windows 11 for explicit discovery and `ConfigureDeviceLinkAsync`.

See [WinPE setup](WINPE-WORKFLOW.md) and [installation requirements](INSTALLATION.md).

<a id="i-only-want-to-generateread-the-local-devicelink-identity"></a>

## How do I get the local identity or export a CSV?

Use `Get-WindowsDeviceLink` to retrieve the identity. Windows can create a
base identity if needed. Add `-OutputDirectory` to save a Windows-generated
CSV. Both operations leave tenant records unchanged.

```powershell
Get-WindowsDeviceLink -OutputDirectory 'C:\DeviceLink'
```

<a id="i-want-to-pre-associate-the-current-device-with-a-tenant"></a>
<a id="i-only-want-a-preassociation-not-association-completion"></a>

## How do I pre-associate a device?

In Direct mode, confirm the tenant and look for the
[`LocalOnly` state](#what-are-the-common-states). Choose **one** route below.
Expect a `preassociated` cloud record with local firmware at `2/4`.
Enrollment and app installation happen separately.

**Check the current state and create a missing record.** The initializer
stops after pre-association by default. It leaves an existing valid
association in place.

```powershell
Initialize-WindowsDeviceLink -Method DeviceCode -TenantId '<tenant-guid>' |
    Format-List *
```

**Register an identity explicitly.** Use this route if you have verified
that the target needs a new record and want to pass in a DeviceLink object.

```powershell
$deviceLink = Get-WindowsDeviceLink
$deviceLink | Register-WindowsDeviceLink -Method DeviceCode -TenantId '<tenant-guid>'
```

[Check online status](#what-state-is-the-device-in) in the same tenant.
For an optional `-DeviceName`, see [assigned device names](ASSIGNED-DEVICE-NAME-PLAN.md).
For centralized assignment, see [Direct and Backend modes](TENANT-ASSIGNMENT-MODES.md).

## Why does Intune show Associated but Not yet named?

`Associated` confirms the tenant link. **Assigned device name** is the name you
requested. **Enrolled device name** can still show `Not yet named` while the
device is waiting for enrollment. Windows receives the
[individual name](https://learn.microsoft.com/en-us/autopilot/device-preparation/device-association/overview#configure-unique-device-names-for-associated-devices)
during Windows Autopilot device preparation in OOBE.

1. In Intune, open **Devices → Enrollment → Device association → Devices**.
   Select the serial number and check **Assigned device name**.
2. If you need the name before user sign-in, check **Device preparation policy**.
   If it shows `Not assigned`, select the device in the list and choose
   **Assign device preparation policy** to target the intended policy directly.
   Without a direct assignment, [a policy assigned to the user](https://learn.microsoft.com/en-us/autopilot/device-preparation/tutorial/user-driven/entra-join-device-association)
   can apply when that user signs in.
3. In Windows OOBE, open Command Prompt with **Shift+F10** where available and
   run `hostname`. Compare the result with **Assigned device name**.

In the [Surface test](../TESTING.md#arm64-winpe-lab-and-oobe-naming), Intune
already showed `Associated` when the operator assigned a device preparation
policy **without a device name template**. During OOBE, `hostname` then
returned the updated **Assigned device name**.

## Which name does Windows use when a policy template is also set?

Windows used the **individual assigned name** in the [Surface Laptop 7 test](../TESTING.md#individual-name-and-policy-template-in-oobe).
Both the individual name and a different device preparation naming template
were configured before a clean installation. During OOBE, before sign-in,
`hostname` and both Windows computer name registry values matched the individual
name. The test stopped before enrollment.

## Why does OOBE still show the old name after a restart?

An assignment can change in Intune while Windows still uses an earlier name.
In the same test, restarting an installation already in OOBE left the old
name in place. A fresh OOBE after reinstallation picked up the new name.
This observation does not establish that a reinstall is necessary.

Check **Assigned device name** and the assigned **Device preparation policy**
in Intune. In the OOBE command prompt, compare the active hostname with the
`ActiveComputerName` and `ComputerName` values.

```cmd
hostname
reg query HKLM\SYSTEM\CurrentControlSet\Control\ComputerName /s /v ComputerName
```

**Refresh cloud** verifies the cloud assignment. It does not rename Windows
or the existing Intune managed device.

## Can I change the assigned name after association?

In 1.2.1 and later, select **Refresh cloud**, verify the tenant and
association, edit **Assigned device name** and select **Apply name**.
The change targets the next enrollment, even if the device is already enrolled.
The existing Intune managed-device name and Windows hostname stay unchanged.

The [standalone command](ASSIGNED-DEVICE-NAME-PLAN.md#associated-devices)
requires `-ExpectedAssociationState Associated` and `-SerialNumber` for associated
devices. In Backend mode, the [Function App](AZURE-BACKEND.md#individual-assigned-names)
must advertise both naming capabilities.

Version `1.2.0` can read an assignment after association. Its **Apply name**
button is limited to pre-associated records. In the [Surface test](../TESTING.md#assigned-name-after-association),
Intune saved the change while the device was **Associated** and **Not enrolled**.

## Can I remove an assigned device name?

Starting with 1.2.2, [clear a verified assignment](ASSIGNED-DEVICE-NAME-PLAN.md#clear-an-individual-assignment)
by erasing the name and confirming **Clear name**. For the standalone command,
supply `-DeviceName ''` and `-SerialNumber`. Backend mode also requires
`ClearAssignedDeviceName`. A blank registration field leaves the name alone.
The association and policy stay in place. A template may apply at the next
enrollment. Verify the actual name separately in OOBE.

<a id="i-already-have-a-preassociation-and-want-to-complete-the-local-association"></a>

## How do I complete an existing pre-association?

On supported Windows 11, verify the cloud record is `preassociated` and
the local identity is at `2/4`. Check readiness first.

```powershell
Test-WindowsDeviceLinkPreflight | Format-List *
```

Resolve blockers and review warnings. When ready, run the following command
and confirm the device.

```powershell
Complete-WindowsDeviceLinkAssociation | Format-List *
```

Windows performs discovery and calls `ConfigureDeviceLinkAsync`. Look for
`Result = AssociatedLocally`, `FirmwareVariablesPresent = 4/4` and
`JwtState = Valid`. Verify `associated` separately with an online lookup.
If the existing `4/4` state passes the token checks, the command returns
`AlreadyComplete` without configuring the device again.

<a id="i-want-to-go-from-a-clean-local-identity-to-associated-in-one-command"></a>

## Can I register and complete in one command?

Yes. On supported Windows 11, add `-Associate` to the initializer after
checking readiness and the target tenant.

```powershell
Initialize-WindowsDeviceLink -Method DeviceCode -TenantId '<tenant-guid>' -Associate |
    Format-List *
```

For `LocalOnly`, the initializer creates and verifies the pre-association
before requesting completion. For `Preassociated`, it starts with completion.
For `Associated`, it skips configuration. It blocks unexpected states and
leaves tenant moves to a separate workflow.

## Is deleting the Device Association record from Intune enough to offboard the device?

Check the device and the source tenant together. If the state is unknown
or conflicting, stop and investigate. For a [Backend move](#how-do-i-move-a-device-to-another-tenant),
keep the source record in place.

### Pre-associated

Yes. If the device is still at `2/4` with a verified `preassociated` record,
[remove the cloud record](#how-do-i-remove-only-the-cloud-record) and verify
its absence. No local reset is required for offboarding.

<a id="associated-1"></a>

### Associated device

No. The device retains tenant affinity in UEFI after cloud deletion.
Follow the [offboarding guide](OFFBOARDING.md) in this order.

1. End MDM enrollment to prevent re-association at the next check-in.
2. [Clear local DeviceLink state](#how-do-i-reset-only-the-local-identity) and verify `0/4`.
3. [Delete the source record](#how-do-i-remove-only-the-cloud-record) and verify its absence.

The GUI's **Remove both** action handles the cloud record first, then
resets firmware. Use the separate operations above when local verification
must precede cloud deletion. MDM enrollment and Entra device records require
their own administration.

<a id="i-want-to-remove-only-the-tenant-side-device-association"></a>

## How do I remove only the cloud record?

Check the source tenant, serial number and association ID. In Direct mode,
choose **one** identifier. Preview the deletion by serial number with
`-WhatIf`.

```powershell
Remove-WindowsDeviceLinkAssociation -SerialNumber '<serial-number>' `
    -Method DeviceCode -TenantId '<tenant-guid>' -WhatIf
```

If you already know the exact record, preview it by association ID instead.

```powershell
Remove-WindowsDeviceLinkAssociation -AssociationId '<association-id>' `
    -Method DeviceCode -TenantId '<tenant-guid>' -WhatIf
```

Only after checking the target, replace `-WhatIf` with `-Confirm` in the
chosen command. Verify removal with a fresh serial-number lookup in the same
tenant. Local firmware remains unchanged. See [cloud removal](REMOVE-ASSOCIATION.md).

<a id="i-want-to-removereset-only-the-local-devicelink-identity"></a>

## How do I reset only the local identity?

> [!WARNING]
> Reset deletes the current DeviceLink identity and any local association
> from UEFI. It leaves cloud records and MDM enrollment in place. Check
> the [offboarding order](OFFBOARDING.md) before proceeding.

Use an elevated session on the intended device. The CLI needs no access to
the former tenant. Preview the operation first.

```powershell
Reset-WindowsDeviceLinkFirmwareState -WhatIf
```

After reviewing the target, request the verified result and confirm the reset.

```powershell
Reset-WindowsDeviceLinkFirmwareState -PassThru
```

All four variables should report `Present = False` immediately after reset.
Stop if any remain. In controlled automation, `-Confirm:$false` suppresses
the prompt. Use it only after independently verifying the device.

In the GUI, open `Show-WindowsDeviceLink` and choose **Reset local**.
Direct `Interactive` and `DeviceCode` allow this without signing in,
including when `-Method` is omitted. The prompt defaults to **No**.
Backend requires a cloud check. See [GUI reset guidance](GUI.md#reset-local-state-without-signing-in).

## Does reset restore the previous DeviceLink identity after reboot?

No. Rebooting can leave the firmware at `0/4`. The next identity request,
such as `Get-WindowsDeviceLink`, can create a **new** `DeviceLinkId` and
`DeviceLinkCreationTimeUtc`. That brings the count back to `2/4`.

<a id="i-want-to-completely-start-over-with-device-association"></a>

## How do I start over with a fresh identity?

1. Record the current LinkId, serial number, tenant and association ID.
2. Follow the [offboarding steps for the current state](#is-deleting-the-device-association-record-from-intune-enough-to-offboard-the-device).
   Verify cloud removal. If you also need a fresh identity after removing a
   pre-association, reset the local identity separately. Verify `0/4` before
   requesting another identity.
3. Restart when appropriate. Run `Get-WindowsDeviceLink` and confirm the new
   LinkId differs from the original. Check for `2/4`.
4. [Pre-associate](#how-do-i-pre-associate-a-device) in the intended tenant.
   Complete during OOBE or [request completion in Windows 11](#how-do-i-complete-an-existing-pre-association).

<a id="i-want-to-move-a-device-to-another-tenant"></a>

## How do I move a device to another tenant?

End any existing MDM enrollment and verify both tenants. Choose the
[transfer workflow](OFFBOARDING.md#tenant-move) **before deleting anything**.

- **Direct** checks one tenant per operation. Offboard in the source tenant,
  verify cleanup, then sign in to the target tenant and pre-associate the
  intended identity. Check the target record.
- **Backend** needs the existing source record. Preview
  `Set-WindowsDeviceLinkTenant` with `-WhatIf` and an explicit target.
  A confirmed **Move** renews the local identity. The Function verifies
  and removes the source record, verifies removal and creates the target
  pre-association. Check the final lookup. If interrupted, repeat the
  lookup before deciding on another change.

Backend **New** also renews the identity. Same-tenant **Repair** uses
the current identity to replace a stale cloud record. See
[Backend reconciliation](AZURE-BACKEND.md#reconcile) for the conditions.

## My device is registered in classic Autopilot. Can Device Association still be used?

Yes. The same device can keep its classic Windows Autopilot (v1)
registration and use Device Association. Only one provisioning flow runs
during each OOBE deployment.

| State with an existing v1 registration | Next OOBE deployment |
| --- | --- |
| No Device Association | Classic Autopilot takes precedence. |
| Pre-associated and completed during OOBE, or already associated | Windows Autopilot device preparation takes precedence. |

### Do I need to delete the Autopilot v1 object before transitioning to device preparation?

**No, if you use Device Association.** Configure the device preparation policy
and assignments, then pre-associate the device with the intended tenant.
The change takes effect at the next OOBE deployment. The running Windows
installation stays as it is.

To use device preparation **without Device Association**, deregister the
classic Autopilot device first. A policy assignment alone leaves classic
Autopilot in control.

See Microsoft's [lifecycle guidance](https://learn.microsoft.com/en-us/autopilot/device-preparation/device-association/lifecycle-management#pre-associating-a-device-that-is-registered-for-windows-autopilot),
[deployment precedence](https://learn.microsoft.com/en-us/autopilot/device-preparation/compare#using-windows-autopilot-device-preparation-and-windows-autopilot-concurrently)
and the [Autopilot comparison](AUTOPILOT-V1-VS-DEVICE-PREPARATION.md#what-happens-if-a-device-is-already-registered-in-classic-windows-autopilot).

<a id="i-want-to-remove-the-classic-windows-autopilot-registration"></a>

## How do I remove a classic Windows Autopilot registration?

Use the supported Intune or Windows Autopilot deregistration workflow.
`Remove-WindowsDeviceLinkAssociation` deletes only a Device Association
record. All WindowsDeviceLink commands leave the classic registration intact.

## What does firmware 2/4 mean?

The expected base identity consists of `DeviceLinkId` and
`DeviceLinkCreationTimeUtc`. The two JWT variables are absent.
A tenant lookup distinguishes a local-only device from a pre-associated one.

## What does firmware 4/4 mean?

The two base variables are present alongside `DeviceLinkJwtCompressed`
and `DeviceLinkJwtLastWrite`. This is the expected local state
after completion. Check the token and the current cloud record to confirm
the association is healthy.

## Does WindowsDeviceLink validate the cryptographic JWT signature?

No. `Test-WindowsDeviceLinkAssociationJwt` checks token structure, time
claims and the LinkId when available. It keeps the raw token private.
The module reports `SignatureValidation = NotPerformed` because a supported
signing-key discovery method for this DeviceTag token is unavailable.

## What should I run before troubleshooting?

Collect the firmware state first so you can see it before any command
requests an identity. Then check support, readiness, local status and the
association token.

```powershell
Get-WindowsDeviceLinkFirmwareState | Format-List *
Test-WindowsDeviceLinkSupport | Format-List *
Test-WindowsDeviceLinkPreflight | Format-List *
Get-WindowsDeviceLinkStatus | Format-List *
Test-WindowsDeviceLinkAssociationJwt | Format-List *
```

For tenant-specific guidance, sign in to the intended tenant and ask for a
[repair plan](LIFECYCLE-REPAIR.md). The plan recommends next steps without
applying them.

```powershell
Get-WindowsDeviceLinkStatus -Online -Method DeviceCode -TenantId '<tenant-guid>' |
    Test-WindowsDeviceLinkHealth |
    Get-WindowsDeviceLinkRepairPlan |
    Format-List *
```

Review runtime, firmware and authentication errors before attempting
cleanup. Remove device identifiers, tenant details and credentials from
any output you share.

## How long do the common operations take?

These estimates come from physical tests on a Surface Laptop 3 running
full Windows and on AMD64 WinPE hardware. Allow extra time for sign-in,
Conditional Access, network latency, Graph responses and attestation.

| Operation | Observed time | What takes time |
| --- | --- | --- |
| Local inspection or refresh | 4–15 seconds | Runtime activation and firmware reads |
| Local reset | Under 1 second for reset, 4–17 seconds with GUI refresh | Verification and possible creation of a new identity |
| Pre-association | 40–65 seconds on full Windows | Sign-in, lookup, registration and verification |
| Completion from pre-association | 70–100 seconds for native completion, 1.5–2.5 minutes for the full GUI or initializer action | Discovery, attestation, configuration and verification |
| Remove cloud | A few seconds for deletion, 10–30 seconds with lookup and GUI verification | Authentication and record checks |
| Remove both | Tens of seconds after sign-in | Cloud checks and removal, local reset and refresh |

Two GUI pre-associations took about 43 and 64 seconds. Two completion runs
took 70.2 and 100 seconds, including 35.8–39.5 seconds inside
`ConfigureDeviceLinkAsync`. Use these measurements for planning. Actual
times can vary considerably, so avoid using them as timeouts.

## Why does association sometimes appear to take a while?

Windows has to discover, retrieve, attest and apply the association.
Since `0.5.1-preview1`, completion reports each phase and prints an elapsed
time message every 15 seconds while native configuration is running.

```text
Starting native DeviceLink configuration...
Waiting for Windows to retrieve, attest and apply the DeviceLink association... 15 seconds elapsed.
Native DeviceLink configuration completed in 28.0 seconds. Operation result: 1.
```

The elapsed time tells you the operation is still running. Windows supplies
no percentage estimate.

## Does completion retry automatically when something fails?

No. Completion calls `ConfigureDeviceLinkAsync` at most once. It leaves
firmware reset, cloud cleanup and reboot to the operator. If the result
is incomplete, inspect the firmware, token and tenant record before
trying again.

## Can I use `-WhatIf`?

Yes. Choose the preview for the operation you intend to run. The completion
example requires full Windows 11.

```powershell
Reset-WindowsDeviceLinkFirmwareState -WhatIf
Complete-WindowsDeviceLinkAssociation -WhatIf
Initialize-WindowsDeviceLink -Method DeviceCode -TenantId '<tenant-guid>' -Associate -WhatIf
```

A preview can still require sign-in, read cloud state or request a local
identity. Verify the proposed action, device and tenant before applying it.

## Which command changes which layer?

| Command | Local DeviceLink state | Tenant Device Association |
| --- | --- | --- |
| `Get-WindowsDeviceLinkFirmwareState` | Reads firmware only | Unchanged |
| `Get-WindowsDeviceLink` | Windows may create a base identity | Unchanged |
| `Register-WindowsDeviceLink` | Uses the supplied identity | Creates a pre-association |
| `Set-WindowsDeviceLinkTenant` | Backend New and Move renew the identity | Can create or retain a record. Backend can also move or repair it. |
| `Set-WindowsDeviceLinkDeviceName` | Unchanged | Updates the assigned name on a pre-association or [explicitly targeted associated record](#can-i-change-the-assigned-name-after-association). |
| `Complete-WindowsDeviceLinkAssociation` | Changes `2/4` to `4/4` on success | Expected to become `associated` |
| `Initialize-WindowsDeviceLink -Associate` | Can complete to `4/4` | Can create and complete a pre-association |
| `Remove-WindowsDeviceLinkAssociation` | Unchanged | Deletes the record |
| `Reset-WindowsDeviceLinkFirmwareState` | Removes the four known variables | Unchanged |

## Further reading

- [Command reference](COMMANDS.md) and [installation](INSTALLATION.md)
- [WinPE workflow](WINPE-WORKFLOW.md) and [native discovery research](DISCOVER-LINK-RESEARCH.md)
- [Firmware state](FIRMWARE-STATE.md), [cloud removal](REMOVE-ASSOCIATION.md) and [offboarding](OFFBOARDING.md)
- [Classic Autopilot and device preparation](AUTOPILOT-V1-VS-DEVICE-PREPARATION.md)
