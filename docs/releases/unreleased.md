# WindowsDeviceLink unreleased changes

The GUI improvements for assigned device names are recorded in the
[WindowsDeviceLink 1.1.2 release notes](1.1.2.md).
The lifecycle validation, registration and packaging fixes for version `1.1.1`
are recorded in the [WindowsDeviceLink 1.1.1 release notes](1.1.1.md).
The earlier assigned-name, backend-compatibility and filtered-lookup changes remain
in the [WindowsDeviceLink 1.1.0 release notes](1.1.0.md).

Follow the [release procedure](../RELEASING.md)
for the exact-candidate CI gates, immutable GitHub tag and subsequent Gallery
publication.

## Changes after 1.1.2

- Interactive sign-in now explains how to proceed when WAM cannot obtain a
  parent window handle. The selected authentication method stays unchanged.
- The PowerShell Gallery manifest uses the [WindowsDeviceLink icon](../images/windowsdevicelink-gallery.png),
  a shorter description and additional search tags.
