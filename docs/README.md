# WindowsDeviceLink documentation

[WindowsDeviceLink](../README.md) / Documentation

[Install](INSTALLATION.md) · [Dashboard](GUI.md) · [PowerShell commands](COMMANDS.md) · [FAQ](FAQ.md) · [Release notes](#release-status)

## Start here

| I want to… | Start with | What to check |
|---|---|---|
| Inspect a Windows 11 PC | [Install the module](INSTALLATION.md) and [check support](../README.md#quick-start) | Native PowerShell and the registered Windows runtime |
| Prepare a device before imaging | [Windows PE](WINPE-WORKFLOW.md) · [ARM64 setup](INSTALLATION.md#arm64-windows-pe) | A compatible runtime DLL and current Windows 11 media |
| Find the right Intune tenant | [Compare Direct and Backend](TENANT-ASSIGNMENT-MODES.md) | Which tenants the lookup can actually reach |
| Pre-associate a device | [Dashboard actions](GUI.md#actions) or [PowerShell](ONLINE-METHODS.md#manual-pre-association) | Confirm the target and read back the cloud record |
| Assign a computer name | [Individual device names](ASSIGNED-DEVICE-NAME-PLAN.md) | Check the assigned name separately from the enrolled name |
| Reuse or transfer a device | [Offboarding](OFFBOARDING.md) or [tenant move](OFFBOARDING.md#tenant-move) | Local firmware, source tenant and MDM enrollment |

![Local identity, pre-association in Intune and local completion in Windows 11](images/device-association-lifecycle.svg)

## Troubleshooting

| Symptom | Where to look |
|---|---|
| The module fails to install or the runtime is unavailable | [Installation troubleshooting](INSTALLATION.md#troubleshooting) · [WinPE runtime](WINPE-WORKFLOW.md#bring-your-own-dll-byo-dll) |
| The WAM sign-in window is missing | [Interactive sign-in](GUI.md#interactive-sign-in-and-windows-web-account-manager) |
| Sign-in succeeds but Intune returns HTTP 401 | [Interactive lookup recovery](GUI.md#http-401-after-interactive-sign-in) · [Graph errors and retries](GRAPH-API-RESILIENCE.md) |
| A tenant lookup returns no record | [Serial-number lookup](ONLINE-METHODS.md#serial-number-lookup-note) · [Multitenant coverage](MULTITENANT-LOOKUP.md) |
| Local and cloud state disagree | [Firmware state](FIRMWARE-STATE.md) · [Local tenant discovery](LOCAL-TENANT-DISCOVERY.md) · [Repair planning](LIFECYCLE-REPAIR.md) |
| Windows setup follows the wrong deployment path | [Classic Autopilot and device preparation](AUTOPILOT-V1-VS-DEVICE-PREPARATION.md) · [OOBE requirements](WINPE-WORKFLOW.md#windows-11-oobe-version-requirement) |

## Technical documentation

### Operator workflows

- [Choose an authentication method](ONLINE-METHODS.md) and [configure a tenant selector](CONFIGURATION.md).
- [Review completion prerequisites](PREFLIGHT-JWT.md) and [inspect tenant-side removal](REMOVE-ASSOCIATION.md).
- [Understand native discovery](DISCOVER-LINK-RESEARCH.md) and its [Windows PE limitations](WINPE-WORKFLOW.md#native-discovery-and-completion-in-windows-pe).

### Azure Function backend

1. Review the [architecture and deployment steps](AZURE-BACKEND.md) and [authentication boundaries](AUTHENTICATION-SECURITY.md).
2. Prepare the [app registration](APP-REGISTRATION.md) and [tenant consent](MULTITENANT-CONSENT.md).
3. Configure the [Function App](BACKEND-CONFIGURATION.md) and [secure the deployment](SECURITY-HARDENING.md).
4. Verify [multitenant lookup](MULTITENANT-LOOKUP.md) before integrating the [reconciliation API](RECONCILE-SCHEMA-v1.md) or [registration webhook](WEBHOOK-SCHEMA-v1.md).

### Project and support

[Get help](../SUPPORT.md) · [Contribute](../CONTRIBUTING.md) · [Privacy](../PRIVACY.md) · [Security reports](../SECURITY.md) · [Signing and provenance](CODE-SIGNING.md)

## Release status

| Version | Highlights |
|---|---|
| [1.2.2](releases/1.2.2.md) | Dashboard scaling on Windows 11, explicit name clearing and WAM session recovery |
| [1.2.1](releases/1.2.1.md) | Change the assigned name after association for the next enrollment |
| [1.2.0](releases/1.2.0.md) | Pre-association in native ARM64 WinPE with a supplied ARM64 runtime |
| [1.1.3](releases/1.1.3.md) | WinPE scaling, Interactive lookup recovery, DeviceCode prompt and Gallery icon |
| [1.1.2](releases/1.1.2.md) | Assigned name display and editing |
| [1.1.1](releases/1.1.1.md) | Maintenance and reliability |
| [1.1.0](releases/1.1.0.md) | Individual device names |
| [1.0.0](releases/1.0.0.md) | First stable release |

[PowerShell Gallery](https://www.powershellgallery.com/packages/WindowsDeviceLink) · [GitHub releases](https://github.com/roryvossepoel/WindowsDeviceLink/releases) · [Unreleased changes](releases/unreleased.md)

For maintainers, see [test results by version](../TESTING.md), the [validation checklist](VALIDATION-CHECKLIST.md) and [release procedure](RELEASING.md).

<details>
<summary>Historical research and preview releases</summary>

[Preview notes](releases/) · [0.10.0 test matrix](TEST-MATRIX-0.10.0.md) · [UEFI lifecycle research plan](NEXT-STEPS-UEFI-ASSOCIATION-LIFECYCLE.md)

</details>
