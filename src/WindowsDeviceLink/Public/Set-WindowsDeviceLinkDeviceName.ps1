function Set-WindowsDeviceLinkDeviceName {
    <#
    .SYNOPSIS
    Assigns and verifies an individual name for an existing pre-associated device.
    .DESCRIPTION
    Direct mode only. This operation updates the Device Association displayName, not
    the enrolled managed-device name. It does not enroll, re-register, remove or
    reset the device. Supply the intended tenant GUID and association GUID; an
    optional serial number adds another identity check.
    Clear, associated-device updates and Backend writes are not yet supported.
    .EXAMPLE
    Set-WindowsDeviceLinkDeviceName -Method Interactive -TenantId $tenantId -AssociationId $associationId -DeviceName 'DEVICE-002' -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess,ConfirmImpact='Medium')]
    param(
        [Parameter(Mandatory)][guid]$AssociationId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DeviceName,
        [Parameter(Mandatory)][ValidateSet('Interactive','DeviceCode')][string]$Method,
        [Parameter(Mandatory)][guid]$TenantId,
        [ValidateNotNullOrEmpty()][string]$SerialNumber,
        [ValidateNotNullOrEmpty()][string]$ClientId,
        [ValidateNotNullOrEmpty()][string]$Environment='Global',
        [ValidateRange(1,600)][double]$ClientTimeout=100
    )
    if ($TenantId -eq [guid]::Empty) { throw 'TenantId must not be empty.' }
    Set-WindowsDeviceLinkDeviceNameCore @PSBoundParameters
}
