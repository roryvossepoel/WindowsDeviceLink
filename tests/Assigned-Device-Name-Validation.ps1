<#
Hardware- and tenant-independent regression tests for assigned device names.
No real Graph requests, authentication, enrollment or firmware operations.
#>
[CmdletBinding()]
param([string]$ModulePath)
$ErrorActionPreference='Stop'
function Assert-True { param([bool]$Condition,[string]$Message) if (-not $Condition) { throw "FAIL: $Message" } }
if (-not $ModulePath) { $ModulePath=Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1' }
Remove-Module WindowsDeviceLink -Force -ErrorAction SilentlyContinue
Import-Module (Resolve-Path -LiteralPath $ModulePath).Path -Force -ErrorAction Stop
$module=Get-Module WindowsDeviceLink | Select-Object -First 1

$readResults=& $module {
    $base=@{id='11111111-1111-1111-1111-111111111111';serialNumber='TEST-SERIAL';associationState='preassociated';managedDeviceName='ENROLLED-01'}
    foreach ($case in @('Absent','Null','Empty','Named')) {
        $raw=$base.Clone()
        if ($case -eq 'Null') { $raw.displayName=$null }
        if ($case -eq 'Empty') { $raw.displayName='' }
        if ($case -eq 'Named') { $raw.displayName='EXAMPLE-PC-001' }
        $normalized=ConvertTo-WindowsDeviceLinkAssociationResult -Record $raw
        [pscustomobject]@{Case=$case; Known=$normalized.AssignedDeviceNameKnown; Name=$normalized.AssignedDeviceName; Managed=$normalized.ManagedDeviceName}
    }
}
Assert-True ($readResults.Count -eq 4) 'read model returned incorrect number of records.'
Assert-True (-not $readResults[0].Known -and $null -eq $readResults[0].Name) 'omitted name must be unknown.'
Assert-True ($readResults[1].Known -and $null -eq $readResults[1].Name) 'explicit null must be distinguished from absence.'
Assert-True ($readResults[2].Known -and $readResults[2].Name -ceq '') 'empty name must be preserved.'
Assert-True ($readResults[3].Known -and $readResults[3].Name -ceq 'EXAMPLE-PC-001' -and $readResults[3].Managed -ceq 'ENROLLED-01') 'assigned and enrolled names must remain distinct.'
Write-Host 'PASS: assigned name read model'

foreach ($case in @('A','EXAMPLE-PC-002',('A'*63))) {
    & $module { param($Name) Assert-WindowsDeviceLinkDeviceName -DeviceName $Name } $case
}
foreach ($case in @('123','-DEVICE','DEVICE-','DEVICE 01','%SERIAL%',('A'*64),("DEVICE"+[char]10))) {
    $failed=$false
    try { & $module { param($Name) Assert-WindowsDeviceLinkDeviceName -DeviceName $Name } $case }
    catch { $failed=$true }
    Assert-True $failed 'invalid or template name should be rejected.'
}
Write-Host 'PASS: conservative literal-name input checks'

$transport=& $module {
    $calls=New-Object 'System.Collections.Generic.List[object]'
    $request={param($Uri,$Body,$Sdk,$AccessToken) $calls.Add([pscustomobject]@{Uri=$Uri;Body=$Body;Sdk=$Sdk;Token=$AccessToken})}
    $uri='https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/11111111-1111-1111-1111-111111111111'
    Invoke-WindowsDeviceLinkGraphAssignedNamePatch -Uri $uri -DeviceName 'EXAMPLE-PC-002' -SdkMode -RequestScript $request
    Invoke-WindowsDeviceLinkGraphAssignedNamePatch -Uri $uri -DeviceName 'EXAMPLE-PC-002' -AccessToken 'synthetic-token' -RequestScript $request
    $failure=$null
    try {
        Invoke-WindowsDeviceLinkGraphAssignedNamePatch -Uri $uri -DeviceName 'EXAMPLE-PC-002' -AccessToken 'synthetic-token' -RequestScript { throw 'HTTP 400 Bearer synthetic-token' }
    } catch { $failure=$_.Exception.Message }
    [pscustomobject]@{Calls=@($calls.ToArray());Error=$failure}
}
Assert-True ($transport.Calls.Count -eq 2) 'transport must send one logical PATCH per call.'
foreach ($call in $transport.Calls) {
    $payload=$call.Body | ConvertFrom-Json
    Assert-True (@($payload.PSObject.Properties).Count -eq 1 -and $payload.displayName -ceq 'EXAMPLE-PC-002') 'PATCH must contain only displayName.'
}
Assert-True ($transport.Calls[0].Sdk -and -not $transport.Calls[1].Sdk) 'SDK/native dispatch was not preserved.'
Assert-True ($transport.Error -like '*HTTP 400*' -and $transport.Error -notlike '*synthetic-token*') 'PATCH errors must be actionable and redacted.'
Write-Host 'PASS: name PATCH transport'

$cases=@(
    @{Name='NewName';Reads=3;Patches=1;Success=$true;Changed=$true;Status='Verified'}
    @{Name='Sdk';Reads=3;Patches=1;Success=$true;Changed=$true;Status='Verified'}
    @{Name='UnknownBefore';Reads=3;Patches=1;Success=$true;Changed=$true;Status='Verified'}
    @{Name='SameName';Reads=1;Patches=0;Success=$true;Changed=$false;Status='Verified'}
    @{Name='WhatIf';Reads=1;Patches=0;Success=$false;Changed=$false;Status='Skipped'}
    @{Name='WrongTenant';Reads=0;Patches=0;Error='expected tenant'}
    @{Name='WrongSerial';Reads=1;Patches=0;Error='mismatched Device Association record'}
    @{Name='WrongId';Reads=1;Patches=0;Error='mismatched Device Association record'}
    @{Name='Associated';Reads=1;Patches=0;Error='requires a pre-associated record'}
    @{Name='ManagedLink';Reads=1;Patches=0;Error='requires a pre-associated record'}
    @{Name='MissingManagedLink';Reads=1;Patches=0;Error='requires a pre-associated record'}
    @{Name='StateChanged';Reads=2;Patches=0;Error='requires a pre-associated record'}
    @{Name='PatchError';Reads=2;Patches=1;Success=$false;Changed=$false;Status='Unverified'}
    @{Name='MissingAfter';Reads=3;Patches=1;Success=$false;Changed=$false;Status='Unverified'}
    @{Name='WrongAfter';Reads=3;Patches=1;Success=$false;Changed=$false;Status='Unverified'}
    @{Name='ReadbackError';Reads=3;Patches=1;Success=$false;Changed=$false;Status='Unverified'}
)
foreach ($case in $cases) {
    $outcome=& $module {
        param($Scenario)
        $tenant=[guid]'22222222-2222-2222-2222-222222222222'
        $association=[guid]'11111111-1111-1111-1111-111111111111'
        $state=@{Reads=0;Patches=0;Name='EXAMPLE-PC-001'}
        if ($Scenario -eq 'SameName') { $state.Name='EXAMPLE-PC-002' }
        function Get-MgContext {
            [pscustomobject]@{TenantId=if($Scenario -eq 'WrongTenant'){'33333333-3333-3333-3333-333333333333'}else{$tenant.ToString()};AuthType='Delegated'}
        }
        function Invoke-WindowsDeviceLinkGraphGet {
            param($Uri,[switch]$SdkMode,$AccessToken)
            $state.Reads++
            if ($Uri -ne "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$association") { throw 'Wrong URI.' }
            if ($Scenario -eq 'ReadbackError' -and $state.Patches -gt 0) { throw 'Synthetic read-back error.' }
            $raw=@{id=$association.ToString();serialNumber='TEST-SERIAL';associationState='preassociated';managedDeviceId=[guid]::Empty.ToString();managedDeviceName=$null;displayName=$state.Name}
            if ($Scenario -eq 'WrongSerial') { $raw.serialNumber='OTHER-SERIAL' }
            if ($Scenario -eq 'WrongId') { $raw.id='44444444-4444-4444-4444-444444444444' }
            if ($Scenario -eq 'Associated' -or ($Scenario -eq 'StateChanged' -and $state.Reads -eq 2)) { $raw.associationState='associated' }
            if ($Scenario -eq 'ManagedLink') { $raw.managedDeviceId='55555555-5555-5555-5555-555555555555' }
            if ($Scenario -eq 'MissingManagedLink') { $raw.Remove('managedDeviceId') }
            if (($Scenario -eq 'UnknownBefore' -and $state.Patches -eq 0) -or ($Scenario -eq 'MissingAfter' -and $state.Patches -gt 0)) { $raw.Remove('displayName') }
            $raw
        }
        function Invoke-WindowsDeviceLinkGraphAssignedNamePatch {
            param($Uri,$DeviceName,[switch]$SdkMode,$AccessToken)
            $state.Patches++
            if ($DeviceName -cne 'EXAMPLE-PC-002') { throw 'Wrong requested name.' }
            if ($Scenario -eq 'PatchError') { throw 'Synthetic HTTP 400.' }
            if ($Scenario -ne 'WrongAfter') { $state.Name=$DeviceName }
        }
        $params=@{AssociationId=$association;TenantId=$tenant;ExpectedSerialNumber='TEST-SERIAL';DeviceName='EXAMPLE-PC-002';Confirm=$false}
        if ($Scenario -in @('Sdk','WrongTenant')) { $params.SdkMode=$true } else { $params.AccessToken='synthetic-token' }
        if ($Scenario -eq 'WhatIf') { $params.WhatIf=$true }
        $errorMessage=$null; $result=$null
        try { $result=Set-WindowsDeviceLinkAssignedNameWithContext @params }
        catch { $errorMessage=$_.Exception.Message }
        [pscustomobject]@{Result=$result;Error=$errorMessage;Reads=$state.Reads;Patches=$state.Patches}
    } $case.Name
    Assert-True ($outcome.Reads -eq $case.Reads -and $outcome.Patches -eq $case.Patches) "$($case.Name): unexpected read/write count."
    if ($case.Error) {
        Assert-True ($outcome.Error -like "*$($case.Error)*") "$($case.Name): unexpected error '$($outcome.Error)'."
    } else {
        Assert-True (-not $outcome.Error -and $outcome.Result.Success -eq $case.Success -and $outcome.Result.Changed -eq $case.Changed -and $outcome.Result.Status -eq $case.Status) "$($case.Name): incorrect result."
        if ($case.Success) { Assert-True ($outcome.Result.AssignedDeviceNameKnown -and $outcome.Result.AssignedDeviceName -ceq 'EXAMPLE-PC-002') "$($case.Name): name not verified." }
        if ($case.Status -eq 'Unverified') { Assert-True (-not $outcome.Result.RetrySafe) "$($case.Name): ambiguous write must not be blindly retryable." }
    }
    Write-Host "PASS: $($case.Name)"
}

# Exercise the exported Interactive path with Graph SDK doubles at the wire boundary.
# A managed-device link must neither block nor become the target of an assignment.
$associatedCases = @(
    @{Name='Enrolled';Reads=3;Patches=1;Status='Verified'}
    @{Name='NotEnrolled';Reads=3;Patches=1;Status='Verified'}
    @{Name='EnrollmentMissing';Reads=3;Patches=1;Status='Verified'}
    @{Name='SameName';Reads=1;Patches=0;Status='Verified'}
    @{Name='WhatIf';Reads=1;Patches=0;Status='Skipped'}
    @{Name='Default';Reads=1;Patches=0;Error='requires a pre-associated record'}
    @{Name='NoSerial';Reads=0;Patches=0;Error='Specify -SerialNumber'}
    @{Name='WrongTenant';Reads=0;Patches=0;Error='differs from the requested tenant'}
    @{Name='AccountChanged';Reads=2;Patches=0;Error='signed-in account changed'}
    @{Name='RecordTenant';Reads=1;Patches=0;Error='different tenant'}
    @{Name='WrongSerial';Reads=2;Patches=0;Error='mismatched Device Association record'}
    @{Name='WrongId';Reads=2;Patches=0;Error='mismatched Device Association record'}
    @{Name='DifferentState';Reads=2;Patches=0;Error='expected Associated state'}
    @{Name='StateAfterWrite';Reads=3;Patches=1;Status='Unverified'}
    @{Name='Denied';Reads=2;Patches=1;Status='Unverified'}
    @{Name='StaleName';Reads=3;Patches=1;Status='Unverified'}
)
foreach ($case in $associatedCases) {
    $outcome = & $module {
        param($Scenario)
        $tenant='22222222-2222-2222-2222-222222222222'
        $association='11111111-1111-1111-1111-111111111111'
        $other='33333333-3333-3333-3333-333333333333'
        $expectedUri="https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$association"
        $state=@{Reads=0;Patches=0;Unexpected=0;Name='NEXT-001'}
        if ($Scenario -eq 'SameName') { $state.Name='NEXT-002' }
        function Connect-WindowsDeviceLink {
            [CmdletBinding()]param($TenantId,$Environment,$ClientTimeout)
            if ($TenantId -ne $tenant) { throw 'Incorrect tenant passed for sign-in.' }
        }
        function Get-MgContext {
            [pscustomobject]@{
                AuthType='Delegated'; TokenCredentialType='InteractiveBrowser'; WamEnabled=$true
                Scopes=@('DeviceManagementServiceConfig.ReadWrite.All','Unrelated.Scope')
                Account=if ($Scenario -eq 'AccountChanged' -and $state.Reads -eq 2) { 'other@example.invalid' } else { 'operator@example.invalid' }
                TenantId=if ($Scenario -eq 'WrongTenant') { $other } else { $tenant }
            }
        }
        function Invoke-MgGraphRequest {
            [CmdletBinding()]param($Uri,$Method,$Body,$ContentType)
            if ($Uri -cne $expectedUri -or $Method -notin @('GET','PATCH')) {
                $state.Unexpected++
                throw 'Only the exact Device Association endpoint is allowed.'
            }
            if ($Method -eq 'PATCH') {
                $state.Patches++
                $payload=$Body | ConvertFrom-Json
                if ($ContentType -ne 'application/json' -or @($payload.PSObject.Properties).Count -ne 1 -or $payload.displayName -cne 'NEXT-002') {
                    $state.Unexpected++
                    throw 'PATCH must contain only the assigned displayName.'
                }
                if ($Scenario -eq 'Denied') { throw 'HTTP 403' }
                if ($Scenario -ne 'StaleName') { $state.Name=$payload.displayName }
                return
            }
            $state.Reads++
            $raw=@{
                id=$association; tenantId=$tenant; serialNumber='TEST-SERIAL'; associationState='associated'
                managedDeviceId=$other; managedDeviceName='CURRENT-007'; enrolledDateTime='2026-01-03T08:55:00Z'; displayName=$state.Name
            }
            switch ($Scenario) {
                NotEnrolled { $raw.managedDeviceId=[guid]::Empty.ToString(); $raw.managedDeviceName=$null; $raw.enrolledDateTime=$null }
                EnrollmentMissing { foreach ($key in 'managedDeviceId','managedDeviceName','enrolledDateTime') { $raw.Remove($key) } }
                RecordTenant { $raw.tenantId=$other }
                WrongSerial { if ($state.Reads -eq 2) { $raw.serialNumber='OTHER-SERIAL' } }
                WrongId { if ($state.Reads -eq 2) { $raw.id=$other } }
                DifferentState { if ($state.Reads -eq 2) { $raw.associationState='preassociated' } }
                StateAfterWrite { if ($state.Reads -eq 3) { $raw.associationState='pendingRemoval' } }
            }
            $state.LastRecord=$raw
            $raw
        }
        $arguments=@{
            Method='Interactive'; TenantId=$tenant; AssociationId=$association; SerialNumber='TEST-SERIAL'
            ExpectedAssociationState='Associated'; DeviceName='NEXT-002'; Confirm=$false
        }
        if ($Scenario -eq 'WhatIf') { $arguments.WhatIf=$true }
        if ($Scenario -eq 'Default') { $arguments.Remove('ExpectedAssociationState') }
        if ($Scenario -eq 'NoSerial') { $arguments.Remove('SerialNumber') }
        try {
            $state.Result=Set-WindowsDeviceLinkDeviceName @arguments -InformationVariable evidence
            $state.Log=@($evidence | Where-Object { $_.Tags -contains 'WindowsDeviceLinkNamePatch' })
        }
        catch { $state.Failure=$_.Exception.Message }
        if ($Scenario -eq 'Enrolled') { $state.Record=ConvertTo-WindowsDeviceLinkAssociationResult -Record $state.LastRecord }
        $state
    } $case.Name
    Assert-True ($outcome.Unexpected -eq 0 -and $outcome.Reads -eq $case.Reads -and $outcome.Patches -eq $case.Patches) "$($case.Name): unexpected Interactive calls. $($outcome.Failure)"
    if ($case.Error) {
        Assert-True ($outcome.Failure -like "*$($case.Error)*") "$($case.Name): unexpected error '$($outcome.Failure)'."
    } else {
        $result=$outcome.Result
        Assert-True (-not $outcome.Failure -and $result.Status -eq $case.Status -and $result.Success -eq ($case.Status -eq 'Verified')) "$($case.Name): incorrect verification."
        if ($result.Success) {
            Assert-True ($result.AssignedDeviceNameKnown -and $result.AssignedDeviceName -ceq 'NEXT-002' -and $result.Changed -eq ($case.Patches -eq 1)) "$($case.Name): expected exact name and change result."
        }
        if ($case.Status -eq 'Unverified') { Assert-True (-not $result.RetrySafe) 'Do not retry ambiguous writes.' }
        if ($case.Name -eq 'Enrolled') {
            Assert-True ($outcome.Log.Count -eq 1 -and $outcome.Log[0].MessageData -ceq 'Name PATCH | AuthType=Delegated | TokenCredentialType=InteractiveBrowser | WamEnabled=True | DeviceManagementServiceConfig.ReadWrite.All=True') 'Record the actual SDK write context with no account, token or unrelated scopes.'
            $record=$outcome.Record
            Assert-True ($record.CanUpdateAssociatedName -and $record.AssignedDeviceName -ceq 'NEXT-002' -and $record.ManagedDeviceName -ceq 'CURRENT-007' -and $record.ManagedDeviceId -eq $outcome.LastRecord.managedDeviceId -and $record.EnrolledDateTime -eq $outcome.LastRecord.enrolledDateTime) 'Preserve the current enrollment while changing the assignment.'
        }
    }
}
Write-Host 'PASS: Interactive assigned names before and after enrollment, identity checks and single-field PATCH'

# Explicit clear is a standalone operation. Exercise both real transport helpers
# with the SDK and REST wires mocked. Never treat a missing value as proof.
$clearCases=@(
    @{Name='Enrolled';Status='Verified';Calls='GGPG'}
    @{Name='Preassociated';Status='Verified';Calls='GGPG'}
    @{Name='DeviceCode';Status='Verified';Calls='GGPG'}
    @{Name='NullAfter';Status='Verified';Calls='GGPG'}
    @{Name='AlreadyEmpty';Status='Verified';Calls='G'}
    @{Name='AlreadyNull';Status='Verified';Calls='G'}
    @{Name='NowEmpty';Status='Verified';Calls='GG'}
    @{Name='WhatIf';Status='Skipped';Calls='G'}
    @{Name='MissingBefore';Calls='G'}
    @{Name='UnexpectedValue';Calls='G'}
    @{Name='WhitespaceBefore';Calls='G'}
    @{Name='StaleDraft';Calls='G'}
    @{Name='DifferentName';Calls='GG'}
    @{Name='DifferentAccount';Calls='GG'}
    @{Name='DifferentTenant';Calls='GG'}
    @{Name='DifferentId';Calls='GG'}
    @{Name='DifferentState';Calls='GG'}
    @{Name='DifferentSerial';Calls='GG'}
    @{Name='LostName';Calls='GG'}
    @{Name='PatchFailure';Status='Unverified';Calls='GGP'}
    @{Name='ReadFailure';Status='Unverified';Calls='GGPG'}
    @{Name='MissingAfter';Status='Unverified';Calls='GGPG'}
    @{Name='StaleRead';Status='Unverified';Calls='GGPG'}
    @{Name='DifferentRecordAfter';Status='Unverified';Calls='GGPG'}
    @{Name='InvalidAfter';Status='Unverified';Calls='GGPG'}
    @{Name='NullInput';Calls=''}
    @{Name='OmittedInput';Calls=''}
    @{Name='MissingSerial';Calls=''}
    @{Name='BlankInput';Calls=''}
    @{Name='ArrayInput';Calls=''}
    @{Name='ImplicitClear';Calls=''}
    @{Name='ConflictingIntent';Calls=''}
)
foreach ($case in $clearCases) {
    $probe=& $module {
        param($scenario)
        $tenant='22222222-2222-2222-2222-222222222222'
        $association='11111111-1111-1111-1111-111111111111'
        $other='33333333-3333-3333-3333-333333333333'
        $probe=@{ Calls=''; Logins=0; BadWire=$false; Name='TEST-ONE' }
        function Connect-WindowsDeviceLink { $probe.Logins++ }
        function Get-MgContext {
            $account=if ($scenario -eq 'DifferentAccount' -and $probe.Calls -eq 'GG') { 'changed@example.invalid' } else { 'test@example.invalid' }
            [pscustomobject]@{ TenantId=$tenant; AuthType='Delegated'; Account=$account }
        }
        function Get-WindowsDeviceLinkDeviceCodeToken {
            $probe.Logins++
            [pscustomobject]@{TenantId=$tenant;AccessToken='synthetic'}
        }
        function Invoke-TestAssociationWire {
            param($Uri,$Method,$Body,$ContentType,$NativeCall)
            if ($Uri -cne "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$association" -or
                $Method -notin 'GET','PATCH' -or $NativeCall -ne ($scenario -eq 'DeviceCode')) {
                $probe.BadWire=$true
                throw 'Unexpected endpoint, method or client.'
            }
            if ($Method -eq 'PATCH') {
                $probe.Calls+='P'
                if ($Body -cne '{"displayName":""}' -or $ContentType -ne 'application/json') {
                    $probe.BadWire=$true
                    throw 'Unexpected clear body.'
                }
                if ($scenario -eq 'PatchFailure') { throw 'HTTP 503' }
                if ($scenario -ne 'StaleRead') { $probe.Name='' }
                return
            }
            $probe.Calls+='G'
            $raw=@{ id=$association; tenantId=$tenant; serialNumber='TEST-SERIAL'; associationState='associated'
                    managedDeviceName='ENROLLED-PC'; managedDeviceId=$other; displayName=$probe.Name }
            switch ($scenario) {
                Preassociated { $raw.associationState='preassociated'; $raw.managedDeviceId=$null; $raw.managedDeviceName=$null }
                AlreadyEmpty { $raw.displayName='' }
                AlreadyNull { $raw.displayName=$null }
                MissingBefore { $raw.Remove('displayName') }
                UnexpectedValue { $raw.displayName=@() }
                WhitespaceBefore { $raw.displayName='   ' }
                NowEmpty { if ($probe.Calls -eq 'GG') { $raw.displayName='' } }
                DifferentName { if ($probe.Calls -eq 'GG') { $raw.displayName='REPLACED' } }
                DifferentId { if ($probe.Calls -eq 'GG') { $raw.id=$other } }
                DifferentState { if ($probe.Calls -eq 'GG') { $raw.associationState='preassociated' } }
                DifferentTenant { if ($probe.Calls -eq 'GG') { $raw.tenantId=$other } }
                DifferentSerial { if ($probe.Calls -eq 'GG') { $raw.serialNumber='OTHER-PC' } }
                LostName { if ($probe.Calls -eq 'GG') { $raw.Remove('displayName') } }
                MissingAfter { if ($probe.Calls -eq 'GGPG') { $raw.Remove('displayName') } }
                NullAfter { if ($probe.Calls -eq 'GGPG') { $raw.displayName=$null } }
                InvalidAfter { if ($probe.Calls -eq 'GGPG') { $raw.displayName=$false } }
                ReadFailure { if ($probe.Calls -eq 'GGPG') { throw 'HTTP 403' } }
                DifferentRecordAfter { if ($probe.Calls -eq 'GGPG') { $raw.id=$other } }
            }
            $raw
        }
        function Invoke-MgGraphRequest { param($Uri,$Method,$Body,$ContentType) Invoke-TestAssociationWire $Uri $Method $Body $ContentType $false }
        function Invoke-RestMethod { param($Uri,$Method,$Body,$ContentType,$Headers) Invoke-TestAssociationWire $Uri $Method $Body $ContentType $true }
        $params=@{
            Method='Interactive'; TenantId=$tenant; AssociationId=$association; SerialNumber='TEST-SERIAL'
            ExpectedAssociationState='Associated'; DeviceName=''; Confirm=$false
        }
        switch ($scenario) {
            Preassociated { $params.Remove('ExpectedAssociationState') }
            DeviceCode { $params.Method='DeviceCode' }
            WhatIf { $params.WhatIf=$true; $params.Remove('Confirm') }
            NullInput { $params.DeviceName=$null }
            BlankInput { $params.DeviceName=' ' }
            ArrayInput { $params.DeviceName=@('') }
            OmittedInput { $params.Remove('DeviceName') }
            MissingSerial { $params.Remove('SerialNumber'); $params.Remove('ExpectedAssociationState') }
        }
        try {
            $probe.Result=switch ($scenario) {
                StaleDraft { Set-WindowsDeviceLinkDeviceNameCore @params -ClearAssignment -ExpectedAssignedDeviceName 'TEST-ZERO' }
                ImplicitClear { Set-WindowsDeviceLinkDeviceNameCore @params }
                ConflictingIntent { $params.DeviceName='REPLACE'; Set-WindowsDeviceLinkDeviceNameCore @params -ClearAssignment }
                default { Set-WindowsDeviceLinkDeviceName @params }
            }
        } catch { $probe.Failure=$_.Exception.Message }
        $probe
    } $case.Name
    $result=$probe.Result
    Assert-True (-not $probe.BadWire -and $probe.Calls -ceq $case.Calls) "Clear $($case.Name): unexpected calls $($probe.Calls). $($probe.Failure)"
    if (-not $case.Calls) { Assert-True ($probe.Logins -eq 0) 'Invalid clear unexpectedly attempted sign-in.' }
    if (-not $case.Status) {
        Assert-True ($probe.Failure -and -not $result) "Clear $($case.Name): expected refusal."
    } else {
        Assert-True (-not $probe.Failure -and $result.Status -eq $case.Status -and $result.Success -eq ($case.Status -eq 'Verified')) "Clear $($case.Name): incorrect result. $($probe.Failure)"
        if ($result.Success) {
            Assert-True ($result.AssignedDeviceNameKnown -and [string]::IsNullOrEmpty($result.AssignedDeviceName) -and $result.Changed -eq ($probe.Calls -eq 'GGPG')) "Clear $($case.Name): expected verified empty assignment."
        }
        if ($case.Status -eq 'Unverified') { Assert-True (-not $result.RetrySafe) 'Ambiguous clear must not be blindly retryable.' }
    }
}
Write-Host "PASS: $($clearCases.Count) standalone clear cases including the exact Graph request, identity guards and read-back"

foreach ($scenario in @('Omitted','Success','Failure')) {
    $outcome=& $module {
        param($Scenario)
        $tenant='22222222-2222-2222-2222-222222222222'
        $state=@{Imports=0;NameUpdates=0}
        function Invoke-WindowsDeviceLinkGraphRegistration {
            param($InputObject,$AccessToken,$TenantId)
            $state.Imports++
            ConvertTo-WindowsDeviceLinkAssociationResult -Record @{id='11111111-1111-1111-1111-111111111111';serialNumber='TEST-SERIAL';associationState='preassociated'} -TenantId $TenantId -ResultType Registration
        }
        function Set-WindowsDeviceLinkAssignedNameWithContext {
            [CmdletBinding(SupportsShouldProcess)] param($AssociationId,$TenantId,$ExpectedSerialNumber,$DeviceName,[switch]$SdkMode,$AccessToken)
            $state.NameUpdates++
            if ($Scenario -eq 'Failure') { throw 'Synthetic verification failure.' }
            [pscustomobject]@{Success=$true;Changed=$true;AssignedDeviceName=$DeviceName;AssignedDeviceNameKnown=$true;Status='Verified';RetrySafe=$true}
        }
        $inputObject=[pscustomobject]@{SerialNumber='TEST-SERIAL';DeviceLink='synthetic-device-link'}
        $inputObject.PSObject.TypeNames.Insert(0,'Windows.DeviceLink.Information')
        $parameters=@{InputObject=$inputObject;Method='AccessToken';TenantId=$tenant;AccessToken=(ConvertTo-SecureString 'synthetic-token' -AsPlainText -Force);Confirm=$false}
        if ($Scenario -ne 'Omitted') { $parameters.DeviceName='EXAMPLE-PC-002' }
        $result=Register-WindowsDeviceLinkCore @parameters
        [pscustomobject]@{Result=$result;Imports=$state.Imports;NameUpdates=$state.NameUpdates}
    } $scenario
    Assert-True ($outcome.Imports -eq 1) "$scenario must perform only one registration."
    if ($scenario -eq 'Omitted') {
        Assert-True ($outcome.NameUpdates -eq 0 -and -not $outcome.Result.PSObject.Properties['NameUpdateResult']) 'omitted option must not mutate name or add a naming outcome.'
    } else {
        Assert-True ($outcome.NameUpdates -eq 1 -and $outcome.Result.RegistrationSucceeded -and $outcome.Result.Id -eq '11111111-1111-1111-1111-111111111111') "$scenario must retain the association identity."
        Assert-True ($outcome.Result.NameUpdateSucceeded -eq ($scenario -eq 'Success')) "$scenario name outcome is incorrect."
        if ($scenario -eq 'Failure') { Assert-True (-not $outcome.Result.Success -and -not $outcome.Result.RetrySafe) 'partial success must not be reported as a successful retryable registration.' }
    }
    Write-Host "PASS: registration / $scenario"
}

foreach ($scenario in @('Omitted','NewName','ExistingName','Failure','CompletionBlocked','InvalidName','Preview')) {
    $outcome=& $module {
        param($Scenario)
        $tenant='22222222-2222-2222-2222-222222222222'
        $id='11111111-1111-1111-1111-111111111111'
        $state=@{Tokens=0;Imports=0;NameUpdates=0;Completions=0}
        function Test-WindowsDeviceLinkSupport { [pscustomobject]@{Supported=$true;Environment='Windows';ActivationMode='RegisteredWinRT'} }
        function Get-WindowsDeviceLinkDeviceCodeToken {
            param($TenantId,$ClientId)
            $state.Tokens++
            [pscustomobject]@{TenantId=$tenant;AccessToken='synthetic-delegated-token'}
        }
        function Get-WindowsDeviceLinkStatusCore {
            param($Online,$Method,$Environment,$ClientTimeout,$TimeoutSeconds,$TenantId,$AccessToken)
            if ($Method -ne 'AccessToken' -or -not $AccessToken -or $TenantId -ne $tenant) { throw 'Authentication context was not reused.' }
            $present=$state.Imports -gt 0 -or $Scenario -eq 'ExistingName'
            [pscustomobject]@{
                SerialNumber='TEST-SERIAL';LinkId='synthetic-link';TenantId=$tenant
                State=if($present){'Preassociated'}else{'LocalOnly'}
                AssociationId=if($present){$id}else{$null}
                AssociationState=if($present){'preassociated'}else{'NotAssociated'}
                AssignedDeviceName=$null;AssignedDeviceNameKnown=$true;FirmwareVariablesPresent='2/4'
            }
        }
        function Test-WindowsDeviceLinkHealth {
            param([Parameter(ValueFromPipeline)]$InputObject)
            process { [pscustomobject]@{State=$InputObject.State;Summary='Synthetic status';Severity='Information';RecommendedAction='None'} }
        }
        function Get-WindowsDeviceLink { param($TimeoutSeconds) [pscustomobject]@{SerialNumber='TEST-SERIAL';DeviceLink='synthetic-device-link'} }
        function Register-WindowsDeviceLinkCore {
            param($Method,$Environment,$ClientTimeout,$TenantId,$AccessToken,$InputObject,$Confirm)
            $state.Imports++
            [pscustomobject]@{Id=$id;TenantId=$tenant}
        }
        function Set-WindowsDeviceLinkAssignedNameWithContext {
            [CmdletBinding(SupportsShouldProcess)] param($AssociationId,$TenantId,$ExpectedSerialNumber,$DeviceName,[switch]$SdkMode,$AccessToken)
            $state.NameUpdates++
            if ($AssociationId -ne $id -or $TenantId -ne $tenant -or $ExpectedSerialNumber -ne 'TEST-SERIAL' -or $AccessToken -ne 'synthetic-delegated-token') { throw 'Naming lost verified identity/authentication.' }
            $success=$Scenario -notin @('Failure','CompletionBlocked')
            [pscustomobject]@{Success=$success;Changed=$success;Status=if($success){'Verified'}else{'Unverified'};RetrySafe=$success;AssignedDeviceName=if($success){$DeviceName}else{$null};AssignedDeviceNameKnown=$success;Message=if($success){'Synthetic verified name.'}else{'Synthetic naming failure.'}}
        }
        function Complete-WindowsDeviceLinkAssociation {
            param($TimeoutSeconds,$Confirm)
            $state.Completions++
            throw 'Completion must not run in this scenario.'
        }
        $params=@{Method='DeviceCode';TenantId=$tenant;Confirm=$false}
        if ($Scenario -ne 'Omitted') { $params.DeviceName=if($Scenario -eq 'InvalidName'){'123'}else{'EXAMPLE-PC-002'} }
        if ($Scenario -eq 'Preview') { $params.WhatIf=$true }
        $result=$null; $failure=$null
        try {
            if ($Scenario -eq 'CompletionBlocked') { $result=Initialize-WindowsDeviceLinkCore @params -Associate }
            else { $result=Set-WindowsDeviceLinkTenantCore @params }
        }
        catch { $failure=$_.Exception.Message }
        [pscustomobject]@{Result=$result;Error=$failure;Tokens=$state.Tokens;Imports=$state.Imports;NameUpdates=$state.NameUpdates;Completions=$state.Completions}
    } $scenario
    Assert-True ($outcome.Completions -eq 0) "$scenario must not complete local association."
    if ($scenario -eq 'InvalidName') {
        Assert-True ($outcome.Error -like '*individual name*' -and $outcome.Tokens -eq 0 -and $outcome.Imports -eq 0 -and $outcome.NameUpdates -eq 0) 'invalid name must fail before authentication or registration.'
    } else {
        Assert-True (-not $outcome.Error -and $outcome.Tokens -eq 1) "$scenario must reuse one delegated authentication context: $($outcome.Error)"
        $expectedImports=if($scenario -in @('ExistingName','Preview')){0}else{1}
        $expectedNames=if($scenario -in @('Omitted','Preview')){0}else{1}
        Assert-True ($outcome.Imports -eq $expectedImports -and $outcome.NameUpdates -eq $expectedNames) "$scenario had unexpected mutations."
        if ($scenario -eq 'Omitted') { Assert-True ($outcome.Result.Success -and -not $outcome.Result.PSObject.Properties['NameUpdateResult']) 'omitted name changed the existing tenant assignment contract.' }
        elseif ($scenario -eq 'Preview') { Assert-True (-not $outcome.Result.Changed) 'WhatIf must not change registration or name.' }
        elseif ($scenario -in @('Failure','CompletionBlocked')) {
            Assert-True (-not $outcome.Result.NameUpdateResult.Success -and $outcome.Result.AssociationId -eq '11111111-1111-1111-1111-111111111111') 'naming failure must retain the successful registration identity.'
            if ($scenario -eq 'Failure') { Assert-True (-not $outcome.Result.Success -and -not $outcome.Result.RetrySafe) 'partial tenant assignment must be explicit and not blindly retryable.' }
        } else {
            Assert-True ($outcome.Result.Success -and $outcome.Result.Changed -and $outcome.Result.NameUpdateResult.AssignedDeviceName -eq 'EXAMPLE-PC-002') 'named tenant assignment did not report verified success.'
        }
    }
    Write-Host "PASS: tenant assignment / $scenario"
}


# A fresh GUI lookup must keep the enrolled name distinct from the assignment.
$status = & $module {
    function Test-WindowsDeviceLinkSupport { [pscustomobject]@{Supported=$false} }
    function Get-WindowsDeviceLinkFirmwareState {}
    function Get-CimInstance { [pscustomobject]@{SerialNumber='TEST-SERIAL'} }
    function Connect-WindowsDeviceLink {}
    function Get-MgContext { [pscustomobject]@{TenantId='22222222-2222-2222-2222-222222222222'; AuthType='Delegated'} }
    function Invoke-MgGraphRequest {
        param($Uri,$Method)
        if ($Method -ne 'GET' -or $Uri -notlike 'https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices?*') { throw 'Unexpected operation.' }
        @{value=@(@{
            id='11111111-1111-1111-1111-111111111111'; serialNumber='TEST-SERIAL'; associationState='associated'
            displayName='NEXT-002'; managedDeviceName='CURRENT-007'; managedDeviceId='33333333-3333-3333-3333-333333333333'
            enrolledDateTime='2026-01-03T08:55:00Z'
        })}
    }
    Get-WindowsDeviceLinkStatus -Method Interactive -Online
}
Assert-True ($status.CanUpdateAssociatedName -and $status.AssociationPresent -and $status.AssignedDeviceNameKnown -and $status.AssignedDeviceName -ceq 'NEXT-002' -and $status.ManagedDeviceName -ceq 'CURRENT-007' -and $status.EnrolledDateTime) "Interactive status lost assignment or enrollment. $($status.AssociationError)"
Write-Host 'PASS: fresh Interactive status retains enrollment and allows the next assignment.'
Write-Host 'Assigned device name regression set completed.'
