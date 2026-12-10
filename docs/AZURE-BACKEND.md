# Azure Function backend

> [!IMPORTANT]
> The Azure template in this repository is **experimental infrastructure code**. Use the versioned Function App release ZIP with the documented manual Azure configuration. Network isolation, ingress restrictions, private endpoints, SIEM integration and other environment-specific hardening remain the deploying organization's responsibility. See [deployment status](#deployment-status) and [SECURITY-HARDENING.md](SECURITY-HARDENING.md).

WindowsDeviceLink uses the Azure Function App as its only server-side backend.

The Function keeps Microsoft Graph credentials off Windows/WinPE endpoints and provides a fast HTTP API for:

- pre-association;
- authenticated tenant-catalog discovery;
- multitenant lookup;
- New / Update / Move reconciliation;
- individual assigned device names through the same application identity;
- cloud offboarding;
- authoritative pre/post-state verification.

## Architecture

```text
Windows / WinPE
    |
    | HTTPS + X-WindowsDeviceLink-Key
    v
+---------------------------------------+
| Azure Function App                    |
|                                       |
| /api/devicelink/preassociate          |
| /api/devicelink/tenants               |
| /api/devicelink/lookup                |
| /api/devicelink/reconcile             |
| /api/devicelink/offboard              |
|                                       |
| validate schema/API key               |
| enforce tenant allow list             |
| obtain app-only Graph token           |
| lookup / mutate / verify              |
+---------------------------------------+
                    |
                    v
        Multitenant Entra application
                    |
                    | DeviceManagementServiceConfig.ReadWrite.All
                    | application permission
                    v
             Microsoft Graph
```

The previous Azure Automation/runbook reference backend was removed. The project intentionally maintains one backend implementation so lookup, registration, reconciliation, safety checks and deployment remain consistent.

## Endpoints

```text
POST /api/devicelink/preassociate
GET  /api/devicelink/tenants
GET  /api/devicelink/lookup?serialNumber=<serial>
POST /api/devicelink/reconcile
POST /api/devicelink/offboard
POST /api/devicelink/name
```

No standalone unauthenticated DELETE endpoint is exposed. Deletion is performed through the authenticated, schema-validated offboarding route or as an internal guarded step of a validated Move.

## Deployment status

The supported deployment route is to configure the required Azure resources and deploy the
supplied Function App package manually. This keeps the tested backend code available
without treating an unvalidated landing-zone template as a production installer.

The prepared release process supplies `WindowsDeviceLink-FunctionApp-<version>.zip`
and a SHA-256 sidecar as GitHub release assets. During release preparation, the same
versioned package is available from the successful Module CI run. Use the inner
versioned ZIP from that artifact: `host.json` must be at its root. The full-repository
source archive has a different layout and is not the deployment package.

