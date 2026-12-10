function Set-WindowsDeviceLinkDeviceName {
    <#
    .SYNOPSIS
    Assigns and verifies an individual name for an existing pre-associated device.
    .DESCRIPTION
    Direct and Backend modes update the Device Association displayName, not
    the enrolled managed-device name. It does not enroll, re-register, remove or
    reset the device. Supply the intended tenant GUID and association GUID. The
    serial number is required in Backend mode and adds an optional identity check in Direct mode.
    Clear and associated-device updates are not supported. Backend requires the AssignedDeviceName capability.
    .EXAMPLE
    Set-WindowsDeviceLinkDeviceName -Method Interactive -TenantId $tenantId -AssociationId $associationId -DeviceName 'EXAMPLE-PC-002' -WhatIf
    #>
    [CmdletBinding(DefaultParameterSetName='Direct',SupportsShouldProcess,ConfirmImpact='Medium')]
    param(
        [Parameter(Mandatory)][guid]$AssociationId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DeviceName,
        [Parameter(Mandatory,ParameterSetName='Direct')][ValidateSet('Interactive','DeviceCode')][string]$Method,
        [Parameter(Mandatory,ParameterSetName='Direct')][guid]$TenantId,
        [Parameter(ParameterSetName='Direct')][Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNullOrEmpty()][string]$SerialNumber,
        [Parameter(ParameterSetName='Direct')][ValidateNotNullOrEmpty()][string]$ClientId,
        [Parameter(ParameterSetName='Direct')][ValidateNotNullOrEmpty()][string]$Environment='Global',
        [Parameter(ParameterSetName='Direct')][ValidateRange(1,600)][double]$ClientTimeout=100,
        [Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNull()][uri]$BackendUri,
        [Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNull()][securestring]$BackendApiKey,
        [Parameter(Mandatory,ParameterSetName='Backend')][guid]$TargetTenantId,
        [Parameter(ParameterSetName='Backend')][ValidateRange(5,600)][int]$TimeoutSeconds=120
    )
    if ($PSCmdlet.ParameterSetName -eq 'Direct' -and $TenantId -eq [guid]::Empty) { throw 'TenantId must not be empty.' }
    Set-WindowsDeviceLinkDeviceNameCore @PSBoundParameters
}

