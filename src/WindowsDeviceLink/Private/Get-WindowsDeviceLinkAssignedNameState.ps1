function Test-WindowsDeviceLinkGraphRecordProperty {
    param([Parameter(Mandatory)]$Record, [Parameter(Mandatory)][string]$Name)
    if ($Record -is [System.Collections.IDictionary]) {
        return (@($Record.Keys) -contains $Name)
    }
    return ($null -ne $Record.PSObject.Properties[$Name])
}

function Get-WindowsDeviceLinkAssignedNameState {
    param([Parameter(Mandatory)]$Record)
    $known = Test-WindowsDeviceLinkGraphRecordProperty -Record $Record -Name 'displayName'
    if ($known -and $null -ne $Record.displayName -and $Record.displayName -isnot [string]) { $known=$false }
    [pscustomobject]@{
        Known = $known
        Name = if ($known -and $null -ne $Record.displayName) { [string]$Record.displayName } else { $null }
    }
}

function Test-WindowsDeviceLinkNameTargetState {
    param(
        [Parameter(Mandatory)]$Record,
        [Parameter(Mandatory)][ValidateSet('preassociated','associated')][string]$ExpectedAssociationState
    )

    if ($Record.associationState -isnot [string] -or $Record.associationState -ine $ExpectedAssociationState) {
        return $false
    }
    # The assignment belongs to the association, independent of enrollment.
    # Preserve the existing managed-device guard for pre-association workflows.
    if ($ExpectedAssociationState -eq 'associated') { return $true }
    if (-not (Test-WindowsDeviceLinkGraphRecordProperty -Record $Record -Name 'managedDeviceId')) { return $false }
    $managedId = $Record.managedDeviceId
    return ($null -eq $managedId -or (($managedId -is [string] -or $managedId -is [guid]) -and
        [string]$managedId -in @('',[guid]::Empty.ToString())))
}

function Assert-WindowsDeviceLinkDeviceName {
    param([Parameter(Mandatory)][AllowEmptyString()][ValidateNotNull()][object]$DeviceName, [switch]$ClearAssignment)
    if ($DeviceName -isnot [string]) { throw 'DeviceName must be a string.' }
    if ($ClearAssignment) {
        if ($DeviceName.Length -ne 0) { throw 'A clear request cannot also specify a replacement name.' }
        return
    }
    # Conservative subset of computer names. Do not silently truncate, trim or
    # expand policy templates. The service remains the authority on validation.
    if ($DeviceName -notmatch '\A[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\z' -or
        $DeviceName -match '^[0-9]+$') {
        throw 'Specify an individual name of 1-63 ASCII letters, digits or internal hyphens, not all numeric.'
    }
}
