# WindowsDeviceLink Azure Function receiver

This folder contains the WindowsDeviceLink PowerShell Azure Function backend. It is the project's only server-side backend.

The Function provides pre-association, fast multitenant lookup, safe New / Update / Move / Repair reconciliation, verified assigned device names, and cloud offboarding. Windows/WinPE clients do not need Microsoft Graph credentials.

The authenticated tenant-catalog response is also the compatibility handshake. Backend
API version `1.0` requires WindowsDeviceLink `0.10.0` or newer and advertises
`TenantCatalog`, `MultitenantLookup`, `Reconcile`, and `Offboarding` capabilities. The
Function package released with `1.1.0` additionally advertises optional `AssignedDeviceName` support. A client
requesting a name must verify that capability before a lifecycle mutation. The
1.2.1 Function also advertises `AssociatedDeviceName` for explicitly requested
name updates after association, including on enrolled devices. Clients fail closed
when the version or required capabilities do not match. The 1.2.2 Function package
adds `ClearAssignedDeviceName` for explicitly removing an individual assignment.

## Endpoint

Endpoints:

```text
POST /api/devicelink/preassociate
GET  /api/devicelink/lookup?serialNumber=<serial>
GET  /api/devicelink/tenants
POST /api/devicelink/reconcile
POST /api/devicelink/offboard
POST /api/devicelink/name
```

The module sends:

- `X-WindowsDeviceLink-Schema: 1`;
- `X-WindowsDeviceLink-RequestId: <guid>`;
- optional/expected `X-WindowsDeviceLink-Key`;
- the schema v1 JSON request body.

## Backend settings

The Function reads these application settings:

| Setting | Purpose |
|---|---|
| `WINDOWSDEVICELINK_API_KEY` | Shared API key expected in `X-WindowsDeviceLink-Key`. |
| `WINDOWSDEVICELINK_CONFIGURATION_JSON` | Optional structured tenant/authentication configuration. When present it is authoritative and must be valid; when absent the existing fixed settings are supported. |
| Profile-defined credential settings | Key Vault-backed settings containing a base64 PFX or client secret. Setting names are referenced from the backend JSON. |

