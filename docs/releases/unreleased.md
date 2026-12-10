# WindowsDeviceLink unreleased changes

These changes are not in the published `1.0.0` Gallery package. The source manifest
remains `1.0.0` until a separate release-preparation PR. The proposed next stable
version is **1.1.0**; no tag or publication is implied by these notes.

## Individual assigned device names across Direct and Backend routes

[PR #85](https://github.com/roryvossepoel/WindowsDeviceLink/pull/85) adds:

- `Set-WindowsDeviceLinkDeviceName` to update an explicitly identified, eligible
  pre-associated record and verify the requested assigned name.
- Optional `-DeviceName` on Direct and Backend tenant assignment/initialization and
  Direct or reference Webhook registration. The Graph import payload remains unchanged;
  a guarded name update follows verification of the target association.
- Separate assigned-name and enrolled-name fields in Direct/Backend results and the GUI.
- A name input and **Apply name** action in both GUI modes, plus naming during
  **Pre-associate** and verification before **Associate**.
- Function API naming for preassociation, same-tenant reuse, Move and Repair, plus
  a standalone `/api/devicelink/name` route.
- An `AssignedDeviceName` capability check that blocks named operations against an
  older Function App before mutation. Existing unnamed callers remain compatible.
- Identity/state checks, exact read-back, verified no-op behavior, and partial results
  that preserve a successful registration if naming fails.

Direct uses delegated authentication; Backend uses its configured certificate or
client-secret profile. Live DeviceCode CLI and GUI update
and registration tests passed on Windows 11 AMD64. The operator also confirmed the
Windows name after OOBE for the earlier tested route. The final re-registration test
did not repeat OOBE. See [the validation record](../../TESTING.md#assigned-device-name-source-candidate-validation).

Backend naming also passed a focused live test on 2026-12-10 using runtime candidate
`76cb86e` after successful Module CI #566. The corrected deployment loaded the
three-tenant catalog; GUI **Apply name** returned a verified replacement name, and
separate status read-back plus an independent Intune check confirmed it. Association
identity, pre-association timestamp and local state were preserved. The device remained
not enrolled. This completes the focused deployed-app check; other named Backend
lifecycle/Webhook routes retain automated coverage, with no fresh OOBE, Move, Repair
or Webhook live claim. See [the Backend validation record](../../TESTING.md#live-backend-naming-validation).

Name clearing, post-association rename, atomic import naming and policy-template
precedence remain outside this implementation. Existing authentication UI
responsiveness is unchanged. See [usage and result handling](../ASSIGNED-DEVICE-NAME-PLAN.md).

## Compatibility with existing Function deployments

The current module retains existing operations against compatible API 1.0 backends,
including the `v0.10.1-preview1` four-capability contract. Absence of the optional
`AssignedDeviceName` capability disables naming only; explicitly named operations
stop before mutation.

The updated Function code also accepts the original tenant/application/credential
setting names when `WINDOWSDEVICELINK_CONFIGURATION_JSON` is absent. Existing
allowlists, names, client IDs, certificate/secret references and API keys can remain
in place; no configuration migration is required. Explicit structured JSON remains
authoritative and must be valid. This restores code-upgrade compatibility for
deployments that had not adopted the structured configuration introduced in the
earlier previews. See [backend configuration](../BACKEND-CONFIGURATION.md).

Automated compatibility checks exercise both directions: the current module against
older backend responses, and the current Function handlers with original settings.
The initial catalog HTTP 500 encountered during the code upgrade is resolved in the
recorded deployment; the live output establishes successful operation, while the
original-settings compatibility guarantee is covered by the automated fixtures.

## Filtered association lookups

[PR #83](https://github.com/roryvossepoel/WindowsDeviceLink/pull/83), already on main,
removes the unfiltered full-tenant fallback after an empty serial-number filter result.
Direct lookup/removal and Backend lookup, registration, reconciliation and offboarding
verification rely on the filtered result. Paging, exact-match checks, duplicate
detection, tenant coverage and error handling are retained.

A successful empty server-filter result is treated as no match. This explicitly
accepts the server filter as authoritative; it does not establish that historical
service-side filter false negatives have been fixed everywhere.

The updated Function sources and ARM-embedded sources are included in the repository.
A module release does not deploy an existing Azure Function App; Backend updates
require their own deployment and applicable validation.

## Publication preparation

After the feature PR is merged, prepare the release manifest and versioned notes in
a separate PR, run CI on that exact candidate, then follow the
[release procedure](../RELEASING.md). Publication uses a new immutable GitHub tag
before the matching Gallery package. Existing released versions are unchanged.

