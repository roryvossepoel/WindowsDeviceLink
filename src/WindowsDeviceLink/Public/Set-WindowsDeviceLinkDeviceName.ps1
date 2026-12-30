function Set-WindowsDeviceLinkDeviceName {
    <#
    .SYNOPSIS
    Sets or clears the assigned Autopilot name for the next enrollment.
    .DESCRIPTION
    Direct and Backend modes update only the Device Association displayName.
    The current Intune device name and Windows computer name remain unchanged.
    Supply the intended tenant GUID and association GUID. The
    serial number is required in Backend mode and for all Associated updates.
    This command never triggers enrollment.
    .PARAMETER DeviceName
    Supply a literal name or an explicit empty string ('') to clear the
    individual assignment. Clearing requires -SerialNumber and prompts by
    default. Null, missing and whitespace-only inputs are rejected. Backend
    clearing also requires the ClearAssignedDeviceName capability.
    .PARAMETER ExpectedAssociationState
    Defaults to Preassociated. Specify Associated explicitly for an associated
    device, including a device already enrolled in Intune. The Function backend
    must advertise both AssignedDeviceName and AssociatedDeviceName in that case.
    .EXAMPLE
    Set-WindowsDeviceLinkDeviceName -Method Interactive -TenantId $tenantId -AssociationId $associationId -DeviceName 'EXAMPLE-PC-002' -WhatIf
    .EXAMPLE
    Set-WindowsDeviceLinkDeviceName -Method Interactive -TenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -ExpectedAssociationState Associated -DeviceName 'EXAMPLE-PC-003' -Confirm
    .EXAMPLE
    Set-WindowsDeviceLinkDeviceName -Method Interactive -TenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -DeviceName '' -WhatIf
    #>
    [CmdletBinding(DefaultParameterSetName='Direct',SupportsShouldProcess,ConfirmImpact='Medium')]
    param(
        [Parameter(Mandatory)][guid]$AssociationId,
        # A string cast would turn $null into ''. Never offer an empty prompt
        # for an omitted value, either. Check explicit binding below.
        [AllowEmptyString()][ValidateNotNull()][object]$DeviceName,
        [Parameter(Mandatory,ParameterSetName='Direct')][ValidateSet('Interactive','DeviceCode')][string]$Method,
        [Parameter(Mandatory,ParameterSetName='Direct')][guid]$TenantId,
        [Parameter(ParameterSetName='Direct')][Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNullOrEmpty()][string]$SerialNumber,
        [Parameter(ParameterSetName='Direct')][ValidateNotNullOrEmpty()][string]$ClientId,
        [Parameter(ParameterSetName='Direct')][ValidateNotNullOrEmpty()][string]$Environment='Global',
        [Parameter(ParameterSetName='Direct')][ValidateRange(1,600)][double]$ClientTimeout=100,
        [Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNull()][uri]$BackendUri,
        [Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNull()][securestring]$BackendApiKey,
        [Parameter(Mandatory,ParameterSetName='Backend')][guid]$TargetTenantId,
        [Parameter(ParameterSetName='Backend')][ValidateRange(5,600)][int]$TimeoutSeconds=120,
        [ValidateSet('Preassociated','Associated')][string]$ExpectedAssociationState='Preassociated'
    )
    if ($PSCmdlet.ParameterSetName -eq 'Direct' -and $TenantId -eq [guid]::Empty) { throw 'TenantId must not be empty.' }
    if (-not $PSBoundParameters.ContainsKey('DeviceName') -or $DeviceName -isnot [string]) {
        throw 'Supply -DeviceName explicitly as a string.'
    }
    if ($DeviceName.Length -eq 0) {
        $PSBoundParameters['ClearAssignment'] = $true
        if (-not $PSBoundParameters.ContainsKey('Confirm')) { $PSBoundParameters['Confirm'] = $true }
    }
    Set-WindowsDeviceLinkDeviceNameCore @PSBoundParameters
}

