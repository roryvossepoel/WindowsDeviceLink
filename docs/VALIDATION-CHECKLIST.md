# Current validation and polish checklist

[WindowsDeviceLink](../README.md) / [Documentation](README.md)

Reviewed on 2026-12-30. See the [validation record](../TESTING.md) for
artifacts, hashes, test environments and earlier versions.

## 1.2.2 clear an assigned name

- [x] Record the [Intune request and status](../TESTING.md#122-clear-an-assigned-name) without identifiers.
- [x] Exercise Direct and Backend clearing with mocked Graph, including missing and stale values.
- [x] Clear a pre-associated name in Direct mode. Confirm the empty result in Intune and the GUI and verify the same association.
- [x] Cancel **Clear name** in Backend mode and confirm the original value with a fresh read.
- [x] Confirm **Clear name** through the deployed 1.2.2 Function App with `ClearAssignedDeviceName`. Independently verify a known empty name on the same pre-association after closing the dashboard.

## 1.2.2 Interactive recovery

- [x] Verify that the standalone refresh restores real Intune reads for the same operator.
- [x] Verify a simulated 401 with live WAM renewal and a successful follow-up GET in the same process.
- [x] Sign in before PIM activation and check the association after activation with the staged module. The lookup succeeded and a separate GET returned HTTP 200.

**Follow-up observation.** The last run did not encounter a 401. Capture
[automatic recovery from a real 401](../TESTING.md#122-interactive-recovery)
if it occurs during normal use. Reproducing the error is optional for 1.2.2.

## 1.2.2 dashboard scaling

The [release notes](releases/1.2.2.md) describe the module upgrade. See the
[validation record](../TESTING.md#122-dashboard-scaling) for build and mode details.

- [x] Check live Backend state and the status bar on Windows 11 ARM64 at 150% (`dpilab4`).
- [x] Recheck **Copy** and **Clear** on Windows 11 AMD64 at 100% (`dpilab5`). Both offline layouts reported zero findings.
- [x] Exercise Windows and WinPE sizing, scrolling and substituted font metrics in automated tests.
- [x] Prepare version 1.2.2 with an empty prerelease field and retain the tested scaling behavior.

## 1.2.2 release checks

The live Backend and post-activation checks used the staged module from
[Module CI #613](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/52746547601).
All three jobs passed and the staged files were checked against `8d5090f7`.

Before publication, verify all three Module CI jobs and the staged packages
for the exact [candidate](https://github.com/roryvossepoel/WindowsDeviceLink/pull/106).
After merge, verify the resulting `main` commit separately. The dashboard
update requires no change to an existing 1.2.1 Function App.

## 1.2.1 assigned names

The [release notes](releases/1.2.1.md) cover standalone associated name changes.
The [Interactive tests](#interactive-naming-in-the-private-lab) used the lab
build. The separate [OOBE comparison](#optional-naming-comparison) checked the
effective Windows name before enrollment.

- Verify both pre-associated and associated updates in Direct and Backend mode, including the default state, serial checks and refusal on a stale target.
- Exercise enrolled records with mocked responses. Verify the only write changes the association's `displayName`.
- Confirm an older backend still supports existing operations and rejects associated updates without both naming capabilities.
- Verify that a new registration draft cannot be applied to a newly discovered associated record.
- Run all Module CI jobs on the candidate and check the module and Function package artifacts before publication.

## ARM64 WinPE

[Issue #74](https://github.com/roryvossepoel/WindowsDeviceLink/issues/74) tracks
the ARM64 WinPE work in [1.2.0](releases/1.2.0.md). The original [Surface lab](WINPE-WORKFLOW.md#arm64-winpe)
used a test build. Record the exact package for each subsequent run.

- [x] On a physical ARM64 device, verify native PowerShell, direct DLL activation, identity readout and CSV export in the dashboard.
- [x] Use Direct DeviceCode to pre-associate, refresh the cloud record and change the individual device name. Verify the new name in Intune.
- [x] Return to the existing Windows 11 OOBE installation. Check association and verify the updated hostname with a device preparation policy without a naming template.
- [ ] On the [Gallery package](INSTALLATION.md#arm64-windows-pe), record ADK, WinPE and DLL builds. Confirm both runtime checks, **Export CSV** and the disabled **Associate** button on ARM64.
- [ ] Recheck AMD64 WinPE runtime activation and the registered Windows 11 runtime on each affected architecture.
- [ ] Track ARM64 WinPE Backend, offboarding and firmware reset coverage separately.

### Optional naming comparison

[Issue #96](https://github.com/roryvossepoel/WindowsDeviceLink/issues/96)
separates the Graph assignment from the name Windows actually uses.

- [x] Record [Intune input limits and a saved empty assignment](../TESTING.md#intune-assigned-name-field). Check the empty assignment independently with **Refresh cloud**.
- [x] Compare the previous name after a restart with the [individual name and policy template in fresh OOBE](../TESTING.md#individual-name-and-policy-template-in-oobe). Verify the individual name with `hostname` and both registry values before sign-in.

The operator stopped before enrollment. The resulting managed-device name
remains unverified. [Issue #104](https://github.com/roryvossepoel/WindowsDeviceLink/issues/104)
covers the [separate clear operation](#122-clear-an-assigned-name).

## Interactive naming in the private lab

- [x] Verify [#97](https://github.com/roryvossepoel/WindowsDeviceLink/issues/97) through WAM on a [pre-associated device](../TESTING.md#interactive-name-update-on-a-pre-associated-device). Confirm the replacement name independently in Graph and Intune.
- [x] Record the [authentication and consent boundaries](../TESTING.md#permissions-and-consent) separately from the [associated device test](../TESTING.md#interactive-name-update-on-windows-11-arm64).

<a id="113-release-preparation"></a>

## 1.1.3 publication and verification

- [x] Review the WinPE layout preview on three laptops. The ARM64 check was visual only.
- [x] Test 84 layout combinations, Interactive recovery and DeviceCode prompt handling in [Module CI](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/52328373861).
- [x] On Windows 11 AMD64, check Interactive sign-in and a separate **Refresh cloud** with the staged module. Both returned `NotAssociated`.
- [x] Verify the SDK device code appeared and the session reported delegated DeviceCode authentication.
- [x] Publish [v1.1.3](https://github.com/roryvossepoel/WindowsDeviceLink/releases/tag/v1.1.3) and [the Gallery module](https://www.powershellgallery.com/packages/WindowsDeviceLink/1.1.3) from the same commit.
- [x] Verify the public Gallery package, icon, Function ZIP and checksum. Install and import the Gallery module in an isolated PowerShell 7 packaging check.
- [ ] Verify a clean Gallery installation, version and GUI startup in native Windows PowerShell 5.1.
- [ ] Recheck the published dashboard controls and scrolling in AMD64 WinPE with a compatible runtime.
- [ ] Record any live 401 recovery separately from normal sign-in.

No Function App upgrade is required. See the [manual sign-in checks](../TESTING.md#manual-sign-in-checks-for-113)
for how to distinguish SDK and native device code authentication.

## 1.1.2 preparation and validation

**Published on 2026-12-11.** The Backend API remains
version 1.0 and requires no Function App update. The existing Function App 1.1.1
continues to be supported.

- [x] [PR #93](https://github.com/roryvossepoel/WindowsDeviceLink/pull/93) implements verified assigned-name prefill, disables Apply name for unchanged values, and preserves drafts without carrying them to another tenant/association.
- [x] The operator tested the candidate on Windows 11 AMD64 in Backend mode on 2026-12-11. A pre-associated device displayed the previously verified name in the field; selecting the matching tenant permitted editing; a subsequent explicit name change was verified, remained visible in the field, and disabled Apply name once unchanged.
- [x] PR candidate and post-merge [Module CI](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48765200430) passed Windows PowerShell 5.1, Backend mocked-runtime and documentation checks.
- [x] Verify the [merged 1.1.2 release source](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48770600428).
- [x] Publish [v1.1.2](https://github.com/roryvossepoel/WindowsDeviceLink/releases/tag/v1.1.2) and the [Gallery module](https://www.powershellgallery.com/packages/WindowsDeviceLink/1.1.2).
- [x] Confirm installation, import, GUI startup and a DeviceCode lookup using the Gallery package.

This is a **module-only code change**. The GitHub release workflow may attach its
standard versioned Function ZIP for packaging consistency, but no Function App
deployment or backend code modification is required for this GUI improvement.
Live evidence is limited to the reported operator scenario; other route combinations
retain automated and previously scoped tests.

## 1.1.1 preparation and publication

**Status: Stable 1.1.1 published on GitHub and the PowerShell Gallery; public artifacts independently verified. The operator's actual Gallery-package Windows smoke test is pending.**

- [x] Merge the maintenance fixes from [PR #90](https://github.com/roryvossepoel/WindowsDeviceLink/pull/90); all three jobs passed in [Module CI #579](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48663203873) on `f76a52aff975fa466fd999a3a7a4058bb215a66d`.
- [x] Prepare stable `1.1.1` metadata, English release notes and current installation examples.
- [x] Preserve original Function settings and the established Backend API 1.0 contract for existing unnamed operations.
- [x] Retain prior hardware evidence under its original version and route; do not claim new physical Windows, WinPE, firmware or OOBE tests.
- [x] Review the final release changes and packages for operational identifiers, private payloads, credentials and excluded binaries.
- [x] Require successful Module CI on exact release-preparation candidate `d52f98a1b459ceaa26ff4af351420e7f9c2db96f` ([CI #580](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48671667724)) and final merged publication source `deff6dcd5d169b64ca2463cd84945e0c23133f92` ([CI #581](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48672004970)); all three jobs passed on the publication source.
- [x] Create immutable stable GitHub release/tag [v1.1.1](https://github.com/roryvossepoel/WindowsDeviceLink/releases/tag/v1.1.1) with the matching Function ZIP and verified SHA-256 sidecar; [release workflow #22](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48672430238) succeeded.
- [x] Publish the same immutable tag as PowerShell Gallery version `1.1.1`; [publication workflow #17](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48672903087) succeeded.
- [x] Independently verify the public Gallery feed, downloaded package and released Function assets: stable/latest Gallery metadata, matching feed SHA-512, all 77 module files byte-identical to exact Windows CI candidate artifact `16466759423`, 23 exports and no DLLs, certificates or local settings; Function ZIP and sidecar byte-identical to exact Windows CI artifact `16466614521`. Public downloads returned HTTP 200; sizes, SHA-256 hashes and UTC publication timestamps are recorded in [the publication evidence](../TESTING.md#111-publication).
- [ ] Record an operator Windows install/import/version and GUI-startup check of the actual Gallery `1.1.1` package.

The Function ZIP and Gallery module are separate deliverables. No code was deployed
to an Azure Function App as part of this release publication. Earlier hardware and
OOBE evidence retains its original scope. See the [1.1.1 release notes](releases/1.1.1.md)
and [publication evidence](../TESTING.md#111-publication) for scope and limits.

## 1.1.0 preparation and publication

**Status: Stable 1.1.0 published on GitHub and the PowerShell Gallery; the operator's actual Gallery-package smoke test is pending.**

- [x] Record Direct DeviceCode naming through CLI and GUI, including registration with a name.
- [x] Record the focused Backend name update, separate status read-back and independent portal confirmation.
- [x] Retain automated coverage for other named routes and compatibility in both directions.
- [x] Prepare stable `1.1.0` manifest metadata and curated release notes for naming, compatibility and filtered lookups.
- [x] Use synthetic public examples and review changes for operational organization, tenant, account and device information.
- [x] Require successful Module CI for the release-preparation candidate and merged main commit (CI #570 and #571), and the exact final publication source `b23a9653f554461bb226c87436df4d7c51f9bb59` ([CI #573](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48633284805)).
- [x] Create immutable stable GitHub release/tag [v1.1.0](https://github.com/roryvossepoel/WindowsDeviceLink/releases/tag/v1.1.0) and attach the matching deployable Function package; downloaded ZIP and SHA-256 sidecar verified after [release workflow #21](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48633799074) succeeded.
- [x] Publish the same immutable tag to the PowerShell Gallery; [publication workflow #16](https://github.com/roryvossepoel/WindowsDeviceLink/actions/runs/48634220385) succeeded.
- [x] Independently verify the public Gallery feed and downloaded `1.1.0` package: stable/latest metadata, matching SHA-512, correct manifest and 23 exports, no DLLs, and all 76 candidate files byte-identical; hashes and download details are recorded in [the publication evidence](../TESTING.md#110-publication).
- [ ] Install the actual Gallery `1.1.0` package and record import, version and GUI startup.

The focused live naming acceptance is complete. Packaging and version changes do not
require another full device lifecycle or OOBE run. Other named lifecycle/Webhook routes
remain covered by automated tests; unclaimed live combinations remain unclaimed.
See [1.1.0 publication evidence](../TESTING.md#110-publication) and
[the release procedure](RELEASING.md).

## 1. Direct on Windows 11

**Status: Core GUI/CLI, configuration loading, tenant switching and sign-out checks passed; earlier app-authentication evidence retained.**

The first single-tenant inline check found a real 0.12.1-preview1 defect: the fixed
tenant was displayed as "Determined by sign-in". The array-normalization correction
passed CI and a live fixed-tenant sign-in/lookup/sign-out check on source commit
`3aa88cc4d570cb48e50e366a3c240d9cd41e634d` (not the Gallery preview).
The two-tenant check then found that sign-out left the selector disabled. The fix
restores the idle UI state; its regression check covers Interactive and DeviceCode.
Second-tenant sign-in/lookup passed with the earlier-build workaround, and source commit
`f5f99633ca25c8fe58db5f04f6d6de865f6c5890` passed the live immediate-unlock check.
The subsequent change clears the cached cloud status and cloud card on sign-out;
its live Interactive display check passed on source commit
`b1861088304bdbab3d47450f36508065676188af`. The final requested refinement resets a
multi-tenant selection to the placeholder on sign-out (fixed single tenants remain);
its live Interactive and DeviceCode sign-out checks passed on source commit
`de82a23e87b1256c7a3ccead6cc36e1c7779bc78`. These checks used source builds;
the fixes are included in the subsequent stable releases.
The same source passed inline/local-file/HTTPS loading and an Interactive tenant switch
after a Windows restart. Earlier intermittent authentication failures and a passkey-page
error are recorded in TESTING.md; their root cause remains unproven.

- [x] GUI Interactive: sign in, cancel/retry, cloud refresh, session reuse and sign out/in.
- [x] GUI DeviceCode: sign in, cloud refresh, session reuse and sign out/in.
- [x] Default GUI sign-in tenant and explicit-tenant Interactive CLI lookup.
- [x] GUI pre-association, completion, cloud-only removal and local/full offboarding.
- [x] CLI registration, verified completion, repeated-completion no-op, cloud removal,
  local reset, repeated-reset no-op and new base identity generation.
- [x] GUI CSV export while signed out (operator-reported pass).

The following tracks focused configuration checks, using read-only cloud refresh
where possible. There is no need to repeat registration or tenant Move to validate
selection and authentication routing.

- [x] Load Direct configuration from a local JSON file, inline JSON and trusted HTTPS.
  A load/display check is sufficient for each source; do not repeat a lifecycle per source.
- [x] One configured tenant: correct fixed name before sign-in, after sign-in and after
  sign-out; authentication and cloud lookup target that tenant.
- [x] Multiple configured tenants: select, sign in and refresh; sign out, switch tenant,
  sign in and refresh; verify the new session/lookup tenant and cleared prior cloud context.
- [x] Final multi-tenant sign-out behavior with Interactive and DeviceCode: account
  cleared, cloud card Not checked, selector unlocked and reset to its placeholder.
- [x] Retain earlier operator-reported own-app/certificate authentication tests and
  automated shared/per-tenant clientId routing coverage; no blanket authentication rerun.

The exact shared/per-tenant Direct JSON custom-app combinations were not separately
re-established live in this follow-up. An additional live routing check is deferred
unless a relevant change or concrete regression warrants it, not marked as a new Pass
and not a stable gate. Certificate app-only tests do not alone prove delegated GUI routing.

JSON/schema validation, duplicate names/IDs, invalid/conflicting inputs, clientId
precedence and authentication parameter routing already have automated coverage in
`Configuration-Validation.ps1`. Do not treat those mocked checks as live GUI passes.
Direct checks one selected tenant per operation; cross-tenant Move belongs to Backend.

## 2. Direct on AMD64 Windows PE

**Status: Earlier runtime/Direct evidence retained; no blanket rerun for stable.**

Earlier live results cover BYO-DLL activation, identity, firmware, DeviceCode operations,
pre-association/removal and published-package use. Earlier WinPE GUI lifecycle results
also cover Backend assignment, offboarding and CSV export. See [TESTING.md](../TESTING.md).
These are distinct routes and must not be conflated.

The new Direct Configuration selector and the 0.12.1 signed-out Direct GUI reset have
not received a new live WinPE run. They remain identified compatibility coverage gaps;
mocked configuration/GUI tests cover their parameter routing and WinPE guards. Per the
agreed release scope, a complete WinPE lifecycle rerun is deferred unless relevant code
changes or evidence of a regression arise.

Retest the affected route after changes to the DLL loader, architecture/environment
detection, WinPE authentication or firmware behavior. The supported WinPE workflow
uses an administrator-supplied compatible DLL. Native completion belongs to full
Windows/OOBE. See the separate [ARM64 checks](#arm64-winpe).

## 3. Operator UI review

**WinPE layout preview and earlier recovery dialog checks completed.**

- [x] Administrator guidance before dashboard startup (pre-publication source candidate).
- [x] Local-only warning shown in default Interactive and explicit DeviceCode GUI modes.
- [x] Reset cancellation leaves state unchanged (pre-publication source candidate).
- [x] Signed-out DeviceCode reset from 4/4 and default Interactive reset from 2/4 succeed
  without cloud authentication; local refresh can generate a new base identity.
- [x] GUI contract tests cover default No, Backend cloud-known-absent gating,
  cancellation, busy state and failure paths on the tested release commit.
- [x] Complete the configured tenant/account display and switching checks in section 1.
- [x] Check the scaled WinPE preview on three physical laptops without publishing device identifiers.
- [ ] Broader visual polish: 1366x768 and 100/125/150/200% scaling, long names/errors,
  keyboard focus/tab order and Copy activity behavior.

The screenshots do not independently prove the default keyboard focus. Offline
Interactive reset starting at 4/4 was not separately exercised in this run; do not
expand the recorded 2/4 pass into that claim. Broader UI review is not a requirement to
repeat every lifecycle. Fix any observed issue that makes controls unreachable or
misrepresents the selected tenant/local/cloud scope.

## 4. Failure handling and targeted Backend regression

**Status: Earlier Backend lifecycle evidence and automated safety coverage retained.**

Backend catalog, New/no-op, bidirectional Move and offboarding have earlier physical
validation. Isolated per-tenant certificate/client-secret profiles have mocked coverage;
this does not imply every credential profile was tested live.

Automated tests cover failed Graph lookup classification as Unknown, unsafe-action
blocking, backend ambiguity, timeout parameter propagation and uncertain-write recovery
requiring a fresh lookup. Interactive cancel/retry was tested live in the current GUI.

Remaining live coverage gaps are DeviceCode expiry, denied permissions and network
interruption. Keep them unclaimed. They are additional targeted hardening checks, not
an instruction to rerun all historical authentication and Backend combinations before
stable. Exercise them if a relevant code change or concrete finding warrants it.

Unattended Backend catalog/status/assignment/removal should likewise only receive a new
live regression run after changes affecting those paths. CLI contract tests cover
parameter forwarding and supported confirmation behavior; they are not live Azure runs.

Device Association cleanup does not itself end MDM enrollment; follow [offboarding](OFFBOARDING.md).

## 5. Deployment chain through OOBE

**Status: Earlier Windows/OOBE and WinPE evidence retained; no new full deployment run required.**

Do not infer completed Intune enrollment or application delivery from Associated alone.
A consolidated new WinPE-to-OOBE run and a specifically recorded v1/v2 coexistence
transition remain additional evidence opportunities, not newly imposed gates for an
unchanged deployment route. The [migration FAQ](FAQ.md#do-i-need-to-delete-the-autopilot-v1-object-before-transitioning-to-device-preparation)
describes the intended transition; it is not itself a physical test report.

## 6. Package and release verification

**Status: Stable 1.0.0 published and its actual Gallery package smoke-tested.**

- [x] Module CI passed for preview source `8237dda9fc9ed517a1dcccd43ca64fdf4159d256`.
- [x] GitHub release and Gallery workflows passed for the same immutable preview source.
- [x] Actual Gallery package 0.12.1-preview1 installed/imported on Windows 11 AMD64;
  GUI startup, local status and cloud operations passed.
- [x] Today's live results and their limitations recorded in TESTING.md.
- [x] Prepare the 1.0.0 stable manifest/version, release notes and current installation guidance.
- [x] Run CI, including documentation/package checks, against exact final stable commit
  `d9aa44fb3cb2418474832b355df8c95720c80e6e`.
- [x] Review the final public changes/package for environment identifiers, credentials,
  raw identity/JWT content and excluded Microsoft runtime binaries.
- [x] Publish immutable stable GitHub release/tag `v1.0.0` and matching Gallery artifact.
- [x] Perform an actual stable Gallery 1.0.0 install/import/version and GUI-startup check;
  the title showed WindowsDeviceLink 1.0.0 without Preview.

Do not republish unchanged module code solely for documentation updates. Earlier ARM64
and WinPE evidence remains in TESTING.md; no complete lifecycle rerun is required for a
version-label change. Retest WinPE installation without its documented unsigned-package
workaround only when the signing situation changes. See [RELEASING.md](RELEASING.md).

## 7. Final screenshots and documentation pass

**Status: Two sanitized examples published; additional images are non-blocking polish.**

- [x] README Backend GUI overview with a caption.
- [x] README PowerShell CLI status example with a caption explaining NotAssociated.
- [ ] Direct GUI with a generic multiple-tenant selector and signed-in context.
- [ ] Pre-associated and Associated states with accurate local/cloud labels.
- [ ] AMD64 WinPE pre-association with Associate unavailable.
- [ ] Use additional offboarding/CSV/Move images only where they clarify a procedure.
- [ ] Review identifiers, title bars, logs, paths and background windows before publication.
- [ ] Check images and Mermaid diagrams at normal GitHub width and on a narrow screen.

Done when images match the final UI and each relevant guide uses a small, readable set.
Track image delivery in [issue #20](https://github.com/roryvossepoel/WindowsDeviceLink/issues/20).

## Recording a test result

For each completed block, append a sanitized record here or link to a public test report:

| Field | Record |
|---|---|
| Checklist item / cases | Number and the exact scenarios exercised |
| Date | Actual execution date |
| Artifact | Module version, source commit and source/candidate/Gallery origin |
| Environment | Windows/WinPE build, AMD64/ARM64, native PowerShell version, runtime DLL version when applicable |
| Route | CLI/GUI, Direct/Backend, authentication and configuration source |
| Before / expected / observed | Local and cloud state, result decision and verification |
| Result | Pass, Fail or Blocked, with a sanitized evidence link and follow-up |

Leave untested combinations unchecked or explicitly identified as deferred; deferred is not Pass. Do not retain real tenant/user/device identifiers,
API keys, device codes, raw JWTs or DeviceLink payloads in public evidence.

## Separate follow-up projects

These remain outside the current polish/test checklist:

- [GitHub Pages documentation site (#48)](https://github.com/roryvossepoel/WindowsDeviceLink/issues/48).
- [Deploy to Azure validation (#43)](https://github.com/roryvossepoel/WindowsDeviceLink/issues/43).
- [Optional device preparation policy selection (#47)](https://github.com/roryvossepoel/WindowsDeviceLink/issues/47).
- [Trusted code signing (#3)](https://github.com/roryvossepoel/WindowsDeviceLink/issues/3), currently dependent on obtaining a trusted signing path.
- [Official WinPE runtime acquisition (#2)](https://github.com/roryvossepoel/WindowsDeviceLink/issues/2) and [serial lookup performance (#1)](https://github.com/roryvossepoel/WindowsDeviceLink/issues/1).
