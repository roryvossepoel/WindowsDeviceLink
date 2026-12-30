# Individual assigned device names across Direct and Backend routes

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

An assigned name is the computer name requested for Windows Autopilot device
preparation. Verify `AssignedDeviceNameKnown` and `AssignedDeviceName` after
the change. Check `ManagedDeviceName` separately after enrollment. See the
[OOBE naming FAQ](FAQ.md#why-does-intune-show-associated-but-not-yet-named) to check the
effective Windows hostname before sign-in. In the [Surface comparison](../TESTING.md#individual-name-and-policy-template-in-oobe),
Windows used the individual name during fresh OOBE with a different policy
template configured. The operator stopped before enrollment.

[Supported routes](#supported-routes) · [Dashboard steps](GUI.md#assign-a-device-name) · [Associated devices](#associated-devices) · [Live evidence](#live-evidence)

[Version 1.1.0](releases/1.1.0.md) introduced naming in Direct, Backend and
Webhook workflows. [1.1.2](releases/1.1.2.md) added dashboard prefill and
change detection. [1.2.0](releases/1.2.0.md) supports updates on pre-associated
devices. [Version 1.2.1](releases/1.2.1.md) added standalone updates after association. See
[issue #84](https://github.com/roryvossepoel/WindowsDeviceLink/issues/84)
and [PR #85](https://github.com/roryvossepoel/WindowsDeviceLink/pull/85)
for the implementation history.

Existing module operations remain available on compatible older API 1.0 backends.
Naming requires the `AssignedDeviceName` capability. Updating an associated
record also requires `AssociatedDeviceName`. Existing fixed application
settings work without a migration to JSON.
See [backend compatibility](BACKEND-CONFIGURATION.md#existing-deployments).

Registration and naming are separate operations. If a name update fails,
check the existing tenant record before retrying. The [import research](https://github.com/roryvossepoel/WindowsDeviceLink/issues/95)
found no documented way to guarantee both changes in one operation.

## Clear an individual assignment

Version **1.2.2** adds an explicit clear operation for
[issue #104](https://github.com/roryvossepoel/WindowsDeviceLink/issues/104).
Select the intended association and check its tenant, serial, ID, state and current
name. In the GUI, erase the verified name and confirm **Clear name**.
The equivalent standalone command requires an explicit empty string and
the serial number, even for a pre-association. Preview it first.

```powershell
Set-WindowsDeviceLinkDeviceName -Method Interactive -TenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -DeviceName '' -WhatIf
```

For an associated record, add `-ExpectedAssociationState Associated` to the
preview and the actual command. Remove `-WhatIf` only after verifying the
target. The command prompts by default. Omitted values, nulls and spaces
are rejected. Avoid converting nullable input to a string in a script.
Registration, Move and Repair cannot request a clear.

Backend mode additionally requires `ClearAssignedDeviceName`. Only the
[standalone name endpoint](../function-app/README.md#assigned-device-names)
accepts `"nameAction":"Clear"` with no `deviceName` key. Older versions can
still perform existing operations. Direct mode needs no Azure deployment.

The clear sends only `{"displayName":""}` to the Device Association. A fresh
read of the same record must confirm a present, empty or null `displayName`.
A known empty assignment returns `Changed=False` without a PATCH. An unknown
or changed original name blocks a write. If verification fails, refresh
before deciding whether any further action is necessary. A successful
clear keeps the policy, association, Windows hostname and managed-device
name intact. It does not predict the name at the next enrollment.

## Supported routes

| Entry point | Naming support |
| --- | --- |
| Direct CLI with Interactive or DeviceCode | Standalone update and optional `-DeviceName` on registration, tenant assignment and initialization |
| Direct GUI | **Apply name**, naming during **Pre-associate**, and verified naming before **Associate** |
| Backend standalone CLI | `Set-WindowsDeviceLinkDeviceName` with backend URI/key, target tenant, association and serial |
| Backend tenant assignment | Optional `-DeviceName` with target tenant ID or friendly name; New, reuse, Move and Repair |
| Backend initialization | Optional `-DeviceName`; requested local completion waits for verified naming |
| Backend GUI | The same name input, assigned/enrolled display and actions as Direct, using Function authentication |
| WindowsDeviceLink Webhook registration | Optional `-DeviceName` with the reference `/api/devicelink/preassociate` endpoint |
| Direct Function API | Optional `deviceName` on preassociate/reconcile and explicit `/api/devicelink/name` updates |

Backend authentication uses the configured certificate or client-secret profile.
The module does not add direct certificate/client-secret sign-in on the workstation.
Windows and WinPE keep their existing support boundaries; WinPE pre-associates and
leaves local completion to full Windows. The official CSV export format is unchanged.

The module keeps the existing import body unchanged. Naming is a separate guarded
`PATCH /beta/deviceManagement/tenantAssociatedDevices/{associationId}` whose body
contains only `displayName`, followed by an exact GET read-back check. The default
requires the expected tenant and association, `preassociated` state and no linked
managed-device ID. Backend requests must include the serial number. Direct verifies
the serial number when supplied. The module rechecks eligibility immediately before
the write.

Direct naming commands accept delegated `Interactive` and `DeviceCode` authentication.
Backend calls authenticate to the Function API, which acquires an application token
for the selected tenant. The live evidence below covers DeviceCode and the Backend
GUI name update using the deployment's configured application identity.

<a id="associated-devices-in-the-lab"></a>

## Associated devices

With 1.2.1 and later, **Apply name** and `Set-WindowsDeviceLinkDeviceName` work on an
`Associated` record, including a device already enrolled in Intune.
The action changes only the Autopilot **Assigned device name** for the
next enrollment. It leaves the
current Intune managed-device record and Windows hostname unchanged. Whether
Windows applies the requested name during the next OOBE depends on the
deployment and effective policy.

The standalone command requires `-ExpectedAssociationState Associated` and
`-SerialNumber` for this case. Omitting the state keeps the `Preassociated`
default and its managed-device link check. Registration, Move and Repair
continue to name only a verified pre-association.

Import the staged module manifest by path in a fresh session. Verify the loaded
module, then preview **one** route using identifiers from your test environment.

```powershell
# From the repository root after staging the module
Import-Module .\out\WindowsDeviceLink\WindowsDeviceLink.psd1
Get-Module WindowsDeviceLink | Select-Object Name,Version,Path
```

**Direct** uses the signed-in tenant and the specified tenant ID. For WAM on
Windows 11, use `Interactive`.

```powershell
Set-WindowsDeviceLinkDeviceName -Method Interactive -TenantId $tenantId `
    -AssociationId $associationId -SerialNumber $serialNumber `
    -ExpectedAssociationState Associated -DeviceName 'EXAMPLE-PC-007' -WhatIf
```

**Backend** requires a [compatible Function](#backend-cli-and-upgrade-compatibility).
Check for both `AssignedDeviceName` and `AssociatedDeviceName` in the catalog.

```powershell
$apiKey = Read-Host 'WindowsDeviceLink API key' -AsSecureString
$backendUri = 'https://<app>.azurewebsites.net/api/devicelink'
Get-WindowsDeviceLinkBackendTenant -BackendUri $backendUri -BackendApiKey $apiKey |
    Select-Object -ExpandProperty Capabilities -Unique
Set-WindowsDeviceLinkDeviceName -BackendUri $backendUri -BackendApiKey $apiKey `
    -TargetTenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber `
    -ExpectedAssociationState Associated -DeviceName 'EXAMPLE-PC-007' -WhatIf
```

For an intended write, verify the tenant, association ID, state and serial
number, then replace `-WhatIf` with `-Confirm`. Check the exact assigned name on
the same association with a fresh cloud lookup. On enrolled devices, also
compare the existing managed-device name and `hostname` with the original values.
Leave the association intact. No enrollment or lifecycle action is required.

An operator [changed the name in Intune and read it back](../TESTING.md#assigned-name-after-association)
on an unenrolled device with `1.2.0` using WAM. With `1.2.1-namelab1`, the
operator then [updated the same assignment through Interactive](../TESTING.md#interactive-name-update-on-windows-11-arm64).
Graph and Intune confirmed the new value. The device was already associated.
A separate [Windows 11 AMD64 test](../TESTING.md#interactive-name-update-on-a-pre-associated-device)
verified the initial assignment and an explicit Interactive update while the
device remained pre-associated. Neither Interactive test included a new enrollment.

<a id="use-version-120"></a>

## Pre-associated devices

The following examples also work with the [published 1.2.0 module](INSTALLATION.md).
Verify the imported version, path and command before making a change. Use a
canonical tenant GUID for an explicit `-TenantId`. Registration verifies it
against the authenticated tenant before writing.

```powershell
Import-Module WindowsDeviceLink
Get-Module WindowsDeviceLink | Select-Object Name,Version,Path
Get-Command Set-WindowsDeviceLinkDeviceName

# Inspect an existing test record using identifiers from your own environment.
Get-WindowsDeviceLinkAssociation -Method DeviceCode -TenantId $tenantId -AssociationId $associationId | Format-List

# Preview or update an eligible pre-associated record.
Set-WindowsDeviceLinkDeviceName -Method DeviceCode -TenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -DeviceName 'EXAMPLE-PC-003' -WhatIf
Set-WindowsDeviceLinkDeviceName -Method DeviceCode -TenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -DeviceName 'EXAMPLE-PC-003'

# Create or reuse the pre-association and verify the requested name.
Set-WindowsDeviceLinkTenant -Method DeviceCode -TenantId $tenantId -DeviceName 'EXAMPLE-PC-003'

# Explicit registration uses the existing import body, then a verified name update.
Get-WindowsDeviceLink | Register-WindowsDeviceLink -Method DeviceCode -TenantId $tenantId -DeviceName 'EXAMPLE-PC-003'
```

## Backend CLI and upgrade compatibility

For an associated device, use the [1.2.1 or later Function App ZIP](AZURE-BACKEND.md#deployment-status)
and verify that the authenticated catalog advertises both naming capabilities.
Updating the module alone does not upgrade the Function. Direct mode needs
no Function deployment.

Use Function App code with naming support before using names through Backend mode.
Its authenticated `/tenants` response advertises the `AssignedDeviceName` capability.
A named module operation checks that capability before registration, source removal
or local identity renewal. An older Function App produces an upgrade-required error;
it cannot silently ignore the requested name and be reported as a successful named
operation. Calls without a name remain supported on compatible API 1.0 backends;
incomplete or inconsistent lookup responses are rejected before registration.

```powershell
$apiKey = Read-Host 'WindowsDeviceLink API key' -AsSecureString
$backendUri = 'https://<app>.azurewebsites.net/api/devicelink'

# Register/reuse/move using an ID or a friendly target name.
Set-WindowsDeviceLinkTenant -BackendUri $backendUri -BackendApiKey $apiKey -TargetTenantId $tenantId -DeviceName 'EXAMPLE-PC-005'
Set-WindowsDeviceLinkTenant -BackendUri $backendUri -BackendApiKey $apiKey -TargetTenantName 'Tenant Alpha' -DeviceName 'EXAMPLE-PC-005' -WhatIf

# Change only the name on an eligible existing pre-association.
Set-WindowsDeviceLinkDeviceName -BackendUri $backendUri -BackendApiKey $apiKey -TargetTenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -DeviceName 'EXAMPLE-PC-006'

# Reference Function webhook registration; this API uses the existing string key parameter.
Get-WindowsDeviceLink | Register-WindowsDeviceLink -Method Webhook -WebhookUri "$backendUri/preassociate" -WebhookApiKey $env:WINDOWSDEVICELINK_API_KEY -TenantId $tenantId -DeviceName 'EXAMPLE-PC-005'
```

Named Webhook registration requires the reference WindowsDeviceLink endpoint so the
client can query its authenticated capability catalog first. If `TenantId` is omitted,
the configured `defaultTenantId` from that catalog is resolved and validated before
the request. Arbitrary custom webhooks keep their existing unnamed behavior; they
must implement the same capability and verified-result contract to support naming.

In the [GUI](GUI.md#assign-a-device-name), Direct mode requires sign-in; Backend mode
loads its catalog using the API credential. Let the cloud lookup finish before entering
a name. Blank registration input leaves the assignment unchanged. **Apply name** targets only an
eligible record in the selected tenant. For a Backend Move or Repair, the name applies
to the verified target pre-association after the existing lifecycle operation.

## Function API

Preassociate and reconcile accept an optional top-level `deviceName`. The standalone
name endpoint accepts an explicitly identified target:

```json
{
  "schemaVersion": 1,
  "requestType": "DeviceLinkAssignedName",
  "requestId": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
  "targetTenantId": "11111111-1111-1111-1111-111111111111",
  "associationId": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
  "serialNumber": "EXAMPLE-SERIAL",
  "deviceName": "EXAMPLE-PC-006"
}
```

Send this to `POST /api/devicelink/name` with the existing API key, schema `1` and
matching request-ID headers. The backend checks the tenant allow list, identity,
state and exact read-back. The example uses the default `preassociated` state.

The 1.2.1 Function accepts `"expectedAssociationState": "associated"` on
this standalone request. Require both `AssignedDeviceName` and
`AssociatedDeviceName` in the authenticated catalog. For this state, a verified
result must include `nameUpdateResult.associationState` equal to `associated`
and `nameUpdateResult.canUpdateAssociatedName` equal to `true`. Preassociate,
reconcile and Webhook registration keep their existing behavior.

For combined operations, `associationSucceeded=true` records a verified lifecycle
outcome. `nameUpdateSucceeded` and `nameUpdateResult` report naming separately.
A naming failure returns a structured HTTP 200 partial result with `success=false`
and `retrySafe=false`; HTTP 200 alone is not proof of success. Keep the created or
moved association and inspect it before another mutation. See the
[reconcile schema](RECONCILE-SCHEMA-v1.md#optional-device-name).

## Name validation and result handling

The client accepts 1–63 ASCII letters, digits and internal hyphens. It rejects
all-numeric names and leading or trailing hyphens. It does not truncate names
or substitute policy-template tokens.

The [Intune field test](../TESTING.md#intune-assigned-name-field) showed that
the portal accepted hyphens at either end and allowed the operator to clear
an assignment. WindowsDeviceLink keeps its stricter validation for replacement
names. The [portal request](../TESTING.md#122-clear-an-assigned-name) established
the payload for clearing an assignment.

Inspect `Success`, `Status`, `RetrySafe` and `AssignedDeviceName` on the standalone
result. A matching existing name is a verified no-op with `Changed=False`.
Missing or malformed assigned-name properties mean unknown state, not a cleared name.

For combined registration or assignment, inspect `NameUpdateResult` separately.
Registration can succeed while naming remains unverified. The module retains a
successfully created or moved association and reports the naming outcome without deleting
the record, resetting firmware or repeating registration. If an explicitly requested
name is not verified, initialization does not proceed to local association completion.

An ambiguous PATCH response or failed/mismatched read-back produces an unverified
result. Read the association again before deciding on another write. Do not retry
the whole registration to recover a name-only failure. Read requests may use the
existing transient-error retry logic; this is not permission to repeat a mutation.

## Live evidence

On 2026-12-30 the [clear tests](../TESTING.md#122-clear-an-assigned-name)
confirmed the portal request and verified clearing on a pre-associated device
in Direct and Backend mode. Cancelling in the Backend dashboard preserved
the original name. Confirming cleared the name and preserved the association.

The [earlier naming tests](../TESTING.md#assigned-device-name-source-candidate-validation)
cover setting and replacing a name.

| Test on 2026-12-10 | Recorded outcome |
| --- | --- |
| Portal save and delegated Graph PATCH/GET | Requested value persisted on a pre-associated record |
| Module Direct DeviceCode lookup and update | Verified result and independent portal confirmation |
| Direct GUI DeviceCode **Apply name** | Verified update, final assigned-name display and cleared input |
| Direct GUI **Pre-associate** with a name after confirmed cloud absence | Registration and requested name verified; final GUI and portal agreed |
| Windows name after OOBE | Operator reported success for the earlier tested route; not independently captured or repeated after the final re-registration |
| Backend redeployment and GUI startup | Corrected Function package loaded the authenticated three-tenant catalog and found the existing pre-associated record with a known assigned name |
| Backend GUI **Apply name** and separate status read | `Success=True`, `Changed=True`, `Status=Verified`, exact replacement name and `AssignedDeviceNameKnown=True`; subsequent lookup retained the same association ID, pre-association timestamp and state, with local state still `2/4` |
| Independent Intune check after Backend update | Portal confirmed the replacement assigned name; device remained not enrolled and its enrolled-device name was not yet named |

The Direct re-registration reused the previous association ID. A changed ID is not a test
criterion: absence had first been confirmed, and the subsequent record had a refreshed
pre-association timestamp and the requested name.

The Backend evidence is tied to runtime candidate
`76cb86e33c1c1add0afff351bb27d885181f68fd`. It closes the focused deployment,
configuration, catalog and app-authenticated name-write/read-back check for one selected
tenant. The initial catalog HTTP 500 is resolved. See the
[Backend validation record](../TESTING.md#live-backend-naming-validation) for evidence
and the distinction between live results and automated configuration compatibility.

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

The subsequent all-routes and backward-compatibility runtime candidate `76cb86e`
passed [Module CI #566](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48621597282).
This includes automated named Backend lifecycle/Webhook routes and certificate and
client-secret profiles; the focused live test does not claim each of those was run
against the service.

## Scope and validation limits

All supported naming entry routes are part of this source change. Backend/application
naming is no longer deferred to a separate feature. The focused live Backend name
update, separate read-back and portal check are complete; no repeated manual naming
test or full device lifecycle is required. The existing Direct DeviceCode evidence
remains applicable to its tested route. This run adds no fresh OOBE, Backend Move,
Repair or Webhook live claim.

The module verifies the assigned name in Graph. Windows applies naming policy
in OOBE. The module does not rename managed devices or set a name in the
initial import. Clearing requires the standalone name operation.
The 2026-12-10 tests did not cover Interactive sign-in or naming in ARM64 WinPE.
The separate [ARM64 WinPE lab](../TESTING.md#arm64-winpe-lab-and-oobe-naming)
used Direct mode with DeviceCode. Existing DeviceCode GUI responsiveness/log-copy
behavior during authentication is unchanged.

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
.\tests\manual\Test-AssignedDeviceNameContract.ps1 -TenantId $tenantId -AssociationId $associationId -ExpectedSerialNumber $serialNumber -DeviceName 'EXAMPLE-PC-002' -Apply -WhatIf
.\tests\manual\Test-AssignedDeviceNameContract.ps1 -TenantId $tenantId -AssociationId $associationId -ExpectedSerialNumber $serialNumber -DeviceName 'EXAMPLE-PC-002' -Apply
```

The probe checks tenant, association, serial and eligible state before one logical
PATCH and verifies read-back. It does not import, remove or reset devices. The Graph
SDK can apply its own transport retry policy. This probe is not a required repeat of
the completed module and GUI tests.
