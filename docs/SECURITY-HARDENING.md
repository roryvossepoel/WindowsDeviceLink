# Security and hardening guidance

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

[Configure Azure manually and deploy the versioned Function ZIP](AZURE-BACKEND.md#deployment-status).
The [Bicep and ARM templates](../infrastructure/function-app/README.md) are
experimental. The ZIP contains application code. The deploying organization
manages Azure resources, access controls and credentials.

## Responsibility boundary

| Area | Supplied Function | Deployment owner |
|---|---|---|
| Client access | Validates the application API key in each handler | Protect, distribute and rotate the key. Restrict network access. |
| Tenant routing | Checks tenant IDs against the configured list | Maintain the list, grant consent and review access in each tenant. |
| Graph authentication | Uses an app registration with a certificate or client secret | Protect and rotate the credential. Set up any Key Vault references. |
| Diagnostics | Uses request IDs and avoids logging complete DeviceLink payloads | Review log access, retention and redaction before sharing diagnostics. |

## Authentication hierarchy

### Single tenant

The supplied Function uses a configured app registration for Microsoft Graph.
In the reference deployment, the Function's managed identity accesses Key Vault.
Using a managed identity for same-tenant Graph access requires custom code.

### Multiple tenants

For a shared identity, use a [multitenant app registration](APP-REGISTRATION.md)
with a certificate and grant admin consent in each target tenant. The Function
requests an app-only token for the selected tenant. You can also configure
[separate tenant profiles](BACKEND-CONFIGURATION.md).

### Client secret

Use a client secret only when a certificate is impractical. Protect the value
in Key Vault and plan for rotation.

## Request protection

The supplied HTTP triggers use anonymous platform authentication. Each handler
checks `X-WindowsDeviceLink-Key` against `WINDOWSDEVICELINK_API_KEY`. This key
is required even though the generic [webhook schema](WEBHOOK-SCHEMA-v1.md)
allows receivers to use other protection.

Send the key over HTTPS and supply it at runtime. Keep it out of WinPE images,
source files, URLs and logs. Rotate it separately from Azure Functions platform
keys. The supplied backend accepts one configured application key at a time.
Coordinate changes with the service that distributes it to clients.

The tenant ID selects a destination. The Function enforces the allowed tenant
list and handles Graph authentication separately. Use the request ID for
correlation and keep secrets and identifying payloads out of diagnostics.

## Recommended network restriction

Allow API requests from the public egress IP addresses of trusted provisioning
networks and deny other sources. Apply equivalent controls to any service that
distributes bootstrap settings or credentials. Keep API authentication in place
even on restricted networks.

## Optional organization-specific hardening

Evaluate additional controls against your network design, threat model and
operational requirements.

- **Network access** can include private endpoints, disabled public access,
  subnet restrictions, virtual network integration and Key Vault network rules.
- **Ingress** can include API Management, a reverse proxy, a web application
  firewall or Entra authentication. Additional authentication can require
  coordinated changes to clients and the service.
- **Operations** can include centralized logging, SIEM forwarding, Defender
  for Cloud, certificate rotation policies, monitoring and alerts.

## Reference deployment policy

Review the experimental templates before use. Validation of clean deployment,
redeployment and secret preservation remains tracked in
[issue #43](https://github.com/roryvossepoel/WindowsDeviceLink/issues/43).
Use the manual route for supported deployments.

See [authentication security](AUTHENTICATION-SECURITY.md) for Direct and
Backend authentication, key handling and network restrictions. Bootstrap
services and key rotation remain the deploying organization's responsibility.
