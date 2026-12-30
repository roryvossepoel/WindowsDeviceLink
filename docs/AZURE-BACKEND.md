# Azure Function backend

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

> [!IMPORTANT]
> The Azure template in this repository is **experimental infrastructure code**. Use the versioned Function App release ZIP with the documented manual Azure configuration. Network isolation, ingress restrictions, private endpoints, SIEM integration and other environment-specific hardening remain the deploying organization's responsibility. See [deployment status](#deployment-status) and [SECURITY-HARDENING.md](SECURITY-HARDENING.md).

Use the Azure Function App for centralized tenant lookup, controlled moves and
unattended pre-association. It keeps Microsoft Graph credentials off Windows
and Windows PE devices. The Function replaces the former Azure Automation
runbook and is the project's only server-side backend.

## Architecture

| Component | Responsibility |
|---|---|
| Windows 11 or AMD64 Windows PE | Obtain the local DeviceLink identity and call the Function over HTTPS using `X-WindowsDeviceLink-Key`. Windows 11 also supports local completion. |
| [Function App](../function-app/README.md) | Validate the key, check the tenant list, select an app credential, query Graph and verify changes. |
| Microsoft Entra application | Obtain app-only access to Graph in each consenting tenant using `DeviceManagementServiceConfig.ReadWrite.All`. |

## Endpoints

All six handlers require the application key. Use a base URI ending in
`/api/devicelink` for `-BackendUri`. The module appends the relevant route.

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/devicelink/tenants` | Read allowed tenants and supported capabilities. |
| `GET` | `/api/devicelink/lookup?serialNumber=<serial>` | Look up a serial number across the configured tenants. |
| `POST` | `/api/devicelink/preassociate` | Register a device in the selected tenant. |
| `POST` | `/api/devicelink/reconcile` | Verify current state and reconcile the requested assignment. |
| `POST` | `/api/devicelink/offboard` | Remove and verify the source association. |
| `POST` | `/api/devicelink/name` | Set or explicitly clear an individual assigned name and verify the result. |

The Function exposes no standalone DELETE endpoint. It removes records through
authenticated offboarding or as a verified step in a Move or Repair.

## Deployment status

Configure Azure manually and deploy the versioned Function ZIP. Download
`WindowsDeviceLink-FunctionApp-<version>.zip` and its SHA-256 sidecar from the
[matching release](https://github.com/roryvossepoel/WindowsDeviceLink/releases).

When testing a candidate, download `WindowsDeviceLink-FunctionApp-package-<sha>`
from the successful Module CI run. Extract the **inner versioned ZIP** for
deployment. Check that `host.json` is at its root. Avoid uploading the
repository source archive or the raw `WindowsDeviceLink-FunctionApp-candidate-<sha>`
artifact in place of the deployment ZIP.

For an existing Function App with the portal's **Publish files** option, open
**Deployment Center**, choose **Manual Deployment**, select **Publish files**, then
upload the versioned Function ZIP and save. Check the deployment log for completion.
Keep the existing valid application settings. A module update and a Function code
deployment are separate operations. Existing unnamed module operations remain usable
with an older compatible backend. See [package construction](RELEASING.md#deployable-function-app-asset).

After deployment, check the authenticated tenant catalog. For Backend
clearing, look for `AssignedDeviceName` and `ClearAssignedDeviceName`.
An associated record also requires `AssociatedDeviceName`.
The capabilities indicate supported operations. The catalog fields
`apiVersion` and `minimumModuleVersion` describe compatibility. To identify
the exact build, retain the deployed ZIP checksum and its deployment record.
See the [live cancellation and clear tests](../TESTING.md#122-clear-an-assigned-name).

The Bicep and generated ARM files under `infrastructure/function-app` are retained as
experimental infrastructure code. They are not currently the recommended deployment
route. A reproducible Deploy to Azure experience, including clean deployment, safe
redeployment and secret preservation, is tracked in
[issue #43](https://github.com/roryvossepoel/WindowsDeviceLink/issues/43).

## Authentication

For a shared identity, use a multitenant Entra app registration with a
certificate and the `DeviceManagementServiceConfig.ReadWrite.All` application
permission. Grant admin consent in each target tenant. A client secret is
supported as a fallback.

The Function uses its configured app registration for Graph. In the reference
deployment, its system-assigned managed identity provides Key Vault access.

See [APP-REGISTRATION.md](APP-REGISTRATION.md) and [MULTITENANT-CONSENT.md](MULTITENANT-CONSENT.md).

## Backend settings

The Function uses `WINDOWSDEVICELINK_API_KEY` for client-to-backend authentication.
It accepts the existing fixed tenant/client/certificate settings or an explicit
`WINDOWSDEVICELINK_CONFIGURATION_JSON` tenant/profile map. A code update does not
require a migration of existing settings. When structured JSON is present it is
authoritative and must be valid. Profiles reference credentials by app setting
name. See [BACKEND-CONFIGURATION.md](BACKEND-CONFIGURATION.md).

## Function-backed initialization

Use `Set-WindowsDeviceLinkTenant` in Windows PE or the intended Windows 11
servicing context. First check the tenant catalog and preview the assignment.
The preview reads device and cloud state.

```powershell
$apiKey = Read-Host 'WindowsDeviceLink API key' -AsSecureString

