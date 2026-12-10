# WindowsDeviceLink unreleased changes

The assigned-name, backend-compatibility and filtered-lookup changes in version
`1.1.0` are recorded in the
[WindowsDeviceLink 1.1.0 release notes](1.1.0.md).

Follow the [release procedure](../RELEASING.md)
for the exact-candidate CI gates, immutable GitHub tag and subsequent Gallery
publication.

## Changes after 1.1.0

### Reliability and validation

- Apply the explicit Direct-mode tenant check to registrations with and without
  an assigned device name, including native authentication routes. Supply the
  canonical tenant GUID when targeting a specific tenant; a tenant domain or
  authority alias is not treated as proof that an existing session belongs to
  that tenant. Omitting `TenantId` continues to use the authenticated tenant.
- Validate the established Backend lookup response before treating a device as
  absent. Incomplete or inconsistent responses remain unknown and cannot trigger
  an automatic registration.
- Report GUI completion only after a coherent cloud result and the expected
  final state have been verified. Failed refreshes clear the cached cloud state.
- Stop registration and reconciliation name updates after an explicit import
  conflict or a mismatch between the imported association ID and its read-back.
  Move and Repair retain an explicit incomplete result if the source was already
  removed.
- Resolve an omitted source tenant for same-tenant Repair from the verified
  current association. Cross-tenant Move continues to require an explicit source.
- Validate the existing association JWT before returning `AlreadyComplete` for
  a 4/4 firmware state, using the same checks as the normal completion path.
- Check the supported completion runtime before `Initialize -Associate` can
  register a device. A custom identity DLL path is no longer forwarded to the
  completion command as an unsupported parameter.
- Return fixed, useful request-validation messages instead of reflecting raw
  PowerShell conversion exceptions in Function responses.
- Reject Gallery package output directories that overlap the module source tree
  before clearing a previous package.

### Documentation and validation coverage

- Describe assigned-name support as part of the published 1.1.0 release and
  direct deployments to the versioned Function ZIP package.
- Document the existing shared-helper path limitation in the experimental
  ARM/Bicep deployment route.
- Add focused behavioral regression coverage for authentication tenant checks,
  lookup and initialization failures, concurrent imports, GUI results, existing
  JWT completion and package source protection.

These changes are not yet published. Validation and release follow the release
procedure above; no new module or backend version is declared by these notes.
