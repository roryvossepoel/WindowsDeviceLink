# Individual assigned device names in Direct mode

Tracking: [issue #84](https://github.com/roryvossepoel/WindowsDeviceLink/issues/84).
Implementation: [PR #85](https://github.com/roryvossepoel/WindowsDeviceLink/pull/85).

**Implemented and validated in source candidates; not yet released.** The Direct
DeviceCode CLI and GUI workflows passed live tests on 2026-12-10. The manifest still
shows `1.0.0`; the published Gallery `1.0.0` package does not contain this feature.
Import the feature candidate explicitly until a new release is published.

An assigned name is the requested Windows computer name for Device Preparation.
`AssignedDeviceName` and `AssignedDeviceNameKnown` describe the cloud assignment.
`ManagedDeviceName` is the separately reported enrolled-device name. A verified
assignment alone does not prove that Windows has completed OOBE with that name.

## Supported workflow

| Operation | Behavior |
| --- | --- |
| Update an existing pre-associated record | `Set-WindowsDeviceLinkDeviceName` validates the target and updates the assigned name |
| Register with a requested name | Direct `Register-WindowsDeviceLink`, `Set-WindowsDeviceLinkTenant` and `Initialize-WindowsDeviceLink` accept optional `-DeviceName` |
| GUI update | **Apply name** updates an eligible existing pre-association |
| GUI registration | **Pre-associate** creates or reuses the association, then applies the supplied name |
| Read assigned and enrolled names | Direct association/status results and the GUI expose them separately |

The module keeps the existing import body unchanged. Naming is a separate guarded
`PATCH /beta/deviceManagement/tenantAssociatedDevices/{associationId}` whose body
contains only `displayName`, followed by an exact GET read-back check. Before writing,
it requires the expected tenant and association, an optional matching serial number,
`preassociated` state and no linked managed-device ID. It rechecks eligibility
immediately before the write.

Public naming commands accept delegated `Interactive` and `DeviceCode` authentication.
The live module evidence below covers DeviceCode. The module Interactive route has
automated coverage but no separate live name-update confirmation in this run.

## Use the source candidate

Import from the feature checkout or the staged package produced by successful CI.
The manifest version alone cannot distinguish this candidate from the published
package; verify the imported path and the presence of the new command.

```powershell
Import-Module .\src\WindowsDeviceLink\WindowsDeviceLink.psd1 -Force
Get-Command Set-WindowsDeviceLinkDeviceName

# Inspect an existing test record using identifiers from your own environment.
Get-WindowsDeviceLinkAssociation -Method DeviceCode -TenantId $tenantId -AssociationId $associationId | Format-List

# Preview or update an eligible pre-associated record.
Set-WindowsDeviceLinkDeviceName -Method DeviceCode -TenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -DeviceName 'DEVICE-003' -WhatIf
Set-WindowsDeviceLinkDeviceName -Method DeviceCode -TenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -DeviceName 'DEVICE-003'

# Create or reuse the pre-association and verify the requested name.
Set-WindowsDeviceLinkTenant -Method DeviceCode -TenantId $tenantId -DeviceName 'DEVICE-003'

# Explicit registration uses the existing import body, then a verified name update.
Get-WindowsDeviceLink | Register-WindowsDeviceLink -Method DeviceCode -TenantId $tenantId -DeviceName 'DEVICE-003'
```

In the [Direct GUI](GUI.md#assign-a-device-name-in-direct-mode), sign in and let the
cloud lookup finish before entering a name. Blank input leaves the assignment
unchanged; it does not clear an existing name. The assigned-name row is hidden in
Backend mode.

## Name validation and result handling

The client accepts a conservative literal-name subset: 1–63 ASCII letters, digits
and internal hyphens, with at least one letter or hyphen rather than an all-numeric
name. Leading and trailing hyphens are rejected. This is the module's validation
boundary, not a complete statement of service or Windows naming rules. The module
does not truncate names or substitute policy-template tokens.

Inspect `Success`, `Status`, `RetrySafe` and `AssignedDeviceName` on the standalone
result. A matching existing name is a verified no-op with `Changed=False`.
Missing or malformed assigned-name properties mean unknown state, not a cleared name.

For combined registration or assignment, inspect `NameUpdateResult` separately.
Registration can succeed while naming remains unverified. The module retains a
successfully created association and reports the naming outcome without deleting
the record, resetting firmware or repeating registration. If an explicitly requested
name is not verified, initialization does not proceed to local association completion.

An ambiguous PATCH response or failed/mismatched read-back produces an unverified
result. Read the association again before deciding on another write. Do not retry
the whole registration to recover a name-only failure. Read requests may use the
existing transient-error retry logic; this is not permission to repeat a mutation.

## Live evidence

The detailed record is in [TESTING.md](../TESTING.md#assigned-device-name-source-candidate-validation).

| Test on 2026-12-10 | Recorded outcome |
| --- | --- |
| Portal save and delegated Graph PATCH/GET | Requested value persisted on a pre-associated record |
| Module Direct DeviceCode lookup and update | Verified result and independent portal confirmation |
| GUI DeviceCode **Apply name** | Verified update, final assigned-name display and cleared input |
| GUI **Pre-associate** with a name after confirmed cloud absence | Registration and requested name verified; final GUI and portal agreed |
| Windows name after OOBE | Operator reported success for the earlier tested route; not independently captured or repeated after the final re-registration |

The re-registration reused the previous association ID. A changed ID is not a test
criterion: absence had first been confirmed, and the subsequent record had a refreshed
pre-association timestamp and the requested name.

Earlier checks on 2026-12-04 returned HTTP 400 for name writes and portal saving
failed. The successful 2026-12-10 observations supersede that failure for the tested
route. The reason for the earlier service behavior is not established.

## Automated coverage

[Module CI run #561](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48597709379)
passed on implementation head `141fed22fcad759954257b305919f05fbb147d03`.
The suites cover assigned-name validation, identity/state guards, no-op and WhatIf
behavior, mutation/read-back failures, registration/naming partial results, GUI
contracts, the standalone probe and existing module/backend regressions.
Later documentation-only changes retain this live evidence and run normal CI again.

## Scope and future work

The following are outside the implemented naming scope and do not block release of
the validated Direct workflow:

- Backend and application-authenticated naming.
- Empty/null name clearing and post-association device rename.
- Atomic naming in the initial import request.
- Policy naming-template precedence and broader service naming limits.
- Separate live module Interactive, ARM64 and WinPE naming coverage.

The broader issue remains open for those follow-ups. Existing DeviceCode GUI
responsiveness and log-copy behavior during authentication remain unchanged.

## Standalone contract probe

The [manual probe](../tests/manual/Test-AssignedDeviceNameContract.ps1) remains
available for focused service-contract investigation. It requires Windows PowerShell
5.1 or later and Microsoft.Graph.Authentication. Use identifiers from a disposable
test registration and keep them and all tokens out of public reports.

```powershell
Import-Module Microsoft.Graph.Authentication
Connect-MgGraph -TenantId $tenantId -Scopes 'DeviceManagementServiceConfig.ReadWrite.All' -UseDeviceCode -ContextScope Process

# Read-only inspection.
.\tests\manual\Test-AssignedDeviceNameContract.ps1 -TenantId $tenantId -AssociationId $associationId -ExpectedSerialNumber $serialNumber

# Preview a proposed write, then explicitly apply it with confirmation.
.\tests\manual\Test-AssignedDeviceNameContract.ps1 -TenantId $tenantId -AssociationId $associationId -ExpectedSerialNumber $serialNumber -DeviceName 'DEVICE-002' -Apply -WhatIf
.\tests\manual\Test-AssignedDeviceNameContract.ps1 -TenantId $tenantId -AssociationId $associationId -ExpectedSerialNumber $serialNumber -DeviceName 'DEVICE-002' -Apply
```

The probe checks tenant, association, serial and eligible state before one logical
PATCH and verifies read-back. It does not import, remove or reset devices. The Graph
SDK can apply its own transport retry policy. This probe is not a required repeat of
the completed module and GUI tests.