Get-WindowsDeviceLinkBackendTenant `
    -BackendUri 'https://<app>.azurewebsites.net/api/devicelink' `
    -BackendApiKey $apiKey

Set-WindowsDeviceLinkTenant `
    -BackendUri 'https://<app>.azurewebsites.net/api/devicelink' `
    -BackendApiKey $apiKey `
    -TargetTenantName 'Tenant Alpha' `
    -WhatIf
```

Review the device, target tenant and proposed action. To apply the assignment,
run the same command without `-WhatIf` and confirm the prompt. The command
resolves the friendly name to a unique tenant ID. Use `-TargetTenantId` for a
specific GUID.

> [!IMPORTANT]
> For `Set-WindowsDeviceLinkTenant` in Backend mode, both **New** and
> **Move** renew the local DeviceLink identity. A Move also removes the
> verified source record before creating the target record. If reconciliation fails after renewal, perform a fresh
> lookup before another change. Do not reset again or blindly retry.

For unattended scripts, obtain `$apiKey` as a `SecureString` from your
protected credential source at runtime. Keep the key out of scripts,
logs and WinPE images. See the [GUI launcher example](GUI.md#launch-the-backend-gui-without-an-api-key-prompt)
for the corresponding GUI parameters.

The same assignment flow is exposed by **Pre-associate** and forms the first phase of **Associate** in `Show-WindowsDeviceLink`.

### Lower-level initialization

`Initialize-WindowsDeviceLink` can use the Function App for cloud-state orchestration while keeping native DeviceLink completion local to Windows.

The initializer takes the API key as a string. Both examples assume a
protected launcher has supplied `WINDOWSDEVICELINK_WEBHOOK_API_KEY` for
this process. Replace the target placeholder with its tenant GUID.
Choose one example.

**Pre-association only**

```powershell
Initialize-WindowsDeviceLink `
    -BackendUri 'https://<app>.azurewebsites.net/api/devicelink' `
    -BackendApiKey $env:WINDOWSDEVICELINK_WEBHOOK_API_KEY `
    -TargetTenantId '<target-tenant-id>'
```

**Pre-association and local completion on supported Windows 11**

```powershell
Initialize-WindowsDeviceLink `
    -BackendUri 'https://<app>.azurewebsites.net/api/devicelink' `
    -BackendApiKey $env:WINDOWSDEVICELINK_WEBHOOK_API_KEY `
    -TargetTenantId '<target-tenant-id>' `
    -Associate
```

The initializer checks all configured tenants. It can pre-associate a
validated `LocalOnly` device and preserves an existing association in the
target tenant. A record in another tenant blocks initialization. It never performs an
implicit Move.

With `-Associate`, the initializer first verifies pre-association in the
target tenant. It then invokes `Complete-WindowsDeviceLinkAssociation` locally
and checks the resulting cloud state through the Function. In Windows PE,
stop after pre-association.

## Client pre-association

For `Register-WindowsDeviceLink -Method Webhook`, supply the full
`/api/devicelink/preassociate` URL and the runtime key as a string.

```powershell
Get-WindowsDeviceLink |
    Register-WindowsDeviceLink `
        -Method Webhook `
        -WebhookUri '<function-preassociate-uri>' `
        -WebhookApiKey $env:WINDOWSDEVICELINK_WEBHOOK_API_KEY `
        -TenantId '<target-tenant-id>'
```

The API key authenticates the caller to the Function. The tenant ID selects the destination. The Function authenticates to Microsoft Graph separately.

## Individual assigned names

WindowsDeviceLink `1.1.0` introduced optional `-DeviceName` in Backend tenant
assignment, initialization and the reference Webhook registration route. The GUI
provides the same name field and **Apply name** action in Backend mode. Standalone
updates use `Set-WindowsDeviceLinkDeviceName` with backend URI/key, target tenant,
association ID and serial number.

Check the tenant catalog for `AssignedDeviceName` before requesting a name.
If the capability is missing, update the Function code. Named operations
stop before changing state on an incompatible backend. A configured
`defaultTenantId` lets a named Webhook registration use the default tenant.