For an existing Function App with the portal's **Publish files** option, open
**Deployment Center**, choose **Manual Deployment**, select **Publish files**, then
upload the versioned Function ZIP and save. Check the deployment log for completion.
Keep the existing valid application settings. A module update and a Function code
deployment are separate operations; existing unnamed module operations remain usable
with an older compatible backend. See [package construction](RELEASING.md#deployable-function-app-asset).

The Bicep and generated ARM files under `infrastructure/function-app` are retained as
experimental infrastructure code. They are not currently the recommended deployment
route. A reproducible Deploy to Azure experience, including clean deployment, safe
redeployment and secret preservation, is tracked in
[issue #43](https://github.com/roryvossepoel/WindowsDeviceLink/issues/43).

## Authentication

For a backend serving multiple Entra tenants, the preferred model is:

```text
multitenant Entra App Registration
+ certificate credential
+ admin consent in every target tenant
+ DeviceManagementServiceConfig.ReadWrite.All
```

A client secret is supported as a fallback.

The Function's system-assigned Managed Identity is used for Key Vault access in the reference deployment. The supplied Function code uses the configured App Registration for Microsoft Graph authentication.

See [APP-REGISTRATION.md](APP-REGISTRATION.md) and [MULTITENANT-CONSENT.md](MULTITENANT-CONSENT.md).

## Backend settings

The Function uses `WINDOWSDEVICELINK_API_KEY` for client-to-backend authentication.
It accepts the existing fixed tenant/client/certificate settings or an explicit
`WINDOWSDEVICELINK_CONFIGURATION_JSON` tenant/profile map. A code update does not
require a migration of existing settings. When structured JSON is present it is
authoritative and must be valid; credential values are referenced by app-setting
name. See [BACKEND-CONFIGURATION.md](BACKEND-CONFIGURATION.md).

## Function-backed initialization

For normal explicit tenant assignment from either Windows PE or OOBE/full Windows, use
the shared assignment command:

```powershell
$apiKey = Read-Host 'WindowsDeviceLink API key' -AsSecureString

Get-WindowsDeviceLinkBackendTenant `
    -BackendUri 'https://<app>.azurewebsites.net/api/devicelink' `
    -BackendApiKey $apiKey

Set-WindowsDeviceLinkTenant `
    -BackendUri 'https://<app>.azurewebsites.net/api/devicelink' `
    -BackendApiKey $apiKey `
    -TargetTenantName 'Tenant Alpha'
```

`Read-Host` is optional and only makes this example interactive. For unattended
scripts, supply `$apiKey` as a `SecureString` through your controlled
credential-delivery mechanism. For a private script with the key directly in code,
see the [GUI launcher example](GUI.md#launch-the-backend-gui-without-an-api-key-prompt);
the same key preparation works for the CLI commands above.

`Set-WindowsDeviceLinkTenant` resolves the friendly name against the authenticated
catalog, but uses the tenant GUID as its authoritative automation identifier. It
performs a complete lookup first and chooses New, no-op, or Move. A Move renews the
local DeviceLink identity before the backend removes the proven source record and
creates the target record. Mutations are not blindly retried.

The same assignment flow is exposed by **Pre-associate** and forms the first phase of **Associate** in `Show-WindowsDeviceLink`.

### Lower-level initialization

`Initialize-WindowsDeviceLink` can use the Function App for cloud-state orchestration while keeping native DeviceLink completion local to Windows.

Pre-association only:

```powershell
Initialize-WindowsDeviceLink `
    -BackendUri 'https://<app>.azurewebsites.net/api/devicelink' `
    -BackendApiKey $env:WINDOWSDEVICELINK_WEBHOOK_API_KEY `
    -TargetTenantId '<target-tenant-id>'
```

Association:

```powershell
Initialize-WindowsDeviceLink `
    -BackendUri 'https://<app>.azurewebsites.net/api/devicelink' `
    -BackendApiKey $env:WINDOWSDEVICELINK_WEBHOOK_API_KEY `
    -TargetTenantId '<target-tenant-id>' `
    -Associate
```

The backend path performs an authoritative all-tenant lookup first.

```text
not found anywhere
    -> pre-associate in TargetTenantId

found in TargetTenantId
    -> no cloud change

found in another tenant
    -> BLOCK
    -> explicit tenant-move workflow required
```

`Initialize-WindowsDeviceLink` deliberately does **not** perform an implicit Move. A cross-tenant move deletes tenant-side state and therefore remains an explicit operation.

With `-Associate`, once the requested target tenant is verified as pre-associated, WindowsDeviceLink invokes the existing guarded local `Complete-WindowsDeviceLinkAssociation` operation. The Function App is then queried again to verify the final tenant-side state.

`-BackendUri` is the API base URI ending in:

```text
/api/devicelink
```

WindowsDeviceLink derives the `tenants`, `lookup`, `preassociate`, `reconcile`, `name`,
and `offboard` routes from that base URI.

## Client pre-association

```powershell
Get-WindowsDeviceLink |
    Register-WindowsDeviceLink `
        -Method Webhook `
        -WebhookUri '<function-preassociate-uri>' `
        -WebhookApiKey $env:WINDOWSDEVICELINK_WEBHOOK_API_KEY `
        -TenantId '<target-tenant-id>'
```

The API key authenticates the caller to the Function. The tenant ID is routing context; neither replaces Microsoft Graph authentication performed by the backend.

## Individual assigned names

WindowsDeviceLink `1.1.0` supports optional `-DeviceName` in Backend tenant
assignment, initialization and the reference Webhook registration route. The GUI
provides the same name field and **Apply name** action in Backend mode. Standalone
updates use `Set-WindowsDeviceLinkDeviceName` with backend URI/key, target tenant,
association ID and serial number.

Deploy the matching Function App source before using these inputs. The tenant catalog
must advertise `AssignedDeviceName`; named module operations reject an older backend
before mutation. `defaultTenantId` in the authenticated catalog preserves named Webhook
registration that uses a configured default tenant. Existing unnamed requests remain
compatible with the previous contract.

The Function verifies the requested name separately after registration or Move.
An unverified name does not delete the created association or repeat the lifecycle.
Clients inspect the structured success/name result before local completion. See the
[assigned-name guide](ASSIGNED-DEVICE-NAME-PLAN.md) for all routes and examples.

CI produces a separate `WindowsDeviceLink-FunctionApp-candidate-...` artifact from the
validated `function-app` directory. Its root contains `host.json`; preserve the function
folders and `shared` helpers when deploying. Updating the Gallery module alone does
not update an already deployed Function App. Keep the existing app settings and
credential references when deploying the matching code package.

The current module retains existing operations on compatible older API 1.0 backends.
Only naming requires the new capability. The updated Function accepts the original
settings without `WINDOWSDEVICELINK_CONFIGURATION_JSON`; see
[existing-deployment compatibility](BACKEND-CONFIGURATION.md#existing-deployments).

The naming capability is covered by automated Function runtime and module tests.
On 2026-12-10, runtime candidate `76cb86e` also passed a focused live check using the
deployed app identity: redeployment and Backend GUI startup loaded the three-tenant
catalog, **Apply name** returned a verified replacement name, and a separate status
read and independent Intune device-details check confirmed it. The pre-association
and local state were preserved; the device remained not enrolled. This completes the
focused deployment/configuration and Graph name-write/read-back check. Other named
lifecycle/Webhook routes retain automated coverage; no fresh Backend OOBE, Move or
Repair run is claimed. See [the live validation record](../TESTING.md#live-backend-naming-validation).

## Multitenant lookup

The lookup endpoint searches all allowed tenants and returns normalized tenant-side state without returning the DeviceLink payload.

See [MULTITENANT-LOOKUP.md](MULTITENANT-LOOKUP.md).

## Reconcile

The reconcile endpoint derives the required operation from fresh cloud state:

```text
not found anywhere                         -> New
found in requested target                  -> Update / no-op
found in another tenant + matching source  -> Move
```

The caller supplies facts such as expected source tenant, target tenant and current DeviceLink identity. The caller does **not** submit a New/Move/Update decision.

See [RECONCILE-SCHEMA-v1.md](RECONCILE-SCHEMA-v1.md).

## Safety model

The Function backend:

- requires an explicit tenant allow list;
- fails closed when a configured tenant cannot be searched;
- rejects ambiguous duplicate state;
- verifies an expected source tenant before Move;
- re-reads source state immediately before deletion;
- does not blindly retry POST/DELETE/PATCH after an ambiguous transport failure;
- verifies source removal before target creation;
- verifies target creation afterwards;
- never resets local DeviceLink firmware;
- never logs the complete DeviceLink payload.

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

