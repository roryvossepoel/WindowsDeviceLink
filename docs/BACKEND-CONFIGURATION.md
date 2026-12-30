# Backend configuration

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

The Function App supports both the original application settings and the structured
`WINDOWSDEVICELINK_CONFIGURATION_JSON` setting. Existing deployments can keep their
tenant list, application ID, certificate/secret references and API key when updating
the Function code. A configuration migration is not required for assigned names.

When present, the non-secret JSON setting defines the allowed tenants and maps each
tenant to an authentication profile. The JSON never contains a certificate, client
secret, token, or private key. It is authoritative: empty or invalid JSON is an error
and does not cause a fallback to the original settings.

## Existing deployments

When `WINDOWSDEVICELINK_CONFIGURATION_JSON` is absent, the Function uses the existing
fixed setting names without renaming or writing application settings:

| Setting | Behavior |
| --- | --- |
| `WINDOWSDEVICELINK_ALLOWED_TENANTS` | Required allowed tenant IDs, separated by commas, semicolons or whitespace; duplicates are normalized. |
| `WINDOWSDEVICELINK_TENANT_NAMES_JSON` | Optional JSON object mapping tenant ID to friendly name. A missing name falls back to the tenant ID. The name map never adds an allowed tenant. |
| `WINDOWSDEVICELINK_CLIENT_ID` | Required application/client ID shared by these tenants. |
| `WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64` | Existing base64 PFX setting or resolved Key Vault reference; certificate authentication takes precedence when configured. |
| `WINDOWSDEVICELINK_CERTIFICATE_PASSWORD` | Existing optional PFX password setting. |
| `WINDOWSDEVICELINK_CLIENT_SECRET` | Existing secret setting used when no certificate is configured. |
| `WINDOWSDEVICELINK_DEFAULT_TENANT_ID` | Optional explicit default for requests omitting the target; it must belong to the allowlist. No default is inferred. |
| `WINDOWSDEVICELINK_API_KEY` | Existing client-to-Function authentication key. |

The original settings are normalized in memory into the same tenant/profile contract
as structured JSON. Tenant boundaries, certificate precedence, authorization and
name verification remain in effect. A malformed configured certificate does not
silently switch to secret authentication.

New JSON profiles still require credential setting names beginning with
`WINDOWSDEVICELINK_GRAPH_`. Compatibility uses only the fixed legacy credential names;
it does not permit arbitrary environment-variable names in a JSON profile.

## Module and Function version compatibility

A current module continues to use the existing API 1.0 catalog, lookup, registration,
reconcile and offboarding contracts on compatible older Function backends. The
`v0.10.1-preview1` four-capability backend is a regression baseline. An upgrade is
needed only for operations requiring a capability that the deployed backend lacks.

Assigned names require `AssignedDeviceName`. Without that capability, the GUI keeps
existing operations available and disables naming. An explicit CLI name request
fails before mutation instead of silently ignoring the name or replaying the
operation. Updating the Function code adds naming while retaining the settings above.

For [updates after association](ASSIGNED-DEVICE-NAME-PLAN.md#associated-devices),
modules from 1.2.1 onward also check for `AssociatedDeviceName` in the authenticated
catalog. Module 1.2.2 works with an existing 1.2.1 Function App. An older
Function with only `AssignedDeviceName` can still update pre-associated devices.
The [clear action in 1.2.2](ASSIGNED-DEVICE-NAME-PLAN.md#clear-an-individual-assignment)
also checks for `ClearAssignedDeviceName` before clearing. It adds no settings.

## Shared multitenant application

This is the simplest multitenant backend model. Every tenant uses the same application
and Key Vault-backed credential, while the backend requests a separate token in each
tenant:

```json
{
  "schemaVersion": 1,
  "mode": "Backend",
  "authenticationProfiles": {
    "shared-multitenant-app": {
      "method": "Certificate",
      "clientId": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
      "credentialSetting": "WINDOWSDEVICELINK_GRAPH_CREDENTIAL",
      "certificatePasswordSetting": "WINDOWSDEVICELINK_GRAPH_CERTIFICATE_PASSWORD"
    }
  },
  "tenants": [
    {
      "name": "Tenant Alpha",
      "tenantId": "11111111-1111-1111-1111-111111111111",
      "authenticationProfile": "shared-multitenant-app"
    },
    {
      "name": "Tenant Beta",
      "tenantId": "22222222-2222-2222-2222-222222222222",
      "authenticationProfile": "shared-multitenant-app"
    }
  ]
}
```

The `aaaaaaaa-...` value is an application (client) ID. The `11111111-...` and
`22222222-...` values are tenant IDs. Admin consent for the application permission is
still required in every listed tenant.

## Separate applications per tenant

Tenants can refer to different profiles. Each profile independently selects
`Certificate` or `ClientSecret`, its client ID, and the Function App setting containing
the Key Vault-resolved credential. This is useful when an organization cannot use one
multitenant application. See
[`backend-configuration-tenant-apps.example.json`](../examples/backend-configuration-tenant-apps.example.json).

For a Move, the backend resolves the source and target tenant separately. The source
credential is used for lookup and removal; the target credential is used for lookup,
creation, and verification.

## Credential settings

`credentialSetting` is an application-setting name, not a Key Vault URI or secret
value. For isolation from unrelated Function settings, credential and password setting
names must start with `WINDOWSDEVICELINK_GRAPH_`. Configure the setting as an Azure Key
Vault reference:

```text
WINDOWSDEVICELINK_GRAPH_CREDENTIAL
  = @Microsoft.KeyVault(SecretUri=https://<vault>.vault.azure.net/secrets/<credential>/)
```

For `Certificate`, the resolved value must be a base64-encoded PFX. An optional
`certificatePasswordSetting` can reference the PFX password. For `ClientSecret`, the
resolved credential setting contains the application secret. Certificate authentication
is preferred.

The reference deployment creates `WINDOWSDEVICELINK_GRAPH_CREDENTIAL` and the optional
`WINDOWSDEVICELINK_GRAPH_CERTIFICATE_PASSWORD`. Additional profiles can refer to extra
Key Vault-backed application settings created by the operator. The Function App's
managed identity needs only `secrets/get` access to the referenced values.

## Validation and API boundary

- `schemaVersion` must be integer `1` and `mode` must be `Backend`.
- Tenant IDs and client IDs must be non-empty GUIDs.
- Tenant IDs and names must be unique; every tenant must reference an existing profile.
- Authentication methods are exactly `Certificate` or `ClientSecret`.
- Unknown fields and unsafe application-setting names are rejected.
- `defaultTenantId`, when supplied, must reference a configured tenant.
- Empty or invalid configuration fails closed before a Graph mutation.
- The authenticated tenant catalog returns tenant names, IDs, and capabilities only.
  It never exposes profile names, client IDs, setting names, or credentials.

The existing `WINDOWSDEVICELINK_API_KEY` remains independent and protects calls from
the module or another client to the Function backend.
