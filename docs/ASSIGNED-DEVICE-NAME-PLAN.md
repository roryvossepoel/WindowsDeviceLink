# Assigned device name: experimental implementation plan

Tracking: [#84](https://github.com/roryvossepoel/WindowsDeviceLink/issues/84). Related: #33 (reconciliation) and #47 (policy assignment).

**Not a supported feature.** This branch does not change module exports, CLI parameters, GUI, backend schema, or production behavior. The API contract is not yet verified.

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

- [ ] Confirm portal save and persistence; record anonymized status and response details.
- [ ] Confirm normal GET returns the assigned name (including empty versus omitted versus null).
- [ ] Confirm update through the Graph SDK; verify exact persisted value or documented normalization.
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

Candidate public command shape, not available in the module yet:

```powershell
Set-WindowsDeviceLinkTenant -Method Interactive -DeviceName 'DEVICE-002'
```

Consider a separate `Set-WindowsDeviceLinkDeviceName` command for existing records after write and clear semantics are established. Do not expose speculative response properties or API endpoints until validated.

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
