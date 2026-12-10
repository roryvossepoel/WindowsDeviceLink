<#
Offline smoke tests for the standalone experimental name probe.
No Graph connection, installed SDK, tenant or hardware is needed.
Run this explicitly; the regular module CI remains unchanged.
#>
#Requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$probe = Join-Path $PSScriptRoot 'Test-AssignedDeviceNameContract.ps1'
$tenant = [guid]'11111111-1111-1111-1111-111111111111'
$association = [guid]'22222222-2222-2222-2222-222222222222'
$serial = 'TEST-SERIAL'
$desiredName = 'EXAMPLE-PC-002'
$baseArgs = @{ TenantId = $tenant; AssociationId = $association; ExpectedSerialNumber = $serial }

function Assert-ProbeTest {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}

# The mutable state object is shared by these local mock functions and the invoked probe.
$state = @{
    Scenario = ''
    Calls = (New-Object 'System.Collections.Generic.List[string]')
    StoredName = $null
    NamePresent = $false
    PatchBody = $null
}

function Get-MgContext {
    $id = if ($state.Scenario -eq 'WrongTenant') { [guid]::Empty } else { $tenant }
    [pscustomobject]@{ TenantId = $id.ToString() }
}

function Invoke-MgGraphRequest {
    param([string]$Method,[string]$Uri,[string]$Body,[string]$ContentType,[string]$ErrorAction)
    $state.Calls.Add($Method)
    if ($Uri -ne "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$association") {
        throw 'Unexpected request target.'
    }
    if ($Method -eq 'GET') {
        if ($state.Scenario -eq 'ReadbackFails' -and $state.Calls.Contains('PATCH')) { throw 'Synthetic read-back failure.' }
        $record = @{
            id = $association.ToString()
            serialNumber = $serial
            associationState = 'preassociated'
            managedDeviceId = [guid]::Empty.ToString()
            managedDeviceName = $null
        }
        if ($state.Scenario -eq 'WrongId') { $record.id = [guid]::Empty.ToString() }
        if ($state.Scenario -eq 'WrongSerial') { $record.serialNumber = 'OTHER-SERIAL' }
        if ($state.Scenario -eq 'Associated') { $record.associationState = 'associated' }
        if ($state.Scenario -eq 'ManagedLink') { $record.managedDeviceId = '33333333-3333-3333-3333-333333333333' }
        if ($state.Scenario -eq 'MissingManagedLink') { $record.Remove('managedDeviceId') }
        if ($state.NamePresent) { $record.displayName = $state.StoredName }
        return $record
    }
    if ($Method -ne 'PATCH') { throw 'Unexpected HTTP method.' }
    $state.PatchBody = $Body
    if ($ContentType -ne 'application/json') { throw 'Incorrect content type.' }
    if ($state.Scenario -eq 'PatchFails') { throw 'Synthetic HTTP 400.' }
    if ($state.Scenario -eq 'MissingReadback') { return }
    $state.NamePresent = $true
    $state.StoredName = if ($state.Scenario -eq 'Mismatch') { 'DEVICE-OTHER' } else { ($Body | ConvertFrom-Json).displayName }
}

$cases = @(
    @{ Name='ReadOnly'; Apply=$false; Patches=0; Gets=1 }
    @{ Name='WhatIf'; Apply=$true; Preview=$true; Patches=0; Gets=1 }
    @{ Name='SameName'; Apply=$true; Patches=0; Gets=1 }
    @{ Name='Success'; Apply=$true; Patches=1; Gets=3 }
    @{ Name='WrongTenant'; Apply=$true; Patches=0; Gets=0; Error='expected tenant' }
    @{ Name='WrongId'; Apply=$true; Patches=0; Gets=1; Error='expected association ID' }
    @{ Name='WrongSerial'; Apply=$true; Patches=0; Gets=1; Error='expected association ID' }
    @{ Name='Associated'; Apply=$true; Patches=0; Gets=1; Error='requires a pre-associated record' }
    @{ Name='ManagedLink'; Apply=$true; Patches=0; Gets=1; Error='requires a pre-associated record' }
    @{ Name='MissingManagedLink'; Apply=$true; Patches=0; Gets=1; Error='requires a pre-associated record' }
    @{ Name='PatchFails'; Apply=$true; Patches=1; Gets=2; Error='Synthetic HTTP 400' }
    @{ Name='MissingReadback'; Apply=$true; Patches=1; Gets=3; Error='could not be verified' }
    @{ Name='Mismatch'; Apply=$true; Patches=1; Gets=3; Error='could not be verified' }
    @{ Name='ReadbackFails'; Apply=$true; Patches=1; Gets=3; Error='Synthetic read-back failure' }
)

foreach ($case in $cases) {
    $state.Scenario = $case.Name
    $state.Calls.Clear()
    $state.NamePresent = ($case.Name -eq 'SameName')
    $state.StoredName = if ($state.NamePresent) { $desiredName } else { $null }
    $state.PatchBody = $null
    $arguments = $baseArgs.Clone()
    if ($case.Apply) {
        $arguments.Apply = $true
        $arguments.DeviceName = $desiredName
        $arguments.Confirm = $false
    }
    if ($case.Preview) { $arguments.WhatIf = $true }

    $failure = $null
    $observations = @()
    try { $observations = @(& $probe @arguments) }
    catch { $failure = $_.Exception.Message }

    Assert-ProbeTest (@($state.Calls | Where-Object { $_ -eq 'PATCH' }).Count -eq $case.Patches) "$($case.Name): unexpected PATCH count."
    Assert-ProbeTest (@($state.Calls | Where-Object { $_ -eq 'GET' }).Count -eq $case.Gets) "$($case.Name): unexpected GET count."
    if ($case.Error) {
        Assert-ProbeTest ($failure -like "*$($case.Error)*") "$($case.Name): incorrect error '$failure'."
    }
    else {
        Assert-ProbeTest (-not $failure) "$($case.Name): unexpected error '$failure'."
    }
    if ($case.Patches -eq 1) {
        $payload = $state.PatchBody | ConvertFrom-Json
        Assert-ProbeTest ($payload.displayName -ceq $desiredName -and @($payload.PSObject.Properties).Count -eq 1) "$($case.Name): unexpected PATCH body."
    }
    if ($case.Name -eq 'ReadOnly') {
        Assert-ProbeTest ($observations.Count -eq 1 -and -not $observations[0].DisplayNamePresent) 'Read-only must distinguish absent property.'
    }
    if ($case.Name -eq 'Success') {
        Assert-ProbeTest ($observations.Count -eq 2 -and $observations[1].DisplayName -ceq $desiredName -and $observations[1].DisplayNamePresent) 'Successful write must return verified after-state.'
    }
    Write-Host "PASS: $($case.Name)"
}
Write-Host 'Assigned name probe smoke tests completed.'

