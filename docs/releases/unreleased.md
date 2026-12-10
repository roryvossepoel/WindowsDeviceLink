# WindowsDeviceLink unreleased changes

These changes are not in the published `1.0.0` Gallery package. The source manifest
remains `1.0.0` until a separate release-preparation PR. The proposed next stable
version is **1.1.0**; no tag or publication is implied by these notes.

## Individual assigned device names in Direct mode

[PR #85](https://github.com/roryvossepoel/WindowsDeviceLink/pull/85) adds:

- `Set-WindowsDeviceLinkDeviceName` to update an explicitly identified, eligible
  pre-associated record and verify the requested assigned name.
- Optional `-DeviceName` on Direct registration, tenant assignment and initialization.
  Registration retains its existing import payload, followed by a guarded name update.
- Separate assigned-name and enrolled-name fields in Direct results and the GUI.
- A Direct GUI name input and **Apply name** action, plus naming during **Pre-associate**.
- Identity/state checks, exact read-back, verified no-op behavior, and partial results
  that preserve a successful registration if naming fails.

The current scope uses delegated authentication. Live DeviceCode CLI and GUI update
and registration tests passed on Windows 11 AMD64. The operator also confirmed the
Windows name after OOBE for the earlier tested route. The final re-registration test
did not repeat OOBE. See [the validation record](../../TESTING.md#assigned-device-name-source-candidate-validation).

Backend/application naming, name clearing, post-association rename, atomic import
naming and policy-template precedence remain outside this implementation. Existing
authentication UI responsiveness is unchanged. See [usage and result handling](../ASSIGNED-DEVICE-NAME-PLAN.md).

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
