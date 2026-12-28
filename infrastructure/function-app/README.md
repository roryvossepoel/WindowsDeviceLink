# Test the Azure Function deployment

[WindowsDeviceLink](../../README.md) / [Documentation](../../docs/README.md) / [Azure backend](../../docs/AZURE-BACKEND.md)

> [!IMPORTANT]
> This is the experimental path for [issue #43](https://github.com/roryvossepoel/WindowsDeviceLink/issues/43).
> Use an isolated test subscription and test tenants. Provisioning creates billable Azure resources.
> For existing installations, use the [supported manual ZIP deployment](../../docs/AZURE-BACKEND.md#deployment-status).

| Task | Entry point | What changes |
|---|---|---|
| First deployment | [Deploy-Backend.ps1](Deploy-Backend.ps1) with `-Provision` | Creates infrastructure in an empty resource group and publishes the local Function ZIP |
| Check access | [Test-Deployment.ps1](Test-Deployment.ps1) | Reads the tenant catalog and looks up a synthetic serial across configured tenants |
| Repeat or resume ZIP deployment | [Deploy-Backend.ps1](Deploy-Backend.ps1) with `-UpdateCode` | Publishes code to the tagged Function App without resubmitting ARM, app settings or secrets |

## Before starting

Use PowerShell 7.4 or newer with current `Az.Accounts`, `Az.Resources` and `Az.Websites`.
Run the examples from the root of a clean, reviewed checkout. Record the commit SHA.
The launcher builds the [17-file Function ZIP](../../tools/New-FunctionAppPackage.ps1)
from that checkout. Its file name follows the module manifest. Compare the returned
SHA-256 and commit when identifying a test build, particularly between releases.

1. Select the intended Azure public cloud subscription. Use a dedicated **empty** resource
   group in a region supporting Windows Consumption. The operator needs group-wide read
   access, resource deployment, secret provisioning, vault role assignment and Function
   publish permissions. Verify provider registration and regional quota before starting.
2. Configure [one shared Entra app](../../docs/APP-REGISTRATION.md). Grant the required
   [consent](../../docs/MULTITENANT-CONSENT.md) separately in each test tenant.
   Deployment does not change Entra applications, permissions or consent.
3. Copy the [catalog example](../../examples/backend-configuration-shared-app.example.json)
   outside the checkout. Replace the example tenant names, IDs and client ID. Use one
   profile with `credentialSetting` set to `WINDOWSDEVICELINK_GRAPH_CREDENTIAL`.
   Keep the API key, PFX, password and client secret out of both JSON files.
4. Save a random API key of at least 32 characters in your secret manager. The script
   accepts credentials as `SecureString`. Avoid transcript logging and debug traces.

## Resource naming

By default, the prefix `wdl` and a resource-group-specific suffix determine the names.
To override these, copy [parameters.example.json](parameters.example.json) outside this
repository and pass its path as `-ParametersPath`. Only the settings below are accepted.
Leave an explicit name empty to use its generated value.

| Parameter | Purpose |
|---|---|
| `namePrefix` | 2–7 alphanumeric characters starting with a letter |
| `location` | Optional region override. Defaults to the resource group location. |
| `functionAppName`, `appServicePlanName` | Function App and Windows Consumption plan |
| `storageAccountName`, `keyVaultResourceName` | Dedicated host storage and vault |
| `applicationInsightsName`, `workspaceName` | Application Insights and Log Analytics workspace |

## First deployment

```powershell
$infra = './infrastructure/function-app'
$target = @{
    SubscriptionId    = [guid](Read-Host 'Test subscription ID')
    ResourceGroupName = Read-Host 'Empty test resource group'
}
Connect-AzAccount -Subscription $target.SubscriptionId
Get-AzContext | Select-Object Subscription, Tenant, Environment

$apiKey = Read-Host 'Saved API key' -AsSecureString
$initial = @{
    ConfigurationPath = Read-Host 'Path to private catalog JSON'
    ApiKey            = $apiKey
    GraphCredential   = Read-Host 'Base64 PFX or client secret' -AsSecureString
}
```

The launcher derives the credential type from the catalog. For a password-protected
certificate, keep `certificatePasswordSetting` set to
`WINDOWSDEVICELINK_GRAPH_CERTIFICATE_PASSWORD` and supply the password.

```powershell
$initial.CertificatePassword = Read-Host 'PFX password' -AsSecureString
```

For an unprotected PFX, omit that command. For the client-secret fallback, set the
profile method to `ClientSecret`, remove `certificatePasswordSetting` and omit the
password command. Validate the fallback in a separate empty test group.

```powershell
& "$infra/Deploy-Backend.ps1" @target @initial -Provision -WhatIf
$result = & "$infra/Deploy-Backend.ps1" @target @initial -Provision
$result | Select-Object FunctionAppName, BackendUri, PackageSha256
```

`-WhatIf` previews the target and action. It does not simulate Azure provider
validation. Confirm the subscription and resource group before accepting the prompt.
The script submits [azuredeploy.json](azuredeploy.json) in incremental mode, checks
vault reference resolution and publishes the ZIP with [Publish-AzWebApp](https://learn.microsoft.com/azure/azure-functions/deployment-zip-push).
The Function host loads `host.json` at its root and both helper scripts from `shared/`.

**If provisioning stops**, inspect the resource group deployment history. A partial failure
can leave billable resources. Never rerun the raw template over an existing group.
ARM can replace the app settings collection and create new secret versions.
After successful provisioning, use the deployment output `functionAppName` to resume
with `-UpdateCode` if the ZIP step failed. For pending vault references, check
the identity and role assignment, allow time for propagation, then
[refresh references](https://learn.microsoft.com/azure/app-service/app-service-key-vault-references#understand-rotation)
and check their status before retrying.

## Check the live deployment

Confirm that `BackendUri` points to your own Function App before supplying the API key.
The probe accepts public Azure Functions HTTPS hostnames and refuses redirects.

```powershell
& "$infra/Test-Deployment.ps1" -BackendUri $result.BackendUri -ApiKey $apiKey
```

Expect `Success = True`, the configured tenant count and zero matches. Each GET
must reject a missing key and accept the supplied key. A partial Graph lookup fails
the check even if the Function returns HTTP 200. Optionally add `-ExpectedTenantId`
to verify catalog membership. The lookup still checks every configured tenant.
No registration, name change, reconciliation or removal is performed.

## Repeat the deployment

Use the original resource group and the app name returned by Azure. For a resumed
operation, substitute the name from deployment history. Do not pass bootstrap inputs.

```powershell
$app = $result.FunctionAppName
$result = & "$infra/Deploy-Backend.ps1" @target -UpdateCode -FunctionAppName $app
& "$infra/Test-Deployment.ps1" -BackendUri $result.BackendUri -ApiKey $apiKey
```

The launcher checks the subscription, resource ID, Function kind, deployment tag
and Key Vault reference status before publishing. It does not reconcile infrastructure
drift. To roll back code, check out the previous reviewed revision and republish
its package through the same procedure. Rotate credentials separately in Key Vault.

## Live acceptance checklist

Record the source commit, package hash, authentication method, counts and outcome.
Keep tenant, account, app and device identifiers, keys and payloads out of public evidence.

- [ ] Provision into an empty resource group. Verify all six HTTP routes and their
  actual hostname against the outputs, including `assignedNameEndpoint`.
- [ ] Run the read-only check for the certificate route and separately for the
  client-secret fallback. Confirm the configured tenant set.
- [ ] On an approved test device and tenant, exercise [pre-association and reconciliation](../../docs/AZURE-BACKEND.md).
  Read back the resulting record independently. These operations can change real state.
- [ ] Record secret version identifiers privately and add a harmless test app setting.
  Run `-UpdateCode` twice. Verify the setting, catalog, secret versions, identity
  and role assignment are unchanged. Repeat the read-only probe.
- [ ] Clean up disposable resources following the test subscription's procedures.
  Keep the public deployment button disabled until this evidence is reviewed.

## Hosting and security boundary

The baseline uses Functions v4, [PowerShell 7.6 and .NET 10](https://learn.microsoft.com/azure/azure-functions/functions-reference-powershell#powershell-versions),
Windows Consumption, shared-key host storage, Application Insights and a Log
Analytics workspace. The Function's system-assigned identity has **Key Vault Secrets
User** on its dedicated vault. The Graph app uses a separate identity. Versionless
references follow rotations. The initial template supplies the content connection
string and lets Azure [generate a unique share](https://learn.microsoft.com/azure/azure-functions/functions-app-settings#website_contentshare).

Public endpoints are enabled. The custom API key protects calls at the application
layer. Assess [network restrictions, ingress controls, monitoring and key rotation](../../docs/SECURITY-HARDENING.md)
before considering production use. Organizations requiring disabled shared-key
storage or private networking need a different hosting configuration.

## Regenerate ARM JSON

Use [Bicep CLI v0.50.24](https://github.com/Azure/bicep/releases/tag/v0.50.24)
on Linux to match the CI runner. The workflow verifies the compiler's SHA-256
and compares the complete generated file, including its generator metadata.

```bash
bicep build infrastructure/function-app/main.bicep --outfile infrastructure/function-app/azuredeploy.json
git diff -- infrastructure/function-app/azuredeploy.json
```

Run the offline checks in separate processes to isolate mocked commands.

```powershell
pwsh -NoProfile -File ./tests/Azure-Backend-Contract-Validation.ps1
pwsh -NoProfile -File ./tests/Azure-Backend-Runtime-Validation.ps1
pwsh -NoProfile -File ./tests/Deployment-Bootstrap-Validation.ps1
pwsh -NoProfile -File ./tests/Deployment-Smoke-Validation.ps1
```