Version 1.2.1 introduced standalone [updates after association](ASSIGNED-DEVICE-NAME-PLAN.md#associated-devices),
including on enrolled devices. The 1.2.2 dashboard works with the existing
1.2.1 Function App. In Backend mode, verify both `AssignedDeviceName` and
`AssociatedDeviceName` in the authenticated catalog. If either is missing,
the module stops before sending the associated name request.

Use `-ExpectedAssociationState Associated` and `-SerialNumber` for this update.
The Function writes only the Device Association `displayName` for the next
enrollment. The current Intune managed-device name and Windows hostname remain
unchanged. Direct mode needs no Azure deployment.

The [clear action in 1.2.2](ASSIGNED-DEVICE-NAME-PLAN.md#clear-an-individual-assignment)
requires the additional `ClearAssignedDeviceName` capability only for clearing
an assignment through the backend. Use the 1.2.2 Function package to add this capability.

The Function verifies the requested name separately after registration or Move.
An unverified name does not delete the created association or repeat the lifecycle.
Clients inspect the structured success/name result before local completion. See the
[assigned-name guide](ASSIGNED-DEVICE-NAME-PLAN.md) for all routes and examples.

Updating the Gallery module does not update the deployed Function. Existing
unnamed operations remain available on compatible older API 1.0 backends.
Keep valid settings and credential references when deploying new code.
The Function accepts the original settings without
`WINDOWSDEVICELINK_CONFIGURATION_JSON`. See
[existing-deployment compatibility](BACKEND-CONFIGURATION.md#existing-deployments).

The naming capability is covered by automated Function runtime and module tests.
On 2026-12-10, runtime candidate `76cb86e` also passed a focused live check using the
deployed app identity. Redeployment and Backend GUI startup loaded the three-tenant
catalog, **Apply name** returned a verified replacement name, and a separate status
read and independent Intune device-details check confirmed it. The pre-association
and local state were preserved. The device remained unenrolled. This completes the
focused deployment/configuration and Graph name-write/read-back check. Other named
lifecycle/Webhook routes retain automated coverage. This check did not include
a new Backend OOBE, Move or Repair run. See [the live validation record](../TESTING.md#live-backend-naming-validation).

## Multitenant lookup

The lookup endpoint searches all allowed tenants and returns normalized tenant-side state without returning the DeviceLink payload.

See [MULTITENANT-LOOKUP.md](MULTITENANT-LOOKUP.md).

## Reconcile

The caller supplies the target, device identity and any expected source
tenant. The Function checks the current cloud state before choosing an action.

| Verified state | Result |
|---|---|
| No record in any configured tenant and no expected source | **New** creates a target record. |
| Record in the target tenant | **Update** keeps the existing association and can apply a requested name. |
| Record in the target tenant with explicit repair requested | **Repair** replaces the existing record in the same tenant. |
| Record in a different tenant matching the expected source | **Move** removes the source record and creates the target record. |
| Incomplete lookup, ambiguous matches or conflicting source | Stop before changing any cloud record. |

The module offers same-tenant repair through `-RepairExistingAssociation`
on `Set-WindowsDeviceLinkTenant`. For this repair the module requires local
firmware state `2/4` and an `associated` cloud record in the selected tenant.
It keeps the current local identity. This is separate from the
[read-only repair plan](LIFECYCLE-REPAIR.md).

See [RECONCILE-SCHEMA-v1.md](RECONCILE-SCHEMA-v1.md).

## Safety model

The Function checks the tenant allowlist, stops on incomplete searches and
rejects ambiguous matches. Before a Move or Repair, it rechecks the exact
source record. It verifies removal before creating a replacement and
verifies the resulting record.

The backend never resets local firmware or logs the complete DeviceLink
payload. After an uncertain POST, DELETE or PATCH result, check the current
state before another write. The backend does not blindly repeat the request.

## Hardening

The experimental infrastructure template is a reference baseline only. Depending on
the environment, organizations can add controls such as Private Endpoints, access
restrictions, API Management, VNet integration, WAF/reverse proxy controls and SIEM
forwarding without changing the WindowsDeviceLink request contract.

See [SECURITY-HARDENING.md](SECURITY-HARDENING.md).

## Deployment hardening

Restrict API access to trusted provisioning-network egress IP addresses and deny other
sources. Supply API keys at runtime, never in WinPE images. Protect any credential
distribution endpoint too. Key rotation and bootstrap infrastructure remain the
organization's responsibility. See [security recommendations](AUTHENTICATION-SECURITY.md).
