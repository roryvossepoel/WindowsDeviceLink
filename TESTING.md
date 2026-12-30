# WindowsDeviceLink validation matrix

Last updated on 2026-12-30. See the [validation checklist](docs/VALIDATION-CHECKLIST.md)
for release checks. Each result applies to the tested artifact and environment.

## 1.2.2 clear an assigned name

On 2026-12-30 the operator captured Intune saving an empty individual
assignment on an associated ARM64 Surface. The portal sent
`PATCH /beta/deviceManagement/tenantAssociatedDevices/{associationId}`
with only `{"displayName":""}` and received HTTP 200.

On a Surface Laptop 3, the operator used `1.2.2-clearlab1` in Direct mode
with DeviceCode to set a test name on a pre-associated device. After the
operator erased the name and confirmed **Clear name**, Intune showed an
empty assignment. The dashboard reported **Not assigned**. A later Interactive
lookup showed the same pre-association ID, a known assignment with no name
and unchanged local firmware state (2/4). No enrollment was performed.

On 2026-12-30 the same Surface Laptop 3 ran the staged 1.2.2 module from
[Module CI #613](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/52746547601)
in Backend mode. The deployed 1.2.2 Function package advertised
`ClearAssignedDeviceName`. The operator tested both choices on a
pre-associated test device.

- **No** preserved the assigned test name. A separate backend read confirmed
  the original value before the next attempt.
- **Yes** returned `Success=True`, `Changed=True` and `Status=Verified`.
  **Refresh cloud** showed **Assigned: Not assigned**. An independent read
  after closing the dashboard passed. The assignment was known and empty.
  The tenant, association ID, pre-association time, local link ID and
  firmware state (2/4) stayed the same.

This test did not enroll the device or determine its next Windows name.
Offline tests cover both association states, missing and stale values,
known empty results, WhatIf, backend capability checks and ambiguous writes.
For the procedure,
see [clear an individual assignment](docs/ASSIGNED-DEVICE-NAME-PLAN.md#clear-an-individual-assignment).

## 1.2.2 Interactive recovery

On the same Windows 11 AMD64 device, Interactive lookups returned HTTP 401
while DeviceCode returned HTTP 200. This was reproduced outside the module.
A standalone WAM refresh restored access for the same operator. In a new
process, the enrollment and association reads both returned 200. The GUI
then read the existing association. The cause of the initial refusal is
unconfirmed.

Both WAM previews exercised the module recovery path after a successful
initial read by simulating a 401 locally. WAM renewal and the subsequent
Intune GET were real. The first preview required two sign-ins. With
`wamlab2`, the broker refreshed the session, the account matched and the GET
returned 200 with no prompts. The second preview retained the SDK sign-in
record. A silent sign-in can still depend on the session and tenant policy.

On 2026-12-30 the operator signed in through WAM in Windows PowerShell 5.1
before activating the PIM role. After activation, the staged 1.2.2 module
read the expected association in the same process. An independent GET
returned HTTP 200. No 401 occurred, so this run verified normal access
after activation. It did not trigger automatic recovery.

If a real 401 recurs, record the initial status, recovery message, whether
the identity stayed the same and the result of the automatic retry in the
same process. This remains a follow-up observation for 1.2.2. Exclude
credentials, device codes and identifying details.

## 1.2.2 dashboard scaling

The [1.2.2 update](docs/releases/1.2.2.md) retains the scaling changes from
`1.2.2-dpilab5`. The combined candidate includes the naming and authentication
changes above and has an empty prerelease field.

| Date | Windows 11 device and build | Mode and display | Observation |
|---|---|---|---|
| 2026-12-29 | Surface Laptop (7th Edition), ARM64, `dpilab4` | Live Backend, Function API key, 150% | Local and cloud state loaded. The status text matched the row descriptions and the action captions were readable. |
| 2026-12-30 | Surface Laptop 3, AMD64, `dpilab4` | Offline Backend, 100% | Two of 39 size checks flagged **Copy** and **Clear**. Each needed 64 × 25 px and had 64 × 24 px. No overlap or out-of-bounds findings. |
| 2026-12-30 | Surface Laptop 3, AMD64, `dpilab5` | Offline Direct, 100% | 40 size checks, zero findings. Both Activity buttons measured 25 px high. The window measured 1080 × 820 px at 96 DPI. |
| 2026-12-30 | Surface Laptop 3, AMD64, `dpilab5` | Offline Backend, 100% | The operator reported 39 size checks and zero findings. |

The offline probe uses synthetic data. It does not sign in, contact a tenant
or change device state. To reproduce the two layouts from a source checkout,
run each command separately and close the preview to inspect its summary.

```powershell
.\tests\manual\Test-WindowsDeviceLinkGuiDpi.ps1 -Direct -KeepOpen
.\tests\manual\Test-WindowsDeviceLinkGuiDpi.ps1 -KeepOpen
```

[Module CI #611](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/52701013896)
passed on `43e00b9f` before removal of the suffix. Its Windows PowerShell 5.1
job covered 7 DPI source cases, 105 desktop and 84 WinPE work-area cases,
168 heading checks, 42 status height checks and 84 Activity checks.
See [PR #106](https://github.com/roryvossepoel/WindowsDeviceLink/pull/106)
for checks on the final candidate. The WinPE coverage for this change is
automated. The hardware observations above apply to the listed preview
builds only.

## Assigned name after association

On 2026-12-29, the operator changed **Assigned device name** in Intune for an
**Associated**, **Not enrolled** Surface Laptop (7th Edition). On Windows 11
ARM64, the `1.2.0` dashboard used Direct Interactive authentication with WAM.
**Refresh cloud** returned the new name with `AssignedDeviceNameKnown=True`.
The association ID stayed the same, cloud state remained `Associated` and
local firmware remained `4/4`. No enrolled name was reported.

This covers the portal write and the independent module read for
[#96](https://github.com/roryvossepoel/WindowsDeviceLink/issues/96).

### Individual name and policy template in OOBE

On 2026-12-29, the operator set an individual name and enabled **Apply device
name template** with a distinct prefix on the device preparation policy.
The same associated Surface Laptop (7th Edition) ran Windows 11 ARM64 build
`26300.10251`. The table uses synthetic names.

| Check | Observation |
| --- | --- |
| Configuration before reinstallation | Intune held `LAB-INDIV` as the assigned name. The policy template was `LAB-TPL-%RAND:4%`. |
| Restart of the existing installation already in OOBE | `hostname`, `ActiveComputerName` and `ComputerName` retained the earlier name. |
| Fresh OOBE after a clean OSDCloud installation, before sign-in | `hostname` returned `LAB-INDIV`. Both registry values also matched `LAB-INDIV`. |

The individual name took precedence in this run. The operator stopped before
enrollment. The test does not establish the final managed-device name, explain
why the earlier name persisted or show that reinstallation is required.
See the [read-only checks](docs/FAQ.md#why-does-oobe-still-show-the-old-name-after-a-restart).

### Intune assigned name field

The operator also tested the **Assigned device name** field on the associated,
unenrolled Surface. The portal accepted 16 and 63 characters and prevented
entry of a 64th character. It rejected digits alone and underscores. It
accepted leading, trailing and standalone hyphens. These are portal input
checks. They do not establish which edge cases Windows will apply in OOBE.

After the operator cleared the field and saved, the portal showed an empty
value. **Refresh cloud** in `1.2.0` showed **Assigned: Not assigned** with
`AssignedDeviceNameKnown=True`. The test did not capture how Intune encoded
the clear request. Neither a Graph `null` nor an empty string was verified as
a supported way to clear the name.

### Interactive name update on Windows 11 ARM64

On 2026-12-29, the operator used **Apply name** in the [private naming lab](docs/ASSIGNED-DEVICE-NAME-PLAN.md#associated-devices-in-the-lab)
on the same Surface Laptop (7th Edition). The following evidence uses synthetic
names and omits the account, tenant and device identifiers.

| Check | Observation |
| --- | --- |
| Artifact and route | `1.2.1-namelab1` on Windows 11 ARM64, Direct GUI via `Show-WindowsDeviceLink -Method Interactive` |
| Session immediately before PATCH | `AuthType=Delegated`, `TokenCredentialType=InteractiveBrowser`, `WamEnabled=True` |
| Permission and role | The session included `DeviceManagementServiceConfig.ReadWrite.All`. The operator confirmed that Global Administrator was active through PIM during the write. |
| Change and verification | The initial lookup returned a known name. Updating `LAB-PC-03` to `LAB-PC-04` returned `Success=True`, `Changed=True`, `Status=Verified` and `AssignedDeviceNameKnown=True`. |
| Independent checks | The subsequent online status lookup and the Intune Device Association details both showed the requested name. The tenant and association ID stayed the same. |
| Device state | Cloud and local state remained `Associated`, with firmware `4/4`. Intune still showed **Not enrolled** and **Not yet named** for the enrolled name. |

This confirms a delegated Interactive write on an **Associated** record.
The run did not isolate the minimum role or scopes, establish how consent was
granted, or exercise the Backend application identity. It did not test a
change on an already enrolled device or the next OOBE run.

## Interactive name update on a pre-associated device

The [#97](https://github.com/roryvossepoel/WindowsDeviceLink/issues/97) test
passed on 2026-12-29 using the private `1.2.1-namelab1` dashboard in Direct
Interactive mode on a Surface Laptop 3 running Windows 11 AMD64. Names below
are synthetic. The test used the registered Windows runtime.

| Action | Observed result |
| --- | --- |
| Sign in and check the cloud | Graph returned `NotAssociated`. Local firmware contained the base identity (`2/4`). |
| Pre-associate with `LAB-PC-01` | Registration created a pre-association. The first name PATCH returned a verified result. The dashboard and Intune showed the initial name. |
| Apply name on the existing record | The second PATCH changed `LAB-PC-01` to `LAB-PC-02` with `Success=True`, `Changed=True` and `Status=Verified`. |
| Check independently | A separate `Get-WindowsDeviceLinkStatus -Online -Method Interactive` returned `LAB-PC-02` with `AssignedDeviceNameKnown=True`. Intune confirmed the assigned name and still displayed **Not yet named** for the enrolled name. |

The tenant, serial number, association ID and pre-association timestamp stayed
the same across the name change. The device remained `Pre-associated` with
firmware `2/4`. No local completion, enrollment or OOBE test was performed.

### Permissions and consent

Both PATCH entries and the independent lookup reported `AuthType=Delegated`,
`TokenCredentialType=InteractiveBrowser`, `WamEnabled=True` and the
`DeviceManagementServiceConfig.ReadWrite.All` scope. The log does not identify
the operator's active role or the consent grant. The PIM role confirmed for
the [ARM64 run](#interactive-name-update-on-windows-11-arm64) applies to that run only.

Microsoft [requires admin consent](https://learn.microsoft.com/en-us/graph/permissions-reference#devicemanagementserviceconfigreadwriteall)
for both forms of this permission. In [delegated access](https://learn.microsoft.com/en-us/graph/auth/auth-concepts#access-scenarios),
the signed-in operator also needs access to the target device. The
[Backend](docs/AZURE-BACKEND.md) uses the application permission with its own
identity and consent in each target tenant. See the [separate Backend test](#live-backend-naming-validation).
The [Intune role requirements](https://learn.microsoft.com/en-us/autopilot/device-preparation/device-association/requirements#required-for-managing-associated-devices)
describe general management access. These tests do not establish the minimum
role or permission set for a name change.

## ARM64 WinPE lab and OOBE naming

On 2026-12-29, an operator tested an experimental build on one physical
Surface Laptop (7th Edition) for [issue #74](https://github.com/roryvossepoel/WindowsDeviceLink/issues/74).
These results establish the hardware basis for [1.2.0](docs/releases/1.2.0.md).
The operator did not repeat the hardware run with the final package.

| Stage | Observation |
|---|---|
| Native ARM64 WinPE | The dashboard reported ARM64 PowerShell and `DirectDll` activation. CSV export succeeded. |
| Direct mode with DeviceCode | **Pre-associate** created the record with an assigned name. **Refresh cloud** confirmed the name. **Apply name** changed it on the same association. Graph and Intune showed the updated name. |
| Restart into the existing Windows 11 installation already in OOBE | Intune showed `Associated`, `Not enrolled` and `Not yet named`. The device preparation policy showed `Not assigned`. |
| After the operator assigned a device preparation policy to the device | In Windows OOBE (build 26300.10251), `hostname` returned the updated assigned name. |

The operator confirmed that **Apply device name template** was unset in the
assigned policy and captured the local hostname only after policy assignment.
The [separate comparison with a policy template](#individual-name-and-policy-template-in-oobe)
also stopped before enrollment.
See the [OOBE naming FAQ](docs/FAQ.md#why-does-intune-show-associated-but-not-yet-named) for the checks.

<a id="113-release-preparation"></a>

## 1.1.3 publication and operator checks

Published on 2026-12-28 from [`16cf054`](https://github.com/roryvossepoel/WindowsDeviceLink/commit/16cf05448326526b844923ccf6803fb20fa2f061).
See the [release notes](docs/releases/1.1.3.md) for the behavior each check covers.

| Check | Result |
|---|---|
| Release source | [Module CI #598](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/52328373861) passed the Windows PowerShell 5.1, backend and documentation jobs. |
| [GitHub release](https://github.com/roryvossepoel/WindowsDeviceLink/releases/tag/v1.1.3) | [Release workflow](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/52329156166) succeeded. The public Function ZIP was 97,752 bytes. Its SHA-256 matched the published sidecar. No Function deployment was needed. |
| [PowerShell Gallery](https://www.powershellgallery.com/packages/WindowsDeviceLink/1.1.3) | [Publication](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/52329399747) used the same tag. The feed listed 1.1.3 as the latest stable version. The public 85 × 85 PNG matched the repository icon. |
| [Gallery download](https://www.powershellgallery.com/api/v2/package/WindowsDeviceLink/1.1.3) | The 155,149-byte package matched the feed SHA-512. All 78 module files matched the merged CI package and the staged test build byte for byte. No runtime DLL was included. |
| Clean Gallery installation | `Install-PSResource` and a version-pinned import in an isolated Linux PowerShell 7 session returned 1.1.3 and 23 exported commands. This checks packaging only. A fresh Windows Gallery install and dashboard launch remain unverified. |

<details>
<summary>SHA-256 of the public downloads</summary>

| File | SHA-256 |
|---|---|
| `WindowsDeviceLink.1.1.3.nupkg` | `b66cc09c6aba5ca1fe248913ef5e2c3cc64b3e9e040574a821f5a3ba73f5c5d6` |
| `WindowsDeviceLink-FunctionApp-1.1.3.zip` | `d0a70da4cf4772993d9836177296fad0ab2975e0de700be2f5f4712757973b68` |

</details>

### WinPE layout checks

On 2026-12-28 the operator opened the scaling preview in the installed 1.1.2
module. The dashboard, action buttons, activity log and status bar fit on all
three displays. The two AMD64 laptops included the model on which labels and
buttons had previously been clipped. A third laptop ran ARM64 Windows PE.

These were visual checks of the preview. The runtime DLL was unavailable on
all three devices. No cloud sign-in, runtime operation or OOBE workflow was
validated by these checks. ARM64 Windows PE runtime support remains open in
[issue #74](https://github.com/roryvossepoel/WindowsDeviceLink/issues/74).

### Interactive authentication and automated checks

With the [staged module](https://github.com/roryvossepoel/WindowsDeviceLink/pull/99)
on a supported physical Windows 11 AMD64 device, **Sign in** and a separate
**Refresh cloud** both returned `NotAssociated`. These were successful reads
with no matching record. An SDK sign-in with `Connect-WindowsDeviceLink -UseDeviceCode`
displayed a code and established a delegated `DeviceCode` session.

No live HTTP 401 occurred in these checks. CI covered the bounded Interactive
retry with simulated failures and exercised 84 dashboard DPI and work-area
combinations. The [later Interactive write](#interactive-name-update-on-windows-11-arm64) used a separate private build.
No live device write, tenant move or OOBE rerun is claimed for this release.

### Manual sign-in checks for 1.1.3

Use the staged module in Windows PowerShell 5.1. A VM with a BIOS serial
number can exercise the read-only sign-in and refresh checks even when
`Supported=False`. In that case, verify that **Actions** > **Status** >
**Refresh cloud** is enabled after sign-in and disabled after sign-out.
Device changes and CSV export must stay disabled. A successful cloud check
does not validate the local runtime or a device lifecycle operation.
Keep device codes, tokens and account, tenant and device identifiers out of
test reports.

1. Run `Show-WindowsDeviceLink -Method Interactive`. Select **Sign in**, then
   **Refresh cloud**. Close the GUI and compare the results for the same
   account, tenant and device in PowerShell.

   ```powershell
   $status = Get-WindowsDeviceLinkStatus -Online -Method Interactive
   $status | Select-Object AssociationState, AssociationError
   Get-WindowsDeviceLinkAssociation -Method Interactive -SerialNumber $status.SerialNumber
   ```

2. If a lookup returns HTTP 401 in a verified Interactive session, confirm
   there is at most one new sign-in attempt for that lookup. Use the same
   account if prompted. If access still fails, verify that online status
   reports `AssociationState=Unknown` with an `AssociationError`. Record whether
   the 401 occurred so a normal lookup is not counted as a recovery test.
3. In a fresh session, run `Connect-WindowsDeviceLink -UseDeviceCode` and
   check that the SDK prompt appears before authentication completes.
   Separately check `Get-WindowsDeviceLinkStatus -Online -Method DeviceCode`
   for the native sign-in flow.

## 1.1.2 publication and operator checks

On 2026-12-11, [Module CI](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48770600428),
the [GitHub release](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48775931796)
and [Gallery publication](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48777062894)
succeeded for `2b7e49e`. The operator confirmed the 1.1.2 Gallery installation
and GUI startup. Direct DeviceCode returned a pre-associated record and its
assigned name. **Apply name** remained disabled for the unchanged name.
The [Backend GUI rename check](docs/releases/1.1.2.md#validation-scope) used
the earlier source candidate.

Two separate Interactive observations remain relevant. An initial sign-in could
not obtain a parent window handle. In a separate Graph comparison the profile
request succeeded, while Intune and Autopilot reads returned HTTP 401 with WAM
and succeeded using Device Code. These observations do not establish a root
cause. The [later Interactive write](#interactive-name-update-on-windows-11-arm64) succeeded on a different device and build.

## 1.1.1 release preparation

Prepared on **2026-12-11**. The source manifest reports stable `1.1.1` with an empty
prerelease label. See [1.1.1 release notes](docs/releases/1.1.1.md).

The maintenance implementation from [PR #90](https://github.com/roryvossepoel/WindowsDeviceLink/pull/90)
passed [Module CI #579](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48663203873)
on merged source `f76a52aff975fa466fd999a3a7a4058bb215a66d`. All three jobs succeeded:
documentation checks, PowerShell Backend runtime validation and Windows PowerShell
5.1 regression validation. Regression fixtures cover the corrected tenant, lookup,
registration-conflict, GUI-result, JWT and package-source cases without live tenant
or firmware mutations.

Release preparation changed version metadata and English documentation. The exact
[PR #91](https://github.com/roryvossepoel/WindowsDeviceLink/pull/91) candidate
`d52f98a1b459ceaa26ff4af351420e7f9c2db96f` passed
[Module CI #580](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48671667724).
The final merged publication source `deff6dcd5d169b64ca2463cd84945e0c23133f92`
passed all three jobs in
[Module CI #581](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48672004970)
before publication.

Earlier physical-device evidence remains scoped to its original candidate and
route. No new physical Windows, WinPE, firmware, OOBE or Intune-enrollment test is
claimed for 1.1.1. The actual Gallery 1.1.1 Windows install/import/version and
GUI-startup smoke test remains pending; automated staged-package checks and
downloaded-package comparison do not replace that operator check.

### 1.1.1 publication

Published on **2026-12-11 (Europe/Amsterdam)**. The GitHub release and PowerShell
Gallery publication workflows both succeeded for immutable tag `v1.1.1`, targeting
the exact CI-verified source `deff6dcd5d169b64ca2463cd84945e0c23133f92`.
Publication timestamps below are UTC.

| Publication evidence | Recorded result |
| --- | --- |
| GitHub release/tag | [Create GitHub Release #22](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48672430238) succeeded; [v1.1.1](https://github.com/roryvossepoel/WindowsDeviceLink/releases/tag/v1.1.1) is a published stable release pinned to the source above, neither draft nor prerelease, published at `2026-12-10T23:27:25Z` |
| PowerShell Gallery publication | [Publish PowerShell Gallery #17](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48672903087) succeeded for the same immutable tag |
| Public Function deployment assets | The release ZIP and SHA-256 sidecar downloads returned HTTP 200. The 97,752-byte `WindowsDeviceLink-FunctionApp-1.1.1.zip` contains 17 deployment files; both assets match exact Windows CI artifact `16466614521` byte-for-byte, and the sidecar matches the ZIP digest |
| Independent public Gallery metadata | Official OData feed returned HTTP 200 for [version 1.1.1](https://www.powershellgallery.com/packages/WindowsDeviceLink/1.1.1), with `IsPrerelease=False`, `IsLatestVersion=True` and publication time `2026-12-10T23:30:30.310Z`, as checked on 2026-12-11 (Europe/Amsterdam) |
| Public Gallery package download | The [versioned package endpoint](https://www.powershellgallery.com/api/v2/package/WindowsDeviceLink/1.1.1) returned HTTP 200 and a 150,835-byte nupkg; its SHA-512 matched the official feed |
| Downloaded module contents | Manifest reports version `1.1.1` and 23 exported commands. All 77 staged module files match exact Windows CI candidate artifact `16466759423` byte-for-byte, with none missing or different and no unexpected package files. No DLLs, certificates or local-settings payloads were present |
| Actual Gallery package smoke test | Operator Windows installation, import, version and GUI-startup verification remain pending |

Verified public Function ZIP SHA-256:
`d0a70da4cf4772993d9836177296fad0ab2975e0de700be2f5f4712757973b68`.

Verified public Gallery nupkg SHA-256:
`764939ccb177a85fac4c7b4c32762943d26e17388327f949ba7dac10357a9794`.

These independent feed, download, hash and content checks establish public package
availability and agreement with the exact Windows CI artifacts. They do not replace
the pending operator Windows Gallery-package smoke test. Publishing the Function ZIP
does not deploy it to an Azure Function App; no Azure deployment was performed as part
of this release publication.

## 1.1.0 release preparation

Prepared on **2026-12-10**. The release-preparation manifest reported stable `1.1.0` with an empty
prerelease label. See [1.1.0 release notes](docs/releases/1.1.0.md).

The runtime naming and compatibility evidence below remains tied to its recorded
source candidates, including `76cb86e` and successful CI #566. Release preparation
changes version metadata, documentation and distribution packaging; it does not claim
a new physical-device lifecycle or a published `1.1.0` smoke test. The release-preparation
candidate passed [Module CI #570](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48629370840),
and merged main `743ad14` passed [Module CI #571](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48630201030).
The final publication source `b23a9653f554461bb226c87436df4d7c51f9bb59` passed
[Module CI #573](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48633284805).

Public examples and test fixtures use explicitly synthetic names. The release review
checks source, changes and public descriptions for operational tenant, organization,
municipality, account and device data. Private logs and screenshots are not included.
The actual Gallery `1.1.0` install/import/version and GUI-startup check remains a
post-publication task.

### 1.1.0 publication

Published on **2026-12-10**. The GitHub release and PowerShell Gallery publication
workflows both succeeded for immutable tag `v1.1.0`, targeting source commit
`b23a9653f554461bb226c87436df4d7c51f9bb59`.

| Publication evidence | Recorded result |
| --- | --- |
| Final source CI | [Module CI #573](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48633284805) succeeded on the publication source |
| GitHub release/tag | [Create GitHub Release #21](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48633799074) succeeded; [v1.1.0](https://github.com/roryvossepoel/WindowsDeviceLink/releases/tag/v1.1.0) is published as stable, neither draft nor prerelease |
| PowerShell Gallery publication | [Publish PowerShell Gallery #16](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48634220385) succeeded for the same immutable tag |
| Independent public Gallery metadata | Official feed returned HTTP 200 for [version 1.1.0](https://www.powershellgallery.com/packages/WindowsDeviceLink/1.1.0), with `IsPrerelease=False`, `IsLatestVersion=True` and publication time `2026-12-10T19:58:00Z`, as checked on 2026-12-10 |
| Public Gallery package download | The [versioned package endpoint](https://www.powershellgallery.com/api/v2/package/WindowsDeviceLink/1.1.0) returned HTTP 200 and a 148,357-byte nupkg; its SHA-512 matched the official feed |
| Downloaded module contents | Manifest reports version `1.1.0` and 23 exported commands, including `Set-WindowsDeviceLinkDeviceName`; no DLLs were present. All 76 candidate files were present and byte-identical, with none missing or different |
| Function deployment assets | The downloaded `WindowsDeviceLink-FunctionApp-1.1.0.zip` and SHA-256 sidecar matched the exact build's assets and digest |
| Actual Gallery package smoke test | Operator installation, import, version and GUI-startup verification remain pending |

Verified Function ZIP SHA-256:
`903df171eb89d09e5467a2fb76a56b4f6fe75bddbb3b1c2ca7f43b417b0c77fc`.

Verified public Gallery nupkg SHA-256:
`5640551d93afcf600388c4a55d47081f0cf8089da1d3f59c24a2cb67b3795a35`.
The independent feed, download, hash and content checks establish public package
availability and its agreement with the candidate. They do not replace the operator's
Windows install/import/version and GUI-startup smoke test, which remains pending.
Documentation links in the release description use absolute `v1.1.0` URLs; this
text-only adjustment did not change the tag or release assets.

## Current evidence summary

| Area | Recorded evidence | Remaining current-run evidence |
|---|---|---|
| Direct assigned device names | DeviceCode CLI and GUI naming passed on 2026-12-10. Interactive updates passed on [pre-associated AMD64](#interactive-name-update-on-a-pre-associated-device) and [associated ARM64](#interactive-name-update-on-windows-11-arm64) devices before enrollment. Windows used the individual name in OOBE [without a template](#arm64-winpe-lab-and-oobe-naming) and [with a different template](#individual-name-and-policy-template-in-oobe). | Changes on already enrolled devices and the name after enrollment in the template comparison remain unverified. |
| Backend assigned device names (source candidates) | Runtime candidate `76cb86e` passed CI #566 and the focused 2026-12-10 deployment/catalog, GUI name update, separate read-back and Intune portal checks | Other named lifecycle/Webhook routes retain automated coverage; no fresh Backend OOBE pass is claimed |
| Automated regression and publication | Maintenance CI #579, release-candidate CI #580 and exact publication-source CI #581 passed; stable 1.1.1 GitHub/Gallery publication and downloaded artifacts were independently verified ([evidence](#111-publication)) | Actual Windows Gallery-package smoke check remains pending; publication verification is complete |
| Backend on Windows 11 AMD64 / ARM64 and AMD64 WinPE | Physical-device lifecycle tests recorded below; ARM64 completion uses full Windows | Retest affected paths only after relevant changes; no blanket lifecycle rerun for stable |
| Direct CLI / GUI | Preview lifecycle checks and subsequent source-build tenant switching/sign-out checks passed on 2026-10-02; see the run record below | Earlier app-authentication evidence retained; wider failure/UI coverage remains separately identified |
| Direct JSON configuration | Inline, local file and HTTPS loading passed live; fixed-name, tenant switching and final sign-out behavior validated on source builds | Shared/overridden client routing covered offline; no blanket live authentication rerun |
| Published Gallery installation | Actual stable 1.0.0 Gallery install/import and GUI startup passed on Windows 11 AMD64 | Actual 1.1.1 Gallery Windows install/import/version and GUI startup remain pending; no fresh 1.1.0 pass is claimed and broader lifecycle repetition is not required |

## Assigned device name source-candidate validation

Execution date: **2026-12-10**. These results cover source candidates from
[PR #85](https://github.com/roryvossepoel/WindowsDeviceLink/pull/85), not the published
Gallery `1.0.0` package. Those tested implementation candidates still reported `1.0.0`;
the subsequent 1.1.0 release-preparation manifest reported `1.1.0`.
Evidence consists of operator-provided output, private screenshots and explicit
operator confirmation. The documentation editor did not execute the hardware tests.

| Field | Recorded evidence |
| --- | --- |
| Environment | Physical Microsoft Surface Laptop 3, Windows 11 AMD64 |
| New naming route | Direct delegated DeviceCode, CLI and GUI |
| Automated implementation candidate | Head `141fed22fcad759954257b305919f05fbb147d03`; all jobs passed in [Module CI #561](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48597709379) |
| Artifact | [Staged source candidate](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48597709379/artifacts/16429554633), subject to CI retention |
| Public evidence | Sanitized descriptions only; actual device/tenant identifiers, authentication codes and screenshots remain private |

| Live scenario | Result |
| --- | --- |
| Existing-record Graph PATCH/GET | Delegated update persisted and the portal showed the assigned name |
| Module lookup and standalone name update | `Success=True`, `Status=Verified`, `Changed=True`, exact requested name and `AssignedDeviceNameKnown=True`; portal agreed |
| GUI **Apply name** | Existing pre-association updated; final idle GUI showed the requested name and cleared input |
| Cloud removal and fresh lookup before the registration test | Removal reported success; separate refresh showed `AssociationPresent=False` and no association ID |
| GUI **Pre-associate** with a supplied name | Registration verified as pre-associated, name verified in Graph, input cleared and final portal/GUI agreed |
| Windows name after OOBE | Operator explicitly reported success for the earlier tested route; no independent hostname capture and no repeat after the final re-registration |

The last re-registration returned the same association ID as before removal.
The confirmed absence, refreshed pre-association timestamp and verified assigned
name establish the observed result; a newly generated ID is not an acceptance criterion.
The final portal screenshot still showed pre-associated and not enrolled. It is not
evidence of an additional completed OOBE run.

Two HTTP 504 responses during the earlier standalone test recovered through the
existing GET retry behavior. The final result was verified; no repeated name PATCH
is inferred from those read-retry messages.

A GUI confirmation-string fix at `141fed22` restores the displayed tenant ID by
bracing a PowerShell variable before an adjacent question mark. The target checks
and actual write parameters already used the tenant value. Existing DeviceCode GUI
responsiveness/log-copy behavior while waiting for authentication was left unchanged
at the operator's request.

Automated naming, public-contract, GUI, authentication, documentation and backend
regressions passed on the implementation head above. Documentation-only follow-up
commits run the normal CI gates again; they do not require repeating these live
scenarios. This Direct run does not claim separate live module Interactive, Backend/
application naming, ARM64 or WinPE naming, clearing, post-association rename, atomic
import naming, or policy-template precedence. The
[assigned-name guide](docs/ASSIGNED-DEVICE-NAME-PLAN.md) describes the implemented scope.

## Assigned names across all supported routes

The 1.1.0 implementation extends the same naming contract to Backend CLI/GUI and
the Function/Webhook API. The earlier Direct live evidence above remains tied to
its recorded test route. The focused live Backend test below additionally verifies
name writing and read-back through the deployed Function App's application identity.

| Route / boundary | Automated coverage |
| --- | --- |
| Direct Interactive and DeviceCode | Existing assigned-name, authentication and GUI suites remain enabled |
| Backend standalone name command | Target/serial/name proof, capability guard, WhatIf, verified/no-op/unverified result |
| Backend tenant assignment | New, same-tenant reuse, Move and Repair with optional names; preserve verified lifecycle on name failure |
| Backend initialization | Requested name must verify before local completion |
| Reference Webhook registration | Capability check before registration, explicit/default target and exact name result verification |
| Function API | Real handler code with mocked HTTP; name-only, registration and reconcile naming, authorization, identity/state guards and read-back |
| Backend authentication | Certificate and client-secret profiles exercised by the Function runtime harness; no real Graph tokens requested |
| GUI | Capability/tenant/state enablement, mode-specific routing, stale-input handling and completion gating |
| Compatibility | Old backend rejected before a named mutation; callers omitting names keep their previous behavior |

The tests are `Assigned-Device-Name-Validation.ps1`,
`Backend-Assigned-Name-Validation.ps1`, `Azure-Backend-Runtime-Validation.ps1`,
`Azure-Backend-Contract-Validation.ps1` and `Gui-Contract-Validation.ps1`, plus the
existing module/authentication/regression gates in CI. The candidate must pass the
complete workflow before release. A separate Function App artifact preserves the
`host.json`, function directories and `shared` helpers for deployment.

### Existing backend and configuration compatibility

The initial 2026-12-10 operator deployment succeeded and exposed the new name Function, but
the first backend catalog request returned HTTP 500. The deployment retained the
original `WINDOWSDEVICELINK_ALLOWED_TENANTS`, `WINDOWSDEVICELINK_TENANT_NAMES_JSON`,
`WINDOWSDEVICELINK_CLIENT_ID`, certificate and API-key settings. Structured JSON was
absent. This was a configuration-compatibility failure. The corrected deployment's
successful catalog load and naming test are recorded below.

The corrected Function supports those original settings without mutation or migration.
`Backend-Legacy-Configuration-Runtime-Validation.ps1` exercises actual handlers with
synthetic original settings and mocked external HTTP. Configuration tests cover
allowlist preservation, certificate precedence, optional default handling and explicit
JSON precedence, including invalid-JSON failure without fallback.

`Backend-Legacy-Compatibility-Validation.ps1` exercises the current module against
the `v0.10.1-preview1` API 1.0 contract: the four original capabilities and no assigned
name fields. Existing operations remain available; an explicit name request is
rejected before mutation. GUI tests also keep unnamed actions available when the
optional naming capability is absent.

These automated checks establish compatibility with the original settings and older
backend contract. The live results below establish that the deployed configuration
works; the logs do not independently identify which setting format is active.

### Live Backend naming validation

Execution date: **2026-12-10**. The operator redeployed the corrected Function package
from runtime candidate `76cb86e33c1c1add0afff351bb27d885181f68fd`, which passed
[Module CI #566](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48621597282).
The [Function App artifact](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48621597282/artifacts/16440263854)
is subject to CI retention. Evidence consists of operator-provided output and private
screenshots; no live identifiers or screenshots are retained here.

| Live boundary | Recorded result |
| --- | --- |
| Deployment, configuration and catalog | Backend GUI startup succeeded and loaded the authenticated three-tenant catalog; the initial catalog HTTP 500 was resolved |
| Initial lookup | Found the existing pre-associated record and its known assigned name |
| Backend GUI **Apply name** | Invoked `Set-WindowsDeviceLinkDeviceName` through the Backend route; `Success=True`, `Changed=True`, `Status=Verified`, the previous name was reported, and the requested replacement exactly matched `AssignedDeviceName` with `AssignedDeviceNameKnown=True` |
| Separate subsequent status read | Returned the new known assigned name, the same association ID and pre-association timestamp, and the unchanged pre-associated state; local firmware state remained `2/4` |
| Independent Intune device-details check | Portal showed the requested replacement assigned name; the device remained **Not enrolled**, with enrolled-device name **Not yet named** |

This completes the focused live deployment/configuration/catalog/name-write/read-back
and portal check using the configured application identity and one selected tenant.
No additional repetition of that check or the complete device lifecycle is required.
Other named Backend lifecycle and Webhook routes retain automated coverage; this run
does not add live Move, Repair, Webhook or fresh OOBE evidence. Separate live module
Interactive, ARM64 and WinPE naming runs remain unclaimed. The automated credential
profile coverage above is not relabeled as live validation of both profile types.

## Published 1.0.0 Windows 11 AMD64 smoke test

Execution date: **2026-10-02**. The operator installed and imported the actual stable
PowerShell Gallery package `1.0.0` on the same physical Windows 11 AMD64 Surface Laptop 3
used for the focused release validation. The module opened successfully and the window
title displayed **WindowsDeviceLink 1.0.0** without the Preview label. Initial local
refresh completed with the expected base identity `2/4`; Direct Interactive was signed
out and the cloud card correctly showed Not checked.

The screenshot used for confirmation contains device identifiers and remains private.
No new cloud authentication, registration, removal or firmware mutation was performed
for this final package smoke test. Those behaviors retain the evidence recorded below.

| Release evidence | Result |
|---|---|
| Stable source and tag | GitHub-verified main commit `d9aa44fb3cb2418474832b355df8c95720c80e6e`; immutable tag `v1.0.0` |
| Module CI | Passed on the exact final main commit |
| GitHub release | Published as stable, not prerelease |
| PowerShell Gallery | Version `1.0.0` published with `IsPrerelease=False` |
| Actual Gallery package | Installed/imported successfully; GUI startup and stable title verified |

## Published 0.12.1-preview1 Windows 11 AMD64 validation

Execution date: **2026-10-02**. These results consolidate operator-provided screenshots,
CLI output and explicit pass confirmations from the live session. They are not tests
executed by the documentation editor. Private screenshots, payloads and device/tenant
identifiers are deliberately not copied into this public record.

| Field | Evidence |
|---|---|
| Artifact | Actual PowerShell Gallery package `0.12.1-preview1`; manifest version `0.12.1` |
| Source | `8237dda9fc9ed517a1dcccd43ca64fdf4159d256`, tag `v0.12.1-preview1` |
| Device | Physical Microsoft Surface Laptop 3, Windows 11 AMD64 |
| Host | Native Windows PowerShell 5.1, elevated for firmware operations |
| Runtime | System `Windows.Management.Service.dll`, version `10.0.26100.8875`, `RegisteredWinRT` |
| OS build | Not separately captured in this consolidated run record; the DLL version is not the OS build |
| Routes | Direct GUI Interactive and DeviceCode; Direct CLI local and explicit-tenant Interactive |
| Automated gates | [Module CI](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/36975196204), [GitHub release](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/36979932843), [Gallery publication](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/36980090659): success on this source commit |

### GUI results

- Gallery installation/import and GUI startup with the expected preview version passed.
- Interactive sign-in, cloud refresh, session reuse, sign-out/re-sign-in and cancelled
  sign-in followed by a successful retry passed.
- DeviceCode sign-in, cloud refresh, session reuse and sign-out/re-sign-in passed.
  DeviceCode expiry was not exercised in this run.
- DeviceCode pre-association produced cloud `preassociated` with local base firmware
  `2/4`; completion produced cloud `associated` and local firmware `4/4` with the same
  cloud Association ID.
- Cloud-only removal succeeded; a separate refresh confirmed absence while local
  associated firmware remained `4/4`.
- Signed-out DeviceCode local reset, without a cloud check, showed the warning and
  changed `4/4` to a new base `2/4` identity after local refresh.
- Default `Show-WindowsDeviceLink` (Interactive, signed out) showed the local-only
  warning and reset an existing `2/4` identity to a new `2/4` identity after refresh.
  A separate offline Interactive `4/4` source-state test is not claimed here.
- The operator also confirmed direct Associate from base identity, combined
  offboarding, and CSV export while signed out. Those cases were reported as passed;
  their raw outputs are not retained in this record.

The administrator guidance and reset cancellation behavior were visually/operator
validated earlier in the same session on the source candidate before Gallery
publication. Default **No**, cancellation, failed reset, busy-state handling and
Backend cloud-known-absent gating also have automated GUI contract coverage. The
default keyboard focus was not independently established by the screenshots.

### CLI results

| Scenario | Observed result |
|---|---|
| Local identity and status | Same Link ID as GUI; base `2/4`; `CloudChecked=False`; no identity/firmware errors |
| Explicit-tenant Interactive status | `CloudChecked=True`, `AssociationPresent=False`, `NotAssociated`; repeated query reused the session |
| `Register-WindowsDeviceLink` | Registration returned `preassociated`; independent status lookup returned the same Association ID; local state stayed `2/4` |
| `Complete-WindowsDeviceLinkAssociation` | `Changed=True`, `AssociatedLocally`, firmware `4/4`, JWT `Valid`, `IdentityMatch=True`, native error `0x00000000` |
| Repeat completion | `Changed=False`, `AlreadyComplete=True`; no new native configure operation, retry, cleanup or reboot |
| Cloud verification after completion | `associated`, same Association ID, firmware `4/4`, no association error |
| Removal by Association ID | `Removed=True`; independent lookup confirmed `NotAssociated` while local firmware remained `4/4` |
| Local reset with `-Confirm:$false -PassThru` | All four variables removed and verified absent; each `Present=False`, size `0`, Win32 `203` |
| Repeat reset, with and without `-PassThru` | No firmware state present; no removal action; remained `0/4` |
| Local status after reset | New Link ID and base `2/4`; JWT variables absent; `CloudChecked=False`; no errors |

JWT `Valid` here describes the module's structure/time/identity checks.
`SignatureValidation=NotPerformed` was reported; cryptographic signature verification
is not claimed. Native configuration took 21.6 seconds in this run; the total command
time included the human confirmation wait and is not a configuration benchmark.

The firmware timestamp changed during completion while the Link ID stayed the same.
`FirmwareCreationTimeUtc` must therefore not be presented as an immutable original
identity creation time. It remained distinct from the per-payload timestamp.

During Interactive testing, passkey selection also failed independently in Edge and
Chrome. Restarting Windows restored the dialog and authentication succeeded. The root
cause was not established; no WindowsDeviceLink code fix is inferred from that recovery.

### Scope and remaining evidence

This run does not certify every architecture, tenant configuration or failure mode.
Subsequent configuration loading, fixed-tenant and switching evidence is recorded
below. Earlier app-authentication evidence is retained without a blanket rerun. Earlier Backend,
ARM64, WinPE and OOBE evidence below remains applicable to its recorded builds; those
complete lifecycles are not being repeated solely to remove the preview label.

The first live inline single-tenant Configuration check subsequently failed on the
published 0.12.1-preview1 package: the signed-out GUI showed "Determined by sign-in"
instead of the configured fixed tenant name. The GUI's conditional assignment allowed
a one-entry catalog to become a scalar, so its PowerShell 5.1 Count check did not select
the fixed tenant. The correction captures the entire conditional output as an array;
the regression test now executes that production loading statement instead of injecting
an already normalized array. The corrected source build at
`3aa88cc4d570cb48e50e366a3c240d9cd41e634d` subsequently passed the live inline fixed-tenant
check: the configured name persisted before sign-in, after successful Interactive
sign-in/cloud lookup, and after sign-out. Sign-out cleared the account and disabled
cloud actions; the last cloud result and its check time remained displayed.
The published preview does not contain this correction.

The same source build loaded a two-tenant inline configuration and successfully
signed in and queried the first tenant with the selector locked. The next step found
a second defect: sign-out cleared authentication but left the selector disabled.
The sign-out handler now restores the complete idle UI state. A regression check
executes the production sign-out, authentication-clear and idle-state functions for
Interactive and DeviceCode, with visible and hidden selectors. The second-tenant
Interactive sign-in and lookup passed after a Refresh local workaround on the earlier
source build. Source commit `f5f99633ca25c8fe58db5f04f6d6de865f6c5890` then passed the
live sign-in/lookup/sign-out check: the dropdown was enabled immediately after sign-out.

The operator requested a clearer signed-out cloud display after observing the retained
last result. Sign-out now discards the cached cloud association and resets all four cloud
card values and tooltips to Not checked, while preserving the selected target and local
state. Regression coverage checks this for Interactive and DeviceCode. The live
Interactive check on source commit `b1861088304bdbab3d47450f36508065676188af` passed:
all four cloud-card values returned to Not checked, the account was cleared and the
selector was enabled. Historical activity-log entries remain.

The subsequent operator-requested refinement also resets a multi-tenant selector to
Select target tenant... and its tenant scope to Not selected on sign-out. A fixed
single tenant is preserved. The regression test checks that the effective selected
tenant is empty after multi-tenant sign-out for both Interactive and DeviceCode.

### Subsequent source-build configuration and sign-out validation

On 2026-10-02, the operator tested immutable source commit
`de82a23e87b1256c7a3ccead6cc36e1c7779bc78` (merged through PR #68; still displaying
`0.12.1-preview1`, but not the published Gallery artifact):

- Inline two-tenant configuration loaded, and Interactive sign-out cleared the account
  and cloud card, unlocked the selector and returned it to Select target tenant....
- Interactive switching and cloud lookup succeeded in both directions across the
  session. Some attempts failed as described below; an uninterrupted round trip is
  not claimed. After restarting Windows, the operator confirmed first-tenant sign-in,
  sign-out and second-tenant sign-in succeeded on this unchanged source build.
- Local JSON file loading displayed both configured tenants (load/display check only).
- HTTPS loading of the commit-pinned `configuration-multiple.example.json` displayed
  Tenant Alpha and Tenant Beta. These fictional tenants were not used for sign-in.
- DeviceCode sign-in followed by sign-out passed: signed-out status, cleared account,
  cloud card Not checked and selector reset to Select target tenant.... No device
  registration, removal or firmware reset was repeated for this UI check.

During the Interactive switching investigation, Graph authentication reported
`InteractiveBrowserCredential authentication failed: User canceled authentication`
despite the operator not intentionally cancelling. A fresh PowerShell session still
reproduced the GUI failure. A separate raw Graph 2.41.0 sign-in test succeeded for both
tenants; a Microsoft sign-in page also showed a passkey sign-in failure. The GUI switch
succeeded after a Windows restart. This supports an authentication-environment issue
as a hypothesis, but does not establish the root cause or prove the GUI uninvolved.
No authentication code change or automatic retry was introduced to mask the failure.

The operator reconfirmed that own app registrations, including certificate-based
authentication, were tested in an earlier phase. That operator-reported historical
evidence is retained; those authentication tests are not repeated solely for stable.
The exact earlier artifact and shared/per-tenant Direct JSON combinations were not
re-established in this follow-up. Current Direct GUI clientId precedence and routing
have automated coverage, not a newly claimed live custom-app pass. Certificate-based
app-only authentication is distinct from current delegated Direct GUI authentication.
A further live custom-app routing check is deferred unless a relevant change or
concrete regression warrants it; it is not a stable release gate.

Do not treat the [historical 0.10 test plan](docs/TEST-MATRIX-0.10.0.md) as the current
authentication matrix. Current Direct authentication is Interactive or DeviceCode;
certificate/client-secret authentication belongs to the backend's Graph connection.

The primary Windows Autopilot Device Preparation Device Association workflow has been validated on physical AMD64 hardware across Windows 11 and AMD64 Windows PE. The full-Windows workflow has also been validated end to end on physical ARM64 hardware through the registered system runtime. See the separate [ARM64 WinPE results](#arm64-winpe-lab-and-oobe-naming). Use native PowerShell on ARM64.

## Confirmed direct functionality

| Area | Windows 11 | Windows PE |
|---|---:|---:|
| Runtime support detection | Pass | Pass |
| DeviceLink generation | Pass | Pass |
| Graph pre-association | Pass | Pass |
| Duplicate / HTTP 409 handling | Pass | Pass |
| Native `.devicelink.csv` generation | Pass | Pass |
| CSV accepted by Intune | Pass | Pass |
| Export to directory / root | Pass | Pass |
| Device-code authentication | Pass | Pass |
| Device Association lookup: no match | Pass | Pass via status lookup |
| Device Association lookup by serial number | Pass | Pass via status lookup |
| Device Association lookup by association ID | Pass | Not repeated |
| Device Association removal by serial number | Pass | Pass |
| Device Association removal by association ID | Pass | Not repeated |
| `Get-WindowsDeviceLinkStatus` local status | Pass | Pass |
| `Get-WindowsDeviceLinkStatus -Online` with preassociation | Pass | Not repeated |
| `Get-WindowsDeviceLinkStatus -Online` with association | Pass | Pass |
| `Test-WindowsDeviceLinkHealth` local | Pass | Pass |
| `Test-WindowsDeviceLinkHealth` online associated | Pass | Pass |
| `Initialize-WindowsDeviceLink` LocalOnly -> Preassociated | Pass | Not repeated |
| `Initialize-WindowsDeviceLink` preassociated idempotency | Pass | Not repeated |
| `Initialize-WindowsDeviceLink` associated idempotency | Pass | Pass |
| `Get-WindowsDeviceLinkFirmwareState` | Pass | Pass |
| Firmware timestamp, whole seconds | Pass | Pass-compatible parser |
| Firmware timestamp, fractional seconds | Pass | Pass |
| Firmware reset operation | Pass | Pass |
| Firmware reset `-WhatIf` | Pass | Pass |
| Post-reset firmware verification | Pass | Pass |
| Post-reset reboot remains 0/4 until DeviceLink identity retrieval | Pass | Not repeated |
| New base identity materialized by DeviceLink retrieval after reset | Pass | Pass (identity created after WinPE reset) |
| Published PSGallery package import (0.4.4-preview1) | Pass | Pass |
| Published package support probe (0.4.4-preview1) | Pass | Pass with user-supplied DLL |
| Published package firmware read (0.4.4-preview1) | Pass | Pass |
| Published package local status (0.4.4-preview1) | Pass | Pass |
| Published package online associated health (0.4.4-preview1) | Pass | Pass |

## 0.4.4 command-boundary, Device Association, health and initialization validation

`0.4.4-preview1` separates the local DeviceLink identity from tenant-side Device Association state and adds combined status, health classification and safe idempotent initialization.

The intended command boundaries are:

```text
Get-WindowsDeviceLink
    local DeviceLink identity only

Get-WindowsDeviceLinkFirmwareState
    local UEFI state only

Get-WindowsDeviceLinkAssociation
    tenant-side Intune/Graph Device Association only

Get-WindowsDeviceLinkStatus
    combined diagnostic view; local by default, cloud only with -Online

Test-WindowsDeviceLinkHealth
    classifies a status object without changing state

Initialize-WindowsDeviceLink
    safe orchestration; creates a missing preassociation only for validated LocalOnly state
```

### Physical Windows 11 validation

Validated on physical AMD64 Windows 11 devices, including OOBE:

- `Get-WindowsDeviceLink` returned the local identity without authentication or Graph activity;
- the former `Get-WindowsDeviceLink -Online` parameter is no longer present;
- Device Association lookup returned no result before registration;
- `Register-WindowsDeviceLink -Method DeviceCode` created a `preassociated` record;
- `Get-WindowsDeviceLinkAssociation` returned that record by serial number and association ID;
- `Get-WindowsDeviceLinkStatus` returned runtime, local identity and firmware state without cloud authentication;
- a base/preassociated local identity showed two of four known firmware variables present;
- `Get-WindowsDeviceLinkStatus -Online` correlated the same local identity with the tenant-side `preassociated` record;
- `Test-WindowsDeviceLinkHealth` classified local 2/4 state without cloud lookup as `LocalBaseIdentity`;
- the same local 2/4 state with a confirmed absent tenant association was classified as `LocalOnly`;
- `Initialize-WindowsDeviceLink -WhatIf` on `LocalOnly` reported `Action=Register` and `Changed=False`;
- a real initialization transitioned `LocalOnly` to `Preassociated` and verified the result through the read path;
- an already preassociated device returned `Action=None`, `Changed=False`, `BeforeState=Preassociated`, `AfterState=Preassociated`;
- an associated device with 4/4 firmware returned `Action=None`, `Changed=False`, `BeforeState=Associated`, `AfterState=Associated`;
- DeviceCode initialization reuses one access token for lookup, registration where required, and verification.

### Physical AMD64 WinPE validation for 0.4.4

The same physical associated Dell device was validated first in Windows 11 OOBE and then in AMD64 WinPE.

Validated in WinPE:

- `Test-WindowsDeviceLinkSupport` reported `Environment=WindowsPE`, `Architecture=AMD64`, `Supported=True`, `DllSource=Bundled` and `ActivationMode=DirectDll` when a compatible runtime DLL was supplied;
- `Get-WindowsDeviceLinkFirmwareState` returned all four known firmware variables as present;
- `Get-WindowsDeviceLinkStatus` worked fully locally in WinPE with `DeviceLinkPresent=True`, `FirmwareStateComplete=True`, `FirmwareVariablesPresent=4/4`, `CloudChecked=False`;
- local health was classified as `LocalCompleteFirmwareState` with informational severity;
- `Get-WindowsDeviceLinkStatus -Online -Method DeviceCode` successfully correlated the WinPE identity with the existing tenant-side Device Association;
- online health returned `State=Associated`, `CloudChecked=True`, `AssociationPresent=True`, `AssociationState=associated`, `FirmwareVariablesPresent=4/4` and no association error;
- `Initialize-WindowsDeviceLink -Method DeviceCode` on the already associated device returned `Action=None`, `Changed=False`, `BeforeState=Associated`, `AfterState=Associated` and performed no registration or firmware change;
- one DeviceCode sign-in was used for the initializer operation.

No tenant IDs, serial numbers, Link IDs, SMBIOS UUIDs, association IDs or device-code values from the live validation are retained in this document.

### Physical ARM64 Windows 11 validation recorded for 0.12

Validated with native ARM64 Windows PowerShell 5.1 on a physical ARM64 Windows 11 device using the architecture-matching registered system runtime:

- support detection reported `Environment=Windows`, `Architecture=ARM64`, `Supported=True`, `DllSource=System` and `ActivationMode=RegisteredWinRT`;
- local DeviceLink identity retrieval and native `.devicelink.csv` export succeeded;
- backend tenant lookup and pre-association succeeded from a base identity with two of four firmware variables present;
- native association completion succeeded and produced a valid, identity-matching association JWT with all four firmware variables present;
- local and cloud refresh both returned the expected associated state;
- cloud-only removal preserved the complete local firmware state;
- local-only reset returned the device to a two-variable base identity;
- combined cloud and local offboarding returned the device to base identity with no tenant-side association;
- reassignment, pre-association and association against another configured tenant completed successfully;
- the operator GUI displayed `Windows 11 (ARM64)` and maintained correct action states throughout the lifecycle.

The same ARM64 device was also checked from x64-emulated PowerShell. That path is deliberately rejected because the architecture-mismatched native runtime fails with `0x800700C1`. ARM64 support therefore requires a native ARM64 Windows PowerShell process. ARM64 WinPE and direct ARM64 DLL activation were not enabled or claimed by this work.

No tenant names or IDs, profile names, serial numbers, Link IDs, SMBIOS UUIDs or association IDs from the live ARM64 validation are retained in this document.

## Health regression validation

The hardware-independent health regression suite was run successfully under Windows PowerShell 5.1.

Validated classifications include:

- Unsupported;
- IdentityUnavailable;
- FirmwareUnavailable;
- CloudUnknown;
- FirmwareStateUnknown;
- NoFirmwareState;
- IncompleteFirmwareState;
- LocalBaseIdentity;
- LocalCompleteFirmwareState;
- LocalOnly;
- CloudAssociationMissingWithCompleteFirmware;
- Preassociated;
- PreassociatedUnexpectedFirmwareState;
- Associated;
- AssociatedIncompleteFirmwareState;
- UnclassifiedAssociationState.

The suite also validates invariants preventing incomplete associated firmware from being reported as healthy `Associated`, and preventing cloud lookup failures from being interpreted as `LocalOnly`/`NotAssociated`.

## Online method validation

The `0.4.4-preview1` API places authentication on explicit tenant-side operations rather than on `Get-WindowsDeviceLink`.

The parameter regression suite passed, including validation that:

- `Get-WindowsDeviceLink` no longer accepts `-Online`;
- webhook registration requires `WebhookUri` and rejects cloud-only authentication inputs;
- delegated `Interactive` and `DeviceCode` authentication can omit `TenantId`; `DeviceCode` defaults to the `organizations` authority;
- Device Association lookup requires exactly one selector;

The current Direct surface supports Interactive and DeviceCode only. Backend and low-level Webhook use API authentication. App-only and public AccessToken routes are rejected; internal delegated token reuse remains covered by regression tests.

Backend configuration regression tests cover a shared multitenant application profile,
separate certificate/client-secret profiles, tenant-specific token acquisition, and a
Move whose source and target use different profiles. Live validation is required only
for the shared multitenant application route; isolated per-tenant applications are
validated with mocked identity and Graph transports.



## Operator GUI validation

`Show-WindowsDeviceLink` has been exercised on physical AMD64 and ARM64 Windows 11,
and on AMD64 Windows PE hardware. Backend mode was validated through a real Function
deployment with an authenticated multitenant catalog.

Validated GUI behavior includes:

- startup on full Windows without materializing a new DeviceLink identity implicitly;
- module version and Preview status in the window title;
- Windows 11 environment display;
- local firmware / tenant-correlation display;
- tenant selector with friendly names (the new Configuration schema still needs live UI validation);
- default `Interactive` authentication and alternate `-Method` contract;
- online cloud-state refresh;
- CSV export;
- pre-association;
- association with live Information-stream progress;
- cloud-only offboarding;
- local-only firmware reset;
- fail-safe full offboarding that verifies cloud state before local reset;
- consistent disabled action state while operations are running;
- activity logging and clear action;
- compact full-Windows layout with conditional outer scrolling;
- native Windows confirmation dialogs.

The hardware-independent `Gui-Contract-Validation.ps1` suite validates export, authentication defaults, tenant-selector contract, WinPE guardrails and delegation to existing public cmdlets.

### Windows PE GUI validation

Validated on physical AMD64 Windows PE:

- GUI startup with WinForms available;
- explicit administrator-supplied `Windows.Management.Service.dll` activation;
- local refresh and backend Device Association lookup;
- DeviceLink CSV export;
- backend pre-association and verified tenant reassignment;
- **Associate** visible but disabled because device-side completion belongs to
  full Windows/OOBE;
- cloud-only offboarding;
- local firmware reset;
- combined cloud and local offboarding;
- automatic action-state refresh after each operation.

The default Direct-mode authentication in Windows PE is `DeviceCode`, not
`Interactive`. Broader Direct-mode GUI authentication testing is tracked separately
from the focused `0.12.0-preview1` release gate.

The GUI must remain usable when the DeviceLink runtime is unavailable: runtime-dependent actions are disabled and the blocking reason is surfaced through Activity/tooltips rather than terminating the dashboard.

## Local tenant discovery validation

Validated on a physical Microsoft Surface Laptop 3 running AMD64 Windows 11.

The public `Get-WindowsDeviceLinkLocalAssociation` command was exercised across the lifecycle and confirmed to remain fully local (`CloudChecked=False`).

Observed sequence:

- associated `4/4`: current-LinkId registry `TenantIdHint` and JWT `tenantId` both present and equal -> `CorrelatedLocalSources`;
- cloud Device Association deleted while UEFI remained `4/4`: local tenant ID remained readable;
- UEFI reset to `0/4`: old registry hints remained but no tenant was selected because no current LinkId existed;
- new base identity materialized to `2/4`: no matching current-LinkId TenantIdHint existed and local tenant remained unavailable;
- Graph preassociation alone: still no current-LinkId TenantIdHint;
- read-only native discovery: wrote the current-LinkId `TenantIdHint` and `DiscoveryUrl` while firmware remained `2/4`;
- association completion: JWT variables returned and the JWT `tenantId` again matched the registry hint.

The hardware-independent `Local-Association-Validation.ps1` regression suite passed for matching sources, registry-only, JWT-only, conflict and unavailable states. The conflict path returns no selected TenantId.

Independent online JWT validation research confirmed structural/time/device correlation but did not locate a published signing key for the observed `DeviceTag_<guid>` issuer; signature verification therefore remains `NotPerformed`.
## Firmware lifecycle validation

Validated UEFI namespace:

```text
{B3DE75DA-819C-4FD5-9F01-C3D49E8CBBD7}
```

Validated variables:

```text
DeviceLinkId
DeviceLinkJwtCompressed
DeviceLinkJwtLastWrite
DeviceLinkCreationTimeUtc
```

The raw `DeviceLinkJwtCompressed` value is treated as sensitive and must not be logged or published.

### Observed states

- Clean baseline: all four variables absent.
- After DeviceLink generation: `DeviceLinkId` and `DeviceLinkCreationTimeUtc` present; JWT variables absent.
- After preassociation: same local base identity state; JWT variables still absent.
- Associated Windows device: all four variables present.
- Server-side association removal: local firmware state remains until explicitly reset.

### DeviceLinkCreationTimeUtc format

Live validation established that `DeviceLinkCreationTimeUtc` is a UTF-8 ISO-8601 UTC timestamp. At least two representations have been observed on physical hardware:

```text
2026-09-06T12:22:51Z
2026-09-15T07:48:22.972Z
```

The first observed representation was 20 bytes and used whole seconds. A second associated Dell device exposed a 24-byte value with milliseconds. The 0.4.4 parser accepts both whole and fractional seconds.

The fractional-seconds parser was explicitly revalidated in a fresh AMD64 WinPE PowerShell 5.1 session. `DecodedValue` returned the exact UTC text and `ParsedUtc` returned the parsed UTC `DateTime`. `DecodedValue` remained empty for `DeviceLinkId`, `DeviceLinkJwtCompressed` and `DeviceLinkJwtLastWrite`.

`PayloadCreationTimeUtc` is separate: it belongs to the newly generated DeviceLink payload and changes between payload generations. The firmware creation timestamp remains stable across those generations. The module therefore exposes the two concepts separately.

### AMD64 WinPE lifecycle

Validated in WinPE:

1. read clean firmware state;
2. generate DeviceLink;
3. verify base identity variables appeared;
4. create Graph preassociation;
5. remove the server-side association;
6. reset local DeviceLink firmware variables;
7. verify all four variables absent afterward.

### Full Windows reset and identity materialization

A controlled end-to-end offboarding test established the post-reset behavior more precisely:

1. the device started associated with all four known UEFI variables present;
2. all four UEFI variables were removed and immediately verified absent with Win32 error `203`;
3. the tenant-side Device Association record was removed successfully by local serial-number autodetection;
4. a follow-up tenant lookup confirmed that no Device Association record remained;
5. after reboot, the firmware state still showed **0/4**;
6. `Get-WindowsDeviceLink` was then invoked;
7. immediately afterward, `DeviceLinkId` and `DeviceLinkCreationTimeUtc` were present again while both JWT variables remained absent, producing the expected base **2/4** state.

Conclusion: reset removes the old local DeviceLink identity. A reboot alone does not necessarily recreate the base identity. A later DeviceLink identity retrieval can materialize a **new** base identity. Reappearance of the base variables does not mean the old tenant association was restored.

## Device Association removal validation

The Device Association removal operation was derived from the Intune admin center request and independently verified as:

```text
DELETE /deviceManagement/tenantAssociatedDevices/{associationId}
```

Validated standalone deletion, removal by serial number, removal by association ID in Windows 11, and removal by serial number from AMD64 WinPE. The cmdlet targets Device Association records (`tenantAssociatedDevices`) and does **not** use the classic Autopilot V1 deletion API.

## Published 0.4.4-preview1 Gallery smoke test

The actual `0.4.4-preview1` package published to PSGallery was tested after publication rather than relying only on the repository checkout.

### Windows 11 OOBE

Validated on physical AMD64 Windows 11 OOBE hardware, including local/online status and health, Device Association lifecycle states, and initializer behavior. `Preassociated` and `Associated` devices were both confirmed idempotent with `Action=None` and `Changed=False`.

### AMD64 Windows PE

The installed Gallery package was then exercised on the same physical associated device in AMD64 WinPE.

Validated findings:

- the installed module reported version `0.4.4` from the Windows PowerShell module path rather than the repository checkout;
- without `Windows.Management.Service.dll`, `Test-WindowsDeviceLinkSupport` correctly reported WinPE/AMD64/direct-DLL mode as unsupported because the runtime DLL was absent;
- after a compatible user-supplied Microsoft DLL was placed in the installed module's `Runtime` directory, support changed to `Supported=True` with `ActivationMode=DirectDll`;
- `Get-WindowsDeviceLinkFirmwareState` returned all four known variables;
- the 24-byte fractional `DeviceLinkCreationTimeUtc` value decoded and parsed successfully while the other firmware values remained undisclosed;
- `Get-WindowsDeviceLinkStatus` returned `Environment=WindowsPE`, `DeviceLinkPresent=True`, `FirmwareStateComplete=True`, `FirmwareVariablesPresent=4/4` and the parsed firmware creation time;
- `Get-WindowsDeviceLinkStatus -Online -Method DeviceCode | Test-WindowsDeviceLinkHealth` returned `State=Associated`, `CloudChecked=True`, `AssociationPresent=True`, `AssociationState=associated` and no association error.

The current WinPE `-SkipPublisherCheck` requirement remains documented as a workaround for the unsigned preview and will be retested after trusted code signing is introduced.

See [`docs/INSTALLATION.md`](docs/INSTALLATION.md) for the supported installation routes and troubleshooting guidance.

## Webhook validation

The webhook/pre-association contract has been validated end-to-end on Windows 11. The
Azure Function backend tenant catalog, complete lookup, New/no-op and guarded Move paths
have also been validated live across two configured test tenants. Bidirectional tenant
moves were completed successfully from AMD64 Windows PE after the device-side workflow
renewed the local DeviceLink identity, and the final target state was verified through
the backend lookup path.

See [`docs/WEBHOOK-SCHEMA-v1.md`](docs/WEBHOOK-SCHEMA-v1.md).

## Notes

- Full Windows uses the registered Windows Runtime and system `Windows.Management.Service.dll`.
- WinPE uses direct DLL activation.
- The public PowerShell Gallery package does **not** redistribute `Windows.Management.Service.dll`; WinPE Gallery users must provide a compatible copy themselves.
- Native CSV generation is used; WindowsDeviceLink does not reconstruct the CSV format.
- Firmware access requires `SeSystemEnvironmentPrivilege`; the firmware cmdlets enable it in the current process.
- PowerShellGet `Save-Module` does not exercise the same install/publisher-check path as `Install-Module`; both routes were tested separately in WinPE.

## Published preview

The earlier repository validation described above covers the `0.12.0-preview1` candidate,
including the operator GUI on physical AMD64 and ARM64 Windows 11 and AMD64 Windows PE hardware.
The GUI lifecycle tests cover pre-association, association, idempotency,
cloud/local/full offboarding, stale local/cloud combinations, tenant-source correlation,
DeviceCode token reuse, WinPE CSV export, authenticated backend tenant selection, and
bidirectional guarded tenant moves. The supplied Function App package is the supported
preview backend delivery route; the Bicep/ARM Deploy to Azure path remains experimental.

## Remaining validation / future work

The ordered [current checklist](docs/VALIDATION-CHECKLIST.md) tracks live tests, UI review,
screenshots and package verification. The items below retain the broader research and
compatibility scope; they are not all required for the next preview.

- Trusted code signing; the initial SignPath Foundation application was reviewed but not approved because the project does not yet have enough external adoption/visibility signals. Revisit SignPath or another trusted signing path later.
- Retest normal WinPE `Install-Module` without `-SkipPublisherCheck` after signing.
- Serial-number lookup: on 2026-10-21, an operator-reported live Backend lookup found
  one existing association with `success=True`, `lookupMode=ServerFilter` and
  `matchCount=1` in one tenant. The current source removes full-list fallback from
  Direct and Backend paths. This live result covers the existing filter path only;
  it does not establish that Graph false negatives are resolved everywhere or that
  the modified Function App has been deployed. Record a post-deployment known-present,
  known-absent and multitenant smoke test; large-tenant performance is unmeasured.
- Retain earlier app-authentication evidence and automated custom client-app routing
  coverage; repeat live custom-app routing only for a relevant change or regression.
  Fixed tenant labels, JSON loading, tenant switching and sign-out have live evidence.
  The 2026-10-02 record above
  covers the published 0.12.1-preview1 Windows 11 AMD64 base authentication/lifecycle;
  do not restart the entire historical Direct or Backend matrix.
- Harden and validate the experimental Bicep/ARM Deploy to Azure route tracked in issue #43.
- Additional Windows 11 / WinPE builds and OEMs/models.
- Non-Global Microsoft clouds.

## Configuration validation

Offline checks cover JSON file/HTTPS/inline loading, strict schema validation, duplicate
names and IDs, clientId precedence, conflicting parameters, single-tenant fixed labels,
multitenant selection and client routing for Interactive/DeviceCode.

No further live configuration rerun is required for the agreed stable scope.
Loading, fixed-tenant naming, tenant switching and sign-out results are recorded above.
Earlier app-authentication evidence is retained; exact custom-client JSON combinations
are not relabeled as a new live pass. WinPE-specific Direct Configuration coverage is deferred as described in the
current checklist, not marked as passed. Backend catalog behavior must remain unchanged.
