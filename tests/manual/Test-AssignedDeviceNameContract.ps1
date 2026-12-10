<#
.SYNOPSIS
Experimental, standalone Device Association name contract probe for issue #84.

.DESCRIPTION
Read-only by default. With -Apply and -DeviceName, attempts the observed portal
PATCH once (one logical SDK call), then reads back and verifies the assigned name.
This is not a supported WindowsDeviceLink feature. Use only a disposable,
pre-associated test record. It does not import, delete, enroll, reset firmware,
or attempt to clear a name. The existing Graph SDK session must explicitly
target the supplied tenant. The SDK may apply its own transport retry policy.

.EXAMPLE
.\Test-AssignedDeviceNameContract.ps1 -TenantId $tenantId -AssociationId $associationId -ExpectedSerialNumber $serialNumber

.EXAMPLE
.\Test-AssignedDeviceNameContract.ps1 -TenantId $tenantId -AssociationId $associationId -ExpectedSerialNumber $serialNumber -DeviceName 'EXAMPLE-PC-002' -Apply -WhatIf
#>
#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]
param(
    [Parameter(Mandatory)][guid]$TenantId,
    [Parameter(Mandatory)][guid]$AssociationId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ExpectedSerialNumber,
    [ValidateNotNullOrEmpty()][string]$DeviceName,
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'
if ($TenantId -eq [guid]::Empty -or $AssociationId -eq [guid]::Empty) {
    throw 'Tenant and association IDs must be non-empty GUIDs.'
}
if ($Apply -and -not $PSBoundParameters.ContainsKey('DeviceName')) {
    throw '-Apply requires an explicit -DeviceName.'
}
if ($PSBoundParameters.ContainsKey('DeviceName') -and -not $Apply) {
    throw 'To preview a mutation, specify -Apply -WhatIf. Omit -DeviceName for read-only inspection.'
}
# Conservative test subset, not a claim about the full service naming rules.
if ($Apply -and ($DeviceName -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9-]{0,13}[A-Za-z0-9])?$' -or
    $DeviceName -match '^[0-9]+$')) {
    throw 'Use a synthetic test name of 1-15 ASCII letters, digits or internal hyphens, not all numeric.'
}

function Assert-ProbeGraphContext {
    $context = Get-MgContext
    if (-not $context -or [string]$context.TenantId -ne $TenantId.ToString()) {
        throw 'Graph is not connected to the expected tenant. Authenticate explicitly before running this probe.'
    }
}

function Test-ProbeField {
    param([Parameter(Mandatory)]$Record, [Parameter(Mandatory)][string]$Name)
    if ($Record -is [System.Collections.IDictionary]) { return $Record.Contains($Name) }
    return ($null -ne $Record.PSObject.Properties[$Name])
}

function Get-ProbeRecord {
    Assert-ProbeGraphContext
    $record = Invoke-MgGraphRequest -Method GET -Uri $uri -ErrorAction Stop
    if ($null -eq $record -or [string]$record.id -ne $AssociationId.ToString() -or
        -not [string]::Equals([string]$record.serialNumber, $ExpectedSerialNumber, [StringComparison]::OrdinalIgnoreCase) -or
        [string]::IsNullOrWhiteSpace([string]$record.associationState)) {
        throw 'GET did not return the expected association ID, serial and state. No mutation is permitted.'
    }
    return $record
}

function New-ProbeObservation {
    param([Parameter(Mandatory)]$Record, [Parameter(Mandatory)][string]$Phase)
    [pscustomobject]@{
        Phase = $Phase
        AssociationState = [string]$Record.associationState
        DisplayNamePresent = (Test-ProbeField -Record $Record -Name 'displayName')
        DisplayName = $Record.displayName
        ManagedDeviceNamePresent = (Test-ProbeField -Record $Record -Name 'managedDeviceName')
        ManagedDeviceName = $Record.managedDeviceName
    }
}

$uri = 'https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/{0}' -f $AssociationId
$before = Get-ProbeRecord
$observation = New-ProbeObservation -Record $before -Phase 'Before'
$observation
if (-not $Apply) { return }

if ([string]$before.associationState -ne 'preassociated' -or
    -not (Test-ProbeField -Record $before -Name 'managedDeviceId') -or
    (-not [string]::IsNullOrWhiteSpace([string]$before.managedDeviceId) -and
     [string]$before.managedDeviceId -ne [guid]::Empty.ToString())) {
    throw 'Write probe requires a pre-associated record with no managed-device link.'
}

if ($observation.DisplayNamePresent -and
    [string]::Equals([string]$observation.DisplayName, $DeviceName, [StringComparison]::Ordinal)) {
    Write-Information 'Requested name already verified; no PATCH sent.' -InformationAction Continue
    return
}

if (-not $PSCmdlet.ShouldProcess('Explicitly selected pre-associated test record', "Experimental assigned-name PATCH to '$DeviceName'")) { return }

# Recheck tenant and record after confirmation, immediately before the mutation.
$before = Get-ProbeRecord
if ([string]$before.associationState -ne 'preassociated' -or
    -not (Test-ProbeField -Record $before -Name 'managedDeviceId') -or
    (-not [string]::IsNullOrWhiteSpace([string]$before.managedDeviceId) -and
     [string]$before.managedDeviceId -ne [guid]::Empty.ToString())) {
    throw 'Record changed or is no longer an eligible pre-associated test record.'
}
$body = @{ displayName = $DeviceName } | ConvertTo-Json -Compress
try {
    $null = Invoke-MgGraphRequest -Method PATCH -Uri $uri -Body $body -ContentType 'application/json' -ErrorAction Stop
}
catch {
    Write-Warning 'PATCH failed; no alternative property, fallback, re-registration or script-level retry was attempted.'
    throw
}

try {
    $after = Get-ProbeRecord
}
catch {
    Write-Warning 'PATCH returned without an error, but read-back failed. Naming outcome is unverified. Do not retry blindly.'
    throw
}
$afterObservation = New-ProbeObservation -Record $after -Phase 'After'
$afterObservation
if ($afterObservation.AssociationState -ne 'preassociated' -or
    -not $afterObservation.DisplayNamePresent -or
    -not [string]::Equals([string]$afterObservation.DisplayName, $DeviceName, [StringComparison]::Ordinal)) {
    throw 'PATCH returned without an error but assigned name could not be verified. Do not treat this as naming success or retry blindly.'
}
Write-Information 'Assigned name verified by GET. OOBE behavior has not been tested.' -InformationAction Continue

