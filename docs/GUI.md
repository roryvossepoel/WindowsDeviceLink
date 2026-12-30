# WindowsDeviceLink operator GUI

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

Use the dashboard to compare the local firmware with Intune before preparing,
naming or offboarding a device.

[Start](#start-the-gui) · [First lookup](#first-cloud-lookup) · [Select a tenant](#tenant-selection) · [HTTP 401](#http-401-after-interactive-sign-in) · [Assign a name](#assign-a-device-name) · [Actions](#actions)

## Start the GUI

Open Windows PowerShell using **Run as administrator**. If the session is not elevated,
the GUI shows this instruction and stops before loading device state or configuration.

Direct mode is the default. On full Windows the sign-in is Interactive; Windows PE
defaults to DeviceCode. No tenant ID is required when the sign-in context should choose
the tenant:

```powershell
Show-WindowsDeviceLink
```

Supply `-TenantId` only when Direct mode must target one tenant explicitly, or use a
tenant catalog when an operator needs friendly choices.

Backend mode is enabled explicitly for complete multitenant lookup and Move. This
interactive example prompts for the API key:

```powershell
$apiKey = Read-Host 'WindowsDeviceLink API key' -AsSecureString

Show-WindowsDeviceLink `
    -BackendUri 'https://<app>.azurewebsites.net/api/devicelink' `
    -BackendApiKey $apiKey
```

For startup without this prompt, see the [private launcher example](#launch-the-backend-gui-without-an-api-key-prompt).

The GUI retrieves the allowed tenant catalog from the Function App and automatically
checks the current cloud association when it opens. Device, Local association, and
Cloud association are shown together. The dedicated **Target tenant** row contains the
backend selector. After selecting a tenant, choose **Pre-associate** or, on supported
full Windows, **Associate** in the separate **Device association** row. Each action
performs its own fresh cloud check before changing state.
Diagnostic, export, recovery, and offboarding actions are available in the same view.

Backend mode and Direct-mode Graph authentication are deliberately separate. Do not combine
`-BackendUri`/`-BackendApiKey` with `-Method` or `-Configuration`.

In Direct mode, use either one explicit `-TenantId` or one of the tenant-catalog
parameters. Combining an explicit tenant with a catalog is rejected because it would
make the effective target ambiguous.

On full Windows, `Interactive` authentication is used by default unless `-Method` is specified.

On Windows PE, `DeviceCode` is used by default because interactive browser authentication is not available there.

For AMD64 WinPE or [ARM64 WinPE](INSTALLATION.md#arm64-windows-pe), supply
an architecture-matched `Windows.Management.Service.dll` in the module `Runtime`
directory or pass `-WindowsManagementServicePath`. **Associate** is disabled in
WinPE. Use **Pre-associate** and let Windows 11 OOBE complete the association.

Direct mode opens without authenticating and initially loads only local device and
firmware state. Choose **Sign in** in the **Target tenant** row first. After
successful authentication, the GUI reuses that session
for subsequent cloud actions. DeviceCode tokens are retained only in memory, renewed
when required, cleared when the selected tenant changes, and discarded when the GUI
closes. Backend mode continues to load cloud state automatically because it does not
require an interactive Graph sign-in on the device.

After a successful Direct-mode sign-in, **Sign in** changes to **Sign out**. Signing
out clears the in-memory authentication context and cached cloud association, resets
the cloud card to **Not checked**, and unlocks a configured tenant selector. When multiple
tenants are configured, the selector returns to **Select target tenant...** and the
Connection card's tenant scope becomes **Not selected**. Choose a tenant again before
signing in. A fixed single tenant and local device state remain available. This applies to both Interactive
and DeviceCode; the activity log retains its historical entries.
While signed in, that selector remains locked so a token cannot be reused
silently for another target tenant.
The Connection card shows the signed-in account for delegated Direct mode. Interactive
authentication reads it from the Microsoft Graph session; Device Code authentication
uses the identity-token claims returned during sign-in. The tenant scope shows a
configured catalog name when available and otherwise shows the authenticated tenant ID.
No additional Graph request or permission is used only to resolve a tenant display name.
Single-tenant Direct mode deliberately has no tenant selector: the authenticated tenant
is authoritative unless `-TenantId` fixed it explicitly. When a local tenant catalog is
configured, selecting a target tenant is mandatory before sign-in or any cloud action;
authentication is then scoped to that selected tenant.

**Sign in** is shown in Direct mode for `Interactive` and `DeviceCode`. Backend mode
uses the API credential supplied at startup and does not sign the operator into Graph.
Certificate and client-secret authentication are configured in the backend, not in the GUI.

### Launch the Backend GUI without an API-key prompt

For a private launcher script, supply the API key directly in code:

```powershell
$apiKey = ConvertTo-SecureString '<your-backend-api-key>' -AsPlainText -Force

Show-WindowsDeviceLink `
    -BackendUri 'https://<app>.azurewebsites.net/api/devicelink' `
    -BackendApiKey $apiKey
```

`Read-Host` is optional. With the backend URI and key supplied, the GUI starts without
an API-key or interactive sign-in prompt. Tenant selection and GUI actions remain
interactive; use the [Backend CLI](TENANT-ASSIGNMENT-MODES.md#gui-and-cli-are-different-operator-surfaces)
for fully unattended operations.

Replace the placeholder only in your private script and keep the real key out of
public repositories and logs. `ConvertTo-SecureString` does not encrypt the key stored
in the script. Do not embed API keys in WinPE images; supply them at runtime through
your controlled credential-delivery mechanism.

## First cloud lookup

1. Check **Device** and **Local association**. A base identity (`2/4`) alone tells
   you nothing about records in Intune.
2. In Direct mode, select the intended tenant if a selector is available and choose
   **Sign in**. In Backend mode, wait for the startup lookup to finish.
3. Check **Cloud association** and **Last checked**. To repeat the lookup, select
   **Actions → Status → Refresh cloud**. **Refresh local** reads the device again.
4. If the lookup failed, check **Activity** and [troubleshoot authentication](#authentication).
   A successful empty result applies only to the tenants that were queried.

A Windows VM with a serial number may support cloud lookup even if the native
runtime cannot activate. A successful lookup on that VM does not validate
device changes or CSV export.

## Authentication

In Direct mode, select an authentication method with `-Method`.

| Method | Typical parameters |
|---|---|
| `Interactive` | Optional `-TenantId`, optional `-ClientId` |
| `DeviceCode` | Optional `-TenantId`, optional `-ClientId` |

Examples:

```powershell
Show-WindowsDeviceLink -Method Interactive
```

```powershell
Show-WindowsDeviceLink `
    -Method DeviceCode `
    -TenantId '<tenant-id>'
```

Backend mode uses `-BackendUri` and `-BackendApiKey` instead of `-Method`.
Supply the key as a `SecureString`; see [startup without an API-key prompt](#launch-the-backend-gui-without-an-api-key-prompt).
See the [hardening recommendations](AUTHENTICATION-SECURITY.md) for credential handling.

<details>
<summary>View the Backend GUI</summary>

![WindowsDeviceLink operator GUI in Backend mode](images/gui-backend-overview.png)

*Illustrative Backend GUI showing **Assigned device name (optional)** and **Apply name**,
with only synthetic values. Direct mode uses the same dashboard with operator sign-in
and an optional configured tenant selector.*

</details>

The GUI uses the existing WindowsDeviceLink authentication helpers and shared lifecycle implementations.
It adds only session-scoped orchestration so an operator does not need to repeat the
same DeviceCode sign-in for every action.

## Tenant selection

### Backend mode

The Function App provides tenant IDs and friendly names. The selected tenant is always
an explicit target; the backend never selects one on the operator's behalf.

The **Pre-associate** action performs one of these guarded outcomes after a complete
multitenant lookup:

| Current cloud state | Result |
|---|---|
| Not found in any configured tenant | Pre-associate in the selected tenant |
| Already present in the selected tenant | No change |
| Present in another configured tenant | Renew the local DeviceLink identity, then perform and verify the move |

The same orchestration is available from the command line through
`Set-WindowsDeviceLinkTenant`.

### Direct mode with an explicit tenant

Use `-TenantId` when the GUI should use one explicit tenant:

```powershell
Show-WindowsDeviceLink -TenantId '<tenant-id>'
```

No selector is shown for this single-target route. When no explicit tenant or tenant
catalog is supplied, no selector is shown either and the authenticated Microsoft Entra
context is authoritative.

### Configuration: one or multiple tenants

```powershell
Show-WindowsDeviceLink -Configuration 'E:\Config\devicelink.json'
Show-WindowsDeviceLink -Configuration 'https://config.example.com/devicelink.json'
# Inline JSON here-string text is accepted by the same parameter.
Show-WindowsDeviceLink -Configuration $config
```

One configured tenant shows a fixed friendly name with Sign in / Sign out. Multiple
entries show a tenant selector. A tenant's clientId overrides the shared clientId;
if neither is present, the standard authentication client is used. All Direct flows
still require operator authentication in the selected tenant.

See [configuration schema and examples](CONFIGURATION.md) for inline JSON, per-tenant
app registrations, validation and equivalent CLI usage. Configuration cannot be mixed
with explicit TenantId or ClientId parameters or with Backend mode. This is tenant
selection, not cross-tenant lookup or Move orchestration.

### Interactive sign-in and Windows Web Account Manager

On Windows, the Microsoft Graph PowerShell SDK's default Interactive sign-in
uses Windows Web Account Manager (WAM). Some elevated PowerShell or embedded GUI
sessions can fail before sign-in with `A window handle must be configured`,
because the required parent window handle is unavailable. This is a known
upstream WAM/host interoperability limitation, not evidence that the Device
Association record is invalid. No device name or cloud association is changed by
this authentication failure.

Use `Show-WindowsDeviceLink -Method DeviceCode` or the already configured
Backend mode when WAM cannot present its sign-in window. Keep existing tenant
guards and confirmation behavior. Do not silently change the requested
authentication method.

Microsoft Graph PowerShell SDK 2.35.1+ supports browser-based sign-in with a
**custom public client application** and
`Set-MgGraphOption -DisableLoginByWAM $true`. This option persists across
PowerShell sessions and **cannot disable WAM for the default Graph client ID**.
The custom app must register the `http://localhost` redirect URI and be
authorized for the delegated Graph scopes. This path requires explicit operator
configuration; WindowsDeviceLink does not automatically change the global
Graph SDK setting or create a tenant app registration.

References:
[Microsoft Graph authentication guide](https://github.com/microsoftgraph/msgraph-sdk-powershell/blob/main/docs/authentication.md),
[Graph PowerShell elevated-session WAM issue](https://github.com/microsoftgraph/msgraph-sdk-powershell/issues/3489).

### HTTP 401 after Interactive sign-in

In Direct mode, **Sign in** and **Refresh cloud** both read the Intune Device
Association. The same lookup runs in `Get-WindowsDeviceLinkAssociation` and
`Get-WindowsDeviceLinkStatus -Online` with `-Method Interactive`.

If the GET returns HTTP 401, WindowsDeviceLink verifies the original delegated
Interactive session. Starting in **1.2.2**, it first tries to refresh
the signed-in WAM account when the default Graph client is using the Global
cloud and the operator's home tenant. This requires an existing `User.Read`
grant to check the operator with `/me`. No additional scope is requested.
**WAM session refreshed** in Activity confirms the broker step. Check that the
cloud lookup also succeeds.

After successful broker refresh, WindowsDeviceLink reconnects without first
disconnecting, so the SDK can reuse its sign-in record. If silent refresh is
unavailable, it disconnects the process session and attempts one ordinary
Interactive sign-in. **Choose the same account** if prompted. It checks
the tenant, account, client and Graph environment again before retrying only
the failed GET. A detected identity mismatch stops recovery. There is one
retry per lookup across all pages.

HTTP 403 and unverifiable sessions do not trigger recovery. WindowsDeviceLink
never repeats a write, switches to DeviceCode automatically, changes WAM
settings or signs you out of the Windows broker.

If the lookup still fails, treat the association as **Unknown** and leave it
unchanged. A successful account lookup alone does not verify Intune access.
HTTP 401 alone cannot establish whether WAM or role activation was involved.
The [WAM test record](../TESTING.md#122-interactive-recovery) explains which
checks exercised recovery.

1. Review **Activity** and verify the account, tenant, delegated Graph permission
   `DeviceManagementServiceConfig.ReadWrite.All` and Intune access. If your role
   requires Privileged Identity Management (PIM), confirm it is active in that
   tenant before signing in again.
2. If tenant policy permits, close the GUI and start a fresh session with
   `Show-WindowsDeviceLink -Method DeviceCode`. Use the same account, tenant
   and client configuration. Compare the lookup before making any changes.
3. If only Interactive fails, record the PowerShell host, Graph authentication
   module version and HTTP status for [issue #97](https://github.com/roryvossepoel/WindowsDeviceLink/issues/97).
   Keep tokens, device codes, account details and device identifiers private.

For a separate Graph SDK sign-in, `Connect-WindowsDeviceLink -UseDeviceCode`
now displays the SDK prompt as soon as it arrives. The GUI and CLI
`-Method DeviceCode` continue to use their own native device-code flow.

## Assign a device name

Individual assigned device names are available from WindowsDeviceLink `1.1.0`
in both Direct and Backend modes. See the
[assigned-name guide](ASSIGNED-DEVICE-NAME-PLAN.md).

1. In Direct mode, sign in to the intended tenant. In Backend mode, select the target
   from the authenticated Function catalog. Wait for the cloud lookup to finish.
2. The latest known **Assigned device name** is shown in the name field, even when
   no destination tenant has been selected yet. Select its tenant to edit the name.
   When creating a new association or moving to a different tenant, enter an
   optional name explicitly; the original tenant's name is never copied over.
3. For an eligible existing record in the selected tenant, edit the field and
   choose **Apply name**. The button is disabled if the entered name still matches
   the current cloud assignment.
   For registration or a supported Backend Move/Repair, use **Pre-associate**; naming
   follows verification of the target association.
4. Confirm the displayed target and name, then wait for the operation and cloud refresh.
   Check **Assigned** and the Activity result. Successful naming leaves the verified
   name visible in the input and disables **Apply name** until it changes.

A cloud refresh preserves normal edits to the same record. A pending clear
is discarded if the verified name changes or becomes unknown. Failed or unknown lookups
disable name updates; previously displayed cloud values are not treated as verified.
Changing the target tenant discards the old draft, and changing the underlying
association ID also prevents a draft from being applied to the wrong record.
Prefilled unchanged names do not trigger extra name updates during **Associate**.

**Version note:** Displaying an existing verified name in the field and the
change-only **Apply name** behavior are available from module **1.1.2**.
Earlier module versions continue to work with the same Function API; they do not
include this new field behavior.

**Assigned** is the requested name stored in Device Association. **Enrolled** is the
separately reported managed-device name. **No name reported** does not establish that
Windows has completed enrollment or that its current name matches the assignment.

In **1.2.2**, erase the verified name of an existing
association to change **Apply name** to **Clear name**. Select the button
and check the serial number, tenant and name in the confirmation.

- Choose **No** to cancel. Select **Refresh cloud** and check that **Assigned**
  still shows the original name. The input field holds a draft.
- Choose **Yes** to clear the assignment. Wait for verification, select
  **Refresh cloud** and check **Assigned: Not assigned**. Verify that
  **Enrolled** is unchanged.

Clearing the activity log is unrelated.
Backend mode requires the additional `ClearAssignedDeviceName` capability.
See [clear an individual assignment](ASSIGNED-DEVICE-NAME-PLAN.md#clear-an-individual-assignment).

A blank registration field leaves the assignment unchanged. In `1.2.0`, **Apply name**
requires an eligible `preassociated` record without a managed-device link in the
selected tenant. During a Backend Move, the input applies to the new target
pre-association. **Apply name** cannot write to the source tenant.

In 1.2.1 and later, **Apply name** also works on an
[associated device](ASSIGNED-DEVICE-NAME-PLAN.md#associated-devices), including
one already enrolled. The dashboard shows **Next enrollment only**. Windows and
the effective policy determine the name applied then.

1. Choose **Refresh cloud**. Check the tenant, serial number, association ID,
   state and current names. For an enrolled test device, also note the current
   Windows hostname.
2. Edit **Assigned device name** and choose **Apply name**. Confirm the tenant,
   serial number, association state and new name. The dashboard supplies the
   expected state and serial number from the cloud lookup.
3. After the update, choose **Refresh cloud**. Verify that **Assigned** shows
   the requested value on the same association. **Enrolled**, the managed-device
   record in Intune and the current Windows hostname should remain unchanged.

For an Interactive test, **Activity** shows **Graph session** after a successful
lookup and **Name PATCH** just before a write. Both lines report the credential
type, WAM setting and whether the session includes
`DeviceManagementServiceConfig.ReadWrite.All`. Check the active operator role separately.

Backend naming requires `AssignedDeviceName` in the Function catalog. Updates
after association also require `AssociatedDeviceName`. If that capability is
missing, [upgrade the Function App](AZURE-BACKEND.md#deployment-status) with
the 1.2.1 or later ZIP and refresh the catalog. Compatible older backends can still
name pre-associations with `AssignedDeviceName` alone. Direct mode uses no Function.

Registration and naming have separate outcomes. If registration or Move succeeds but
the name cannot be verified, the association is retained and the failure is reported.
Read the cloud state before another attempt. **Associate** does not continue to local
completion when an explicitly requested name is unverified, in either mode.

The recorded live naming tests cover Windows 11 AMD64 with Direct DeviceCode.
The focused Backend check on **2026-12-10** also verified a GUI name update through
the deployed application identity, a separate status read-back and confirmation in
the Intune portal. Other named Backend lifecycle and reference Webhook routes retain
automated coverage. The separate [ARM64 WinPE lab](WINPE-WORKFLOW.md#arm64-winpe)
verified **Pre-associate** and **Apply name** with Direct DeviceCode.
On Windows 11, the `1.2.1-namelab1` build verified Interactive writes through WAM on a
[pre-associated AMD64 device](../TESTING.md#interactive-name-update-on-a-pre-associated-device)
and an [associated ARM64 device](../TESTING.md#interactive-name-update-on-windows-11-arm64)
before enrollment. See the [Backend validation record](../TESTING.md#live-backend-naming-validation)
for the separate application-authenticated tests.

## Windows 11 and Windows PE

On Windows 11 (AMD64 and ARM64) and in WinPE, the dashboard measures the
available work area and display DPI at startup. Windows 11 uses the DPI of
the window on its opening monitor. Text and controls use the same
scale. The activity log grows with the window. On short screens the
dashboard scrolls while the status bar stays visible. Its text uses the
same font as the row descriptions. The progress indicator shares the bar
during an operation. Reopen the dashboard after changing the display scale.

On Windows 11, the dashboard opens on the monitor under the pointer. To
request a specific scale for one window, use `-ScalePercent` with an integer
from 100 to 300. For example, to request 150% in Direct mode, run

```powershell
Show-WindowsDeviceLink -ScalePercent 150
```

The same parameter works with the Backend connection parameters. A narrow
work area can limit the scale. Omit the parameter to restore automatic sizing
on the next launch. WinPE always uses automatic sizing. The option leaves
Windows display settings unchanged.

The table covers AMD64 WinPE with a compatible runtime. For ARM64 WinPE, use the [WinPE support matrix](WINPE-WORKFLOW.md#support-matrix).

| Capability | Windows 11 | AMD64 Windows PE |
|---|---|---|
| Local DeviceLink / firmware inspection | Yes | Yes |
| Tenant-side online lookup | Yes | Yes, when authentication/network prerequisites are available |
| DeviceLink CSV export | Yes | Yes |
| Pre-associate | Yes | Yes |
| Associate | Yes | No; use pre-association and let full Windows/OOBE complete Device Association |
| Remove cloud | Yes | Yes |
| Reset local | Yes | Yes |
| Remove both | Yes | Yes, when cloud authentication/network prerequisites are available |
| Default GUI authentication | `Interactive` | `DeviceCode` |
| DeviceLink runtime | Registered Windows runtime | Administrator-supplied compatible runtime may be required |

### Windows PE runtime DLL

WindowsDeviceLink does **not** redistribute Microsoft's `Windows.Management.Service.dll`.

When the compatible runtime DLL is not available from the documented module runtime location, provide it explicitly:

```powershell
Show-WindowsDeviceLink `
    -WindowsManagementServicePath 'E:\Windows.Management.Service.dll'
```

The same parameter can be combined with tenant and authentication options:

```powershell
Show-WindowsDeviceLink `
    -WindowsManagementServicePath 'E:\Windows.Management.Service.dll' `
    -Configuration 'E:\Config\devicelink.json'
```

The DLL must come from an administrator-controlled compatible Windows source. See [INSTALLATION.md](INSTALLATION.md) and [WINPE-WORKFLOW.md](WINPE-WORKFLOW.md) for the validated WinPE workflow and support boundary.

## Actions

- **Pre-associate** — ensure the device is pre-associated with the selected target. In Backend mode this can perform a verified New, no-op, Move, or same-tenant Repair as required.
- **Associate** — first ensure the selected tenant assignment, then explicitly complete and verify the device-side association on supported full Windows. This action is disabled in WinPE.
- **Apply name** — update and verify the requested name on an [eligible record](#assign-a-device-name) in Direct or Backend mode.
- **Sign in** — establish the target tenant for the current Direct-mode UI session and immediately load the cloud association.
- **Sign out** — clear the current Direct-mode authentication context; with a tenant catalog, this also unlocks target selection for the next sign-in.
- **Refresh local** — refresh local DeviceLink identity and firmware information.
- **Refresh cloud** — check the tenant-side Device Association by serial number. In Direct mode, sign in first. Find the button under **Actions** in the **Status** row, beside **Refresh local**. If the local DeviceLink runtime is unavailable, the lookup can use the BIOS serial number. A successful lookup leaves runtime-dependent actions disabled on that device.
- **Export CSV** — export the Microsoft-generated DeviceLink CSV.
- **Remove cloud** — remove only the tenant-side Device Association record.
- **Reset local** — reset only local DeviceLink firmware state.
- **Remove both** — verify/remove cloud state first, then reset local DeviceLink firmware state.

State-changing actions delegate to the existing guarded public cmdlets and retain their safety behavior.

### Reset local state without signing in

In Direct mode, **Reset local** is available with both `Interactive` and `DeviceCode`
before signing in or checking cloud state, provided the runtime is supported and local
firmware state is present (`2/4` or `4/4`). This includes starting with just
`Show-WindowsDeviceLink`: the default is `Interactive` on Windows 11 and `DeviceCode`
in Windows PE. A tenant catalog does not require a tenant selection for this local action.

Use this when a former employer has removed a transferred device from its cloud
environment but left the local DeviceLink association behind. No access to that tenant
is needed for the local reset.

The confirmation defaults to **No** and warns that no online check is performed and
the device may still be registered in the cloud. A local reset leaves any cloud Device
Association, Intune enrollment, Entra device and classic Autopilot registration unchanged.
Windows may create a new local base identity later. The result is not reported as
complete offboarding or proof that the cloud record is absent.

Backend mode still requires cloud state to be known absent before enabling **Reset local**.
**Remove both** retains its cloud verification/removal flow. See
[local cleanup after an ownership transfer](OFFBOARDING.md#local-cleanup-after-an-ownership-transfer).

The dashboard uses a two-by-two status layout: Device and Connection above Local
association and Cloud association. Device separates manufacturer, model, serial number,
and operating system. Connection explains the active mode, authentication route,
endpoint, and tenant scope. The Cloud association card keeps the current state, friendly
tenant name, Association ID, and last-check time together. The Actions section contains
the target tenant selector and the **Pre-associate** and **Associate** actions. In Backend mode,
Pre-associate performs the complete lookup, decision, identity renewal, tenant assignment, and verification workflow itself. Associate continues with supported device-side completion.
**Refresh cloud** remains available for an explicit diagnostic refresh. Direct-only
sign-in and onboarding actions are hidden while Backend mode is active.

## Activity log

The Activity pane shows the delegated command, authentication progress, important lifecycle phases, compact result fields and final status.

Large nested status objects are intentionally omitted from the normal GUI activity view. Use the CLI diagnostics when complete object output is required.
