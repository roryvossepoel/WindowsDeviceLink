# Multitenant backend app registration

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

Use this guide for app-only Microsoft Graph access from the Azure Function.
For operator sign-in on a device, see [Direct authentication](ONLINE-METHODS.md#authentication-routes).

## Recommended application design

To share one app across tenants, register it in the backend's home tenant.
For **Supported account types**, choose **Accounts in any organizational
directory** (multitenant). Record the application (client) ID and home
tenant ID. The client ID identifies the app. It grants no access by itself.

The backend also supports a [separate application profile per tenant](BACKEND-CONFIGURATION.md).

## Microsoft Graph permission

Add `DeviceManagementServiceConfig.ReadWrite.All` under **Microsoft Graph** →
**Application permissions**. An administrator must grant consent in each
target tenant. Direct mode uses delegated permissions and a signed-in operator.

## Credential

Prefer a certificate for Graph authentication. [Deploying the Function ZIP](AZURE-BACKEND.md#deployment-status)
updates code only. Configure the credentials and Key Vault references separately.
Keep private keys, passwords and client secrets out of the repository, configuration
JSON and client devices.

### Preferred for App Registration: certificate

Use a certificate with an RSA private key controlled by the backend operator.
In **App registrations**, select the backend app and upload the public certificate
under **Certificates & secrets** → **Certificates**.

Store the base64-encoded PFX in Key Vault and configure the corresponding
Function App setting as a Key Vault reference. If the PFX has a password,
use a separate protected setting for it. The Function needs access to resolve
these references. Never commit the private key to GitHub.

### Fallback: client secret

If a certificate is impractical, configure a client secret through a Key Vault
reference. Protect the plaintext value at creation and plan for rotation.
With the original fixed settings, a configured certificate takes precedence.
A certificate error stops authentication even if a secret is also present.

## Why the app is multitenant

1. An administrator [grants consent](MULTITENANT-CONSENT.md) in each target tenant.
2. Entra represents the shared application in that tenant as an enterprise application (service principal).
3. The Function checks the requested tenant against its configured tenant list and requests a token for that tenant using the shared app credentials.
4. Graph evaluates the application permission granted in that tenant.

Consent alone does not add a tenant to the backend's allowed list.

## Same-tenant Managed Identity

The reference deployment uses the Function's managed identity to access
Key Vault. The supplied Function authenticates to Microsoft Graph with the
configured app registration, including for a single tenant. Using a managed
identity for Graph would require a change to the Function implementation.

## Required backend values

Set `WINDOWSDEVICELINK_API_KEY` for client requests. Configure Graph access
using one of the following options.

| Configuration | How the Function selects a credential |
|---|---|
| [Existing fixed settings](BACKEND-CONFIGURATION.md#existing-deployments) | When `WINDOWSDEVICELINK_CONFIGURATION_JSON` is absent, the Function uses the configured tenant list, client ID and certificate or client secret. |
| [Structured JSON](BACKEND-CONFIGURATION.md) | When the setting is present, it maps tenants to authentication profiles. Each profile names the app setting that holds the credential. Empty or invalid JSON stops configuration loading. |

Existing deployments can keep their fixed settings. The client API key and
the Graph app credential serve separate purposes.
