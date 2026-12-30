<a id="windowsdevicelink"></a>

<div align="center">

![WindowsDeviceLink — Device Association for Windows Autopilot](docs/images/windowsdevicelink-banner.svg)

[![PowerShell Gallery version][version]][gallery]
[![PowerShell Gallery downloads][downloads]][gallery]
[![Module CI](https://github.com/roryvossepoel/WindowsDeviceLink/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/roryvossepoel/WindowsDeviceLink/actions/workflows/ci.yml)
[![MIT license](https://img.shields.io/badge/License-MIT-CA9937?labelColor=1D344E)](LICENSE)

**[Quick start](#quick-start) · [PowerShell Gallery][gallery] · [Documentation](docs/README.md) · [Releases](https://github.com/roryvossepoel/WindowsDeviceLink/releases)**

</div>

Link a physical device to its Intune tenant before Windows setup. Use **PowerShell or the dashboard**
to inspect the device identity, pre-associate it for Windows Autopilot device preparation,
assign a computer name and verify the result.

> [!NOTE]
> [Version 1.2.2](docs/releases/1.2.2.md) scales the dashboard to the opening monitor on Windows 11 AMD64 and ARM64.
> The status bar stays visible on short screens. Existing features work with a 1.2.1 Function App.
> [Clear an individual assigned name](docs/ASSIGNED-DEVICE-NAME-PLAN.md#clear-an-individual-assignment) in Direct mode or with a backend advertising `ClearAssignedDeviceName`.
> Interactive lookups can [refresh the WAM session](docs/GUI.md#http-401-after-interactive-sign-in) after HTTP 401.

## Quick start

On a supported Windows 11 PC, open **native 64-bit Windows PowerShell 5.1 as administrator**.
For imaging media, start with the [WinPE guide](docs/WINPE-WORKFLOW.md).
For a build awaiting Gallery publication, [import the CI package by path](docs/INSTALLATION.md#test-a-source-package).
Once the version is available in the Gallery, use the commands below.

```powershell
Install-Module WindowsDeviceLink -Repository PSGallery -RequiredVersion 1.2.2
Import-Module WindowsDeviceLink -RequiredVersion 1.2.2
Test-WindowsDeviceLinkSupport
```

Check **Supported** before preparing the device. If it is false, check **Reason** and
[troubleshoot the runtime](docs/INSTALLATION.md#troubleshooting). A successful cloud lookup alone
does not establish local runtime support.

### Optional GUI

```powershell
Show-WindowsDeviceLink
```

1. Check **Device** and **Local association**. Windows 11 opens in Direct mode by default.
2. Select **Sign in** with an operator account in the intended tenant.
3. Read **Cloud association**. Use **Actions → Status → Refresh cloud** to repeat the lookup.

<details>
<summary>View the dashboard with a configured Backend and sample data</summary>

![Backend dashboard with tenant selection, assigned device name and lifecycle actions](docs/images/gui-backend-overview.png)

The tenant list in this example comes from an Azure Function. [Open the dashboard in either mode](docs/GUI.md).

</details>

### PowerShell CLI

To check the same device from the console, run the following command.

```powershell
Get-WindowsDeviceLinkStatus -Online -Method Interactive |
    Select-Object Supported, AssociationState, AssociationError
```

| Result | Next step |
|---|---|
| `NotAssociated` | No record was found in the queried tenant. Confirm the tenant before creating one. |
| `Unknown` | The lookup was inconclusive. Resolve `AssociationError` before making changes. |
| Pre-associated | Check the target and any assigned name before Windows setup. |
| Associated | [Update the assigned name for the next enrollment](docs/ASSIGNED-DEVICE-NAME-PLAN.md#associated-devices) or check the current enrollment in Intune. |

<details>
<summary>View a Windows 11 ARM64 lookup with no matching record</summary>

![PowerShell showing NotAssociated in the selected tenant, with example identifiers](docs/images/cli-status-arm64.png)

</details>

## Choose a mode

Both modes work in PowerShell and the dashboard. [Compare tenant selection and authentication](docs/TENANT-ASSIGNMENT-MODES.md).

| | Direct | Backend |
|---|---|---|
| Best for | A technician working in a known tenant | Centralized lookup, verified moves and unattended deployment |
| Scope | One signed-in tenant per operation | All configured tenants |
| Access | [Interactive or DeviceCode](docs/ONLINE-METHODS.md#authentication-routes) | A Function API key supplied at runtime |
| Setup | [Optional tenant selector](docs/CONFIGURATION.md#multiple-tenants-and-app-registrations) | [Azure Function App](docs/AZURE-BACKEND.md) |

Direct operations require the delegated Microsoft Graph permission `DeviceManagementServiceConfig.ReadWrite.All`
and sufficient Intune rights. When switching tenants, sign out and sign in to the new tenant.

## Lifecycle and deployment paths

![A local device identity becomes a tenant record, then Windows completes the binding in UEFI](docs/images/device-association-lifecycle.svg)

### Onboarding

For a new device in Direct mode, replace the placeholder with the target tenant GUID.
Preview the operation, confirm the account and tenant, then remove `-WhatIf` to pre-associate.
Repeat the [status check](#powershell-cli) in that tenant to verify the result.

```powershell
Set-WindowsDeviceLinkTenant -Method Interactive -TenantId '<tenant-guid>' -WhatIf
```

In WinPE, install Windows 11 after pre-association. Windows completes the association during
network-connected OOBE. On supported full Windows 11, **Associate** can also request completion.

### Offboarding and reuse

For a pre-associated device, remove the cloud record. An associated device also
holds a local tenant binding in UEFI. Follow the [offboarding procedure](docs/OFFBOARDING.md)
before deleting anything. A [Backend move](docs/OFFBOARDING.md#tenant-move) needs the source record.

### Autopilot v1 transition

A classic registration can coexist with a pre-association. Device Association changes
[which deployment takes precedence during OOBE](docs/FAQ.md#do-i-need-to-delete-the-autopilot-v1-object-before-transitioning-to-device-preparation).

## Requirements

Use physical hardware with TPM 2.0 and UEFI. See [installation](docs/INSTALLATION.md)
and [Microsoft requirements](https://learn.microsoft.com/en-us/autopilot/device-preparation/device-association/requirements).

| Environment | DeviceLink runtime | Pre-associate | Complete locally |
|---|---|---|---|
| Windows 11 AMD64 or ARM64 | Registered Windows runtime, native PowerShell | Yes | Yes |
| AMD64 WinPE | [Supply a compatible Microsoft DLL](docs/INSTALLATION.md#bring-your-own-dll-byo-dll-in-winpe) | Yes | In Windows 11 |
| ARM64 WinPE | [Supply a compatible ARM64 DLL](docs/INSTALLATION.md#arm64-windows-pe) | Yes, Direct DeviceCode | In Windows 11 |

Use native PowerShell on ARM64. The [WinPE support matrix](docs/WINPE-WORKFLOW.md#support-matrix) lists the operations tested on each architecture.

## Common operations

| Task | Command |
|---|---|
| Inspect firmware variables | `Get-WindowsDeviceLinkFirmwareState` |
| Check the local tenant binding | `Get-WindowsDeviceLinkLocalAssociation` |
| Export the Windows-generated CSV | `Get-WindowsDeviceLink -OutputDirectory 'C:\DeviceLink'` |
| Check readiness for explicit completion | `Test-WindowsDeviceLinkPreflight` |

### Azure Function backend

[Configure Azure manually and deploy the versioned Function ZIP](docs/AZURE-BACKEND.md#deployment-status).
Graph credentials stay in Azure. Keep the Function API key out of scripts, logs and deployment images.
The [infrastructure templates](infrastructure/function-app/README.md) are experimental.

## Documentation

[All guides](docs/README.md) · [Command reference](docs/COMMANDS.md) · [Assigned names](docs/ASSIGNED-DEVICE-NAME-PLAN.md) · [FAQ](docs/FAQ.md) · [Get help](SUPPORT.md)

### What WindowsDeviceLink covers

WindowsDeviceLink manages Device Association. Intune manages policy assignment, enrollment,
apps and settings. Classic Autopilot registration has a separate lifecycle.

### Release and support status

This community module is [unsigned](docs/CODE-SIGNING.md) and uses undocumented Windows Runtime
interfaces and Microsoft Graph beta APIs. Review [validation results](TESTING.md) before deployment.

[Contribute](CONTRIBUTING.md) · [Privacy](PRIVACY.md) · [Report a vulnerability privately](SECURITY.md)

### License

[MIT](LICENSE) applies to the project code. Microsoft binaries and services retain their own terms.

[gallery]: https://www.powershellgallery.com/packages/WindowsDeviceLink
[version]: https://img.shields.io/powershellgallery/v/WindowsDeviceLink?label=Gallery&color=CA9937&labelColor=1D344E
[downloads]: https://img.shields.io/badge/dynamic/xml?url=https%3A%2F%2Fwww.powershellgallery.com%2Fapi%2Fv2%2FFindPackagesById%28%29%3Fid%3D%27WindowsDeviceLink%27&query=concat%28substring%28string%28sum%28%2F%2F%2A%5Blocal-name%28%29%3D%27VersionDownloadCount%27%5D%29%29%2C1%2C32%2A%28count%28%2F%2F%2A%5Blocal-name%28%29%3D%27VersionDownloadCount%27%5D%29%3E0%20and%20not%28%2F%2F%2A%5Blocal-name%28%29%3D%27link%27%5D%5B%40rel%3D%27next%27%5D%29%29%29%2Csubstring%28%27unavailable%27%2C1%2C11%2Anot%28count%28%2F%2F%2A%5Blocal-name%28%29%3D%27VersionDownloadCount%27%5D%29%3E0%20and%20not%28%2F%2F%2A%5Blocal-name%28%29%3D%27link%27%5D%5B%40rel%3D%27next%27%5D%29%29%29%29&label=Downloads&color=CA9937&labelColor=1D344E
