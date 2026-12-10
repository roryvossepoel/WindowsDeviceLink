# Assigned device name: experimental implementation plan

Tracking: [#84](https://github.com/roryvossepoel/WindowsDeviceLink/issues/84). Related: #33 (reconciliation) and #47 (policy assignment).

**Draft implementation only; not released.** On 2026-12-10 a live delegated Graph PATCH of `displayName` on a pre-associated record succeeded, and a subsequent GET returned the requested value. The portal also saved the name. The Direct module implementation is now prepared; module runtime validation, Backend/application authentication, clearing, direct import naming and OOBE validation remain open.

## Current evidence

| Observation | Result |
| --- | --- |
| Portal name field and captured write | `PATCH /beta/deviceManagement/tenantAssociatedDevices/{associationId}` with `displayName` |
| GET on a fresh pre-association | Succeeded; `displayName` absent |
| Explicit `$select=displayName` | HTTP 400; property absent from OData type |
| PATCH `displayName`, both associated and pre-associated | HTTP 400 `UnknownError` |
| PATCH `managedDeviceName` | HTTP 400 `UnknownError` |
| Portal save on pre-associated device | Failed |

Root cause remains unknown. Do not equate `managedDeviceName` with the requested OOBE computer name. A visible portal field alone does not establish operational API support.

## Updated evidence (2026-12-10)

- Portal assigned-name save and GET persisted value confirmed.
- Graph PowerShell delegated PATCH of `displayName` and GET verification confirmed on an existing pre-associated record.
- This confirms the separate write-after-registration path; it does not prove that `displayName` is accepted at import, that clearing is supported, or that app-only authentication succeeds.

## Manual probe

The standalone [validation script](../tests/manual/Test-AssignedDeviceNameContract.ps1) requires Windows PowerShell 5.1 or later and an installed Microsoft.Graph.Authentication module. Run from the repository root in an isolated test session. Obtain tenant ID, association ID and serial number from your own disposable test registration. Do not publish those values or Graph tokens in issue comments.

```powershell
Import-Module Microsoft.Graph.Authentication
Connect-MgGraph -TenantId $tenantId -Scopes 'DeviceManagementServiceConfig.ReadWrite.All' -UseDeviceCode -ContextScope Process

# Read-only: reports both candidate fields and whether each is present.
.\tests\manual\Test-AssignedDeviceNameContract.ps1 -TenantId $tenantId -AssociationId $associationId -ExpectedSerialNumber $serialNumber

# Preview a proposed write without changing anything.
.\tests\manual\Test-AssignedDeviceNameContract.ps1 -TenantId $tenantId -AssociationId $associationId -ExpectedSerialNumber $serialNumber -DeviceName 'DEVICE-002' -Apply -WhatIf

# Explicit test write, with a confirmation prompt. Only use a disposable pre-associated record.
.\tests\manual\Test-AssignedDeviceNameContract.ps1 -TenantId $tenantId -AssociationId $associationId -ExpectedSerialNumber $serialNumber -DeviceName 'DEVICE-002' -Apply
```

The probe checks tenant, association ID and serial before writing; requires `preassociated` state and no managed device link; sends one logical PATCH; and checks read-back before reporting a verified name. It does not import, remove or reset devices. It does not establish the final naming restrictions, clear semantics or Graph import support. Its conservative input restrictions are only for test names. A failed or unverified write must not trigger blind retries. The Graph SDK may apply its own transport retry policy.

## Release gates

- [x] Confirm portal save and persistence for a nonempty name.
- [x] Confirm normal GET returns the assigned name when populated.
- [x] Confirm delegated update through the Graph SDK and exact persisted value.
- [ ] Verify empty versus omitted versus null and name clearing.
- [ ] Confirm supported import path and whether a second PATCH is needed.
- [ ] Verify change, clear and allowed characters/length, and the behavior with a policy naming template.
- [ ] Confirm delegated and application authentication and required permissions.
- [ ] Confirm name on Windows after OOBE on disposable test hardware.

## Proposed module integration (subject to verified service contract)

| Layer | Proposed work |
| --- | --- |
| Graph adapter | Single shared name-update helper for the SDK and native token routes; use confirmed endpoint and property only; verify post-state |
| Registration | Review `Private/Register-WindowsDeviceLinkCore.ps1` and `Private/Invoke-WindowsDeviceLinkGraphRegistration.ps1`; optional name input without changing default import body |
| Tenant orchestration | Review `Public/Set-WindowsDeviceLinkTenant.ps1` and its private core; keep tenant/identity reconciliation separate from naming |
| Read model | Review `Private/ConvertTo-WindowsDeviceLinkAssociationResult.ps1`; keep assigned and enrolled names distinct, handle omitted properties explicitly |
| GUI | Optional name input and separate assigned/enrolled name display; delegate writes to the public command layer |
| Backend | Review `function-app/shared/AssociationOperations.ps1` and reconcile/API contracts; authorized name-only operation with target tenant and verified identity |
| Tests | Extend Graph association, GUI and backend contract/runtime validation; cover backward compatibility and errors |

Direct public command shape in this draft branch:

```powershell
Set-WindowsDeviceLinkTenant -Method Interactive -DeviceName 'DEVICE-002'
```

A separate `Set-WindowsDeviceLinkDeviceName` command is implemented for verified pre-associated records. Clear and Backend writes remain deferred. The Direct name workflow uses the existing import body unchanged, then GET/PATCH/GET. The API is beta and must still be validated from the actual module.

## Try the Direct draft candidate

Import from the feature branch checkout, or use the staged package produced by CI after it passes. The manifest still carries the stable version until a separate release decision; verify the imported source path or candidate commit rather than assuming a Gallery update.

```powershell
Import-Module .\src\WindowsDeviceLink\WindowsDeviceLink.psd1 -Force
Get-Command Set-WindowsDeviceLinkDeviceName

# Inspect an existing test record.
Get-WindowsDeviceLinkAssociation -Method DeviceCode -TenantId $tenantId -AssociationId $associationId | Format-List

# Preview or update an existing pre-associated record; serial is optional but recommended.
Set-WindowsDeviceLinkDeviceName -Method DeviceCode -TenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -DeviceName 'DEVICE-003' -WhatIf
Set-WindowsDeviceLinkDeviceName -Method DeviceCode -TenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -DeviceName 'DEVICE-003'

# From a suitable physical Windows or AMD64 WinPE device, create or reuse the pre-association and verify the requested name.
Set-WindowsDeviceLinkTenant -Method DeviceCode -TenantId $tenantId -DeviceName 'DEVICE-003'

# Explicit registration uses the existing import body, then a verified name update.
Get-WindowsDeviceLink | Register-WindowsDeviceLink -Method DeviceCode -TenantId $tenantId -DeviceName 'DEVICE-003'
```

In the draft Direct GUI, the optional name field is enabled only with the selected authenticated tenant and eligible cloud state. Blank leaves the name unchanged. Use **Apply name** to update an existing pre-associated record without registration; for a missing registration, **Pre-associate** applies the supplied name after registration. The GUI separates assigned and enrolled names. The row is hidden in Backend mode until Backend support exists.

The current Direct implementation intentionally accepts a conservative literal-name subset: 1–63 ASCII letters, digits and internal hyphens, not exclusively numeric. This is a client safety boundary, not a claim about all individual-name values the service supports. No truncation or policy-template substitution occurs. Clear, app-only writes, post-association rename and atomic import naming are not enabled. Missing or malformed read properties are reported as unknown rather than interpreted as a cleared name.

Check `Success`, `Status`, `RetrySafe` and `AssignedDeviceName` on the standalone name result. For a combined registration or assignment, inspect `NameUpdateResult` separately: registration can be verified while naming is unverified. Do not retry an entire registration or move to recover a name-only failure. Read the association again first. If an explicitly requested name is not verified, the Direct initializer does not proceed to local association completion.

## Failure semantics and compatibility

- Omitted name: existing behavior unchanged; never implicitly clear or rename.
- Explicit same name: verified no-op if the read contract supports it.
- Missing read property: unknown capability/state, not proof of an empty assigned name.
- Successfully created association followed by failed name update: retain the association and return a clear partial result. Do not delete the new record, reset UEFI, or repeat registration.
- Tenant move followed by naming failure: retain verified move outcome, report naming failure separately; never infer that a move needs repeating.
- Ambiguous PATCH result or failed read-back: report unverified outcome. Require explicit reconciliation before another write.
- Clear: explicit separate intent only after verification; never infer from omitted arguments or empty default values.

## Offline regression scenarios

Use synthetic records and mock Graph calls. Cover wrong tenant/ID/serial, missing property, existing matching name, new or updated name, omitted input, explicit clear, HTTP 400/403/404/429/5xx, unexpected response, failed read-back, unchanged or mismatched name, registration succeeded but naming failed, and same-tenant update without any import, DELETE or firmware operation. Keep GUI/backend contracts aligned. Do not enable production behavior until release gates pass.