Existing deployments can keep `WINDOWSDEVICELINK_ALLOWED_TENANTS`,
`WINDOWSDEVICELINK_TENANT_NAMES_JSON`, `WINDOWSDEVICELINK_CLIENT_ID`,
`WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64` and their existing API key. The Function
normalizes these settings in memory; no settings migration is required. Existing
optional certificate-password, client-secret and default-tenant settings are also
supported. See [configuration compatibility](../docs/BACKEND-CONFIGURATION.md#existing-deployments).

For Microsoft Graph authentication, each tenant references exactly one authentication
profile. A profile explicitly selects certificate or client-secret authentication;
certificate authentication is preferred. Multiple tenants can share one multitenant
application profile, or use separate profiles and credentials.

The Function's system-assigned Managed Identity is used for Key Vault access in the reference deployment; it is not the Graph identity used by the supplied multi-tenant Function code.

## Deployment package

The release workflow produces `WindowsDeviceLink-FunctionApp-<version>.zip`
and a SHA-256 sidecar from the exact release source. The ZIP contains `host.json` at
its root, all six handlers and the required shared files. It is deployed separately
from the PowerShell Gallery module. Existing valid application settings remain in
place; the original fixed setting names are supported.

Download the versioned Function ZIP and SHA-256 sidecar from the matching
[GitHub release](https://github.com/roryvossepoel/WindowsDeviceLink/releases).
During development, the successful Module CI run also provides a versioned package
artifact; extract its inner ZIP for deployment. See [deployment guidance](../docs/AZURE-BACKEND.md#deployment-status)
and [package construction](../docs/RELEASING.md#deployable-function-app-asset).

## Deployment scope

The supplied Function App and Deploy to Azure template are a reference deployment, not a complete production network/security architecture. Organizations can add Private Endpoints, access restrictions, API Management, VNet integration or other controls according to their own requirements without changing the webhook schema. See [../docs/SECURITY-HARDENING.md](../docs/SECURITY-HARDENING.md).

## Security behavior

The receiver:

- requires schema v1;
- requires the API key;
- validates the request/header correlation ID;
- rejects target tenants outside the explicit allow list;
- never logs the complete DeviceLink payload;
- keeps the Graph access token only in memory;
- returns normalized errors rather than raw Graph response bodies;
- returns HTTP 409 for an existing/conflicting Device Association.

## Graph permission

The multitenant backend application requires this Microsoft Graph **application** permission:

```text
DeviceManagementServiceConfig.ReadWrite.All
```

Admin consent must be granted in each target tenant.

See:

- [../docs/BACKEND-CONFIGURATION.md](../docs/BACKEND-CONFIGURATION.md)
- [../docs/AZURE-BACKEND.md](../docs/AZURE-BACKEND.md)
- [../docs/APP-REGISTRATION.md](../docs/APP-REGISTRATION.md)
- [../docs/MULTITENANT-CONSENT.md](../docs/MULTITENANT-CONSENT.md)
- [../docs/WEBHOOK-SCHEMA-v1.md](../docs/WEBHOOK-SCHEMA-v1.md)


## Multitenant lookup

The second HTTP function searches all allowed tenants for a Device Association by serial number:

```powershell
Invoke-RestMethod `
    -Method GET `
    -Uri 'https://<app>.azurewebsites.net/api/devicelink/lookup?serialNumber=ABC123' `
    -Headers @{ 'X-WindowsDeviceLink-Key' = $env:WINDOWSDEVICELINK_WEBHOOK_API_KEY }
```

It uses the Graph serial-number filter in each tenant, follows filtered result pages,
and validates exact serial matches locally. A successful zero-match response does not
trigger an unfiltered collection scan. Failed or incomplete searches remain errors.

See [../docs/MULTITENANT-LOOKUP.md](../docs/MULTITENANT-LOOKUP.md).

## Tenant catalog

`GET /api/devicelink/tenants` returns the allowed tenant IDs and their configured
friendly display names. It requires the same API key as the other endpoints. The
catalog never chooses a target tenant: UI and command-line callers must submit one
explicit target tenant ID to the mutation workflow. When a default tenant is configured,
the authenticated catalog also returns `defaultTenantId`. This allows named Webhook
registration to resolve its effective target before any mutation.


## Reconcile: New / Move / Update

The reconcile endpoint is intended for workflows that already perform a source lookup before submission, such as an imaging or provisioning form.

The supplied `sourceTenantId` is treated as expected state only. The backend performs its own fresh lookup across all allowed tenants before any mutation.

```text
not found anywhere     -> New
found in target        -> Update
found in another tenant + matching sourceTenantId -> Move
```

A Move uses internal DELETE/POST operations. Cloud offboarding is exposed separately as
an authenticated, schema-versioned POST workflow; raw Graph DELETE semantics are never
exposed to the client.

The endpoint fails closed when the source is ambiguous, a configured tenant cannot be searched, or the supplied source does not match current state.

See [../docs/RECONCILE-SCHEMA-v1.md](../docs/RECONCILE-SCHEMA-v1.md).

## Verified cloud offboarding

`POST /api/devicelink/offboard` performs a fresh lookup across every allowed tenant,
requires an unambiguous association, optionally verifies the caller's expected source
tenant, deletes exactly one proven association, and verifies that it is absent. A
transport-ambiguous DELETE is never retried blindly. Repeating the workflow after the
association is absent returns a successful no-change result.


## Assigned device names

Assigned device names are available in the Function package released with `1.1.0`.
Existing unnamed operations remain compatible with older supported backends.
`POST /api/devicelink/name` updates an eligible existing pre-association by default. It requires
schema v1 headers, the API key, and this body shape:

```json
{
  "schemaVersion": 1,
  "requestType": "DeviceLinkAssignedName",
  "requestId": "<request-id>",
  "targetTenantId": "<tenant-id>",
  "associationId": "<association-id>",
  "serialNumber": "<serial-number>",
  "deviceName": "EXAMPLE-PC-003"
}
```

To change the assigned name on an **associated** device, including one already
enrolled, use the [1.2.1 or later Function ZIP](#deployment-package). Verify both
`AssignedDeviceName` and `AssociatedDeviceName` in the authenticated tenant
catalog and add `"expectedAssociationState": "associated"`
to this standalone request. Omitting the field or specifying `"preassociated"`
keeps the previous behavior, including the managed-device link check.
Lookup reports `canUpdateAssociatedName` alongside the enrolled device ID,
name and enrollment date. A verified associated result includes
`nameUpdateResult.associationState` set to `associated` and
`nameUpdateResult.canUpdateAssociatedName` set to `true`. Only the assigned
name on `tenantAssociatedDevices` changes for the next enrollment. The Function
does not send a rename action to the enrolled device or verify the local hostname.

The receiver validates the allowed tenant, exact association, serial and
expected state. A fresh read immediately before the
single `displayName` PATCH rechecks eligibility. An exact read-back is required before
success is returned. A matching existing name is a verified no-op. Transport or
read-back failures produce an unverified outcome without a repeated PATCH.

### Clear the individual name in 1.2.2

Use the standalone `POST /api/devicelink/name` endpoint. Check the same naming
capabilities as for a replacement and additionally require `ClearAssignedDeviceName`.
Remove the `deviceName` key entirely and supply `"nameAction": "Clear"`. For example,
the following request checks the operator's last seen name on an associated device.

```json
{
  "schemaVersion": 1,
  "requestType": "DeviceLinkAssignedName",
  "requestId": "<request-id>",
  "targetTenantId": "<tenant-id>",
  "associationId": "<association-id>",
  "serialNumber": "<serial-number>",
  "expectedAssociationState": "associated",
  "nameAction": "Clear",
  "expectedAssignedDeviceName": "EXAMPLE-PC-003"
}
```

The optional `expectedAssignedDeviceName` must match the existing name exactly
before a write. If the assignment is already empty, the operation succeeds
without a write. An unknown or changed assignment blocks the write. The
Function sends only `{"displayName":""}` to the association in Microsoft Graph
beta. It verifies the result with a fresh GET that must explicitly return
`displayName` as an empty string or null. A missing property leaves the
outcome unverified. A verified result includes `nameUpdateResult.nameAction`
set to `Clear`, a known empty assignment and the verified association state.
The existing managed device, hostname and device preparation policy stay intact.
Any policy naming template may apply at a future enrollment.

### Naming during registration

Preassociate and reconcile requests accept the same optional **top-level** `deviceName`.
Their naming step still requires a pre-associated target. Both endpoints reject
`nameAction` and `expectedAssignedDeviceName` before making lifecycle changes.
The name is validated before any lifecycle mutation and applied after the target
association is verified. This includes New, same-tenant Update, Move and Repair.
The Graph import body remains unchanged. Requests without `deviceName` retain their
existing behavior; an omitted name never clears an existing assignment.

A successful lifecycle operation followed by a failed name update returns HTTP 200
with `success=false`, `associationSucceeded=true`, `nameUpdateSucceeded=false`,
`nameUpdateResult` and `retrySafe=false`. The association/Move remains intact. Inspect
and reconcile the name outcome rather than replaying registration or Move. Successful
combined operations report both `associationSucceeded` and `nameUpdateSucceeded`.

Lookup results expose `assignedDeviceName` and `assignedDeviceNameKnown` separately
from `managedDeviceName`. Missing or malformed assigned-name data remains unknown.
The literal-name input follows the module's conservative validation.
Expanding policy templates and renaming an enrolled device remain outside this
operation's scope.

The [1.2.2 Backend test](../TESTING.md#122-clear-an-assigned-name) verified
cancellation and confirmed clearing on a pre-associated device. A separate
read confirmed a known empty assignment on the same record.

The automated runtime suite executes these Function routes with simulated HTTP,
including the certificate and client-secret profiles. On 2026-12-10, runtime candidate
`76cb86e` passed a focused live app-authenticated check after redeployment: the Backend
GUI loaded the three-tenant catalog, **Apply name** returned a verified replacement
name, and a separate status read plus independent Intune device-details check
confirmed it. The existing pre-association and local state were preserved; the device
remained not enrolled. This completes the focused deployment/configuration and actual
app-identity name-write/read-back check for one selected tenant. Other named lifecycle
and Webhook routes retain automated coverage; no fresh OOBE, Move or Repair live pass
or live validation of both credential profile types is claimed. See
[the validation record](../TESTING.md#live-backend-naming-validation).
