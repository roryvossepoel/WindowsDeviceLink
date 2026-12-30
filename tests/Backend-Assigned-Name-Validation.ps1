[CmdletBinding()]
param([string]$ModulePath = (Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1'))

$ErrorActionPreference='Stop'
function Assert-True([bool]$Condition,[string]$Message) { if (-not $Condition) { throw "FAIL: $Message" } }
function Import-TestModule {
    Remove-Module WindowsDeviceLink -Force -ErrorAction SilentlyContinue
    Import-Module (Resolve-Path $ModulePath) -Force
    Get-Module WindowsDeviceLink
}
$module=Import-TestModule
$tenant='11111111-1111-1111-1111-111111111111'
$association='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
$key='SYNTHETIC-BACKEND-NAME-SECRET'
$secureKey=ConvertTo-SecureString $key -AsPlainText -Force

$nameCommand=Get-Command Set-WindowsDeviceLinkDeviceName -Module WindowsDeviceLink
Assert-True ($nameCommand.Parameters['BackendApiKey'].ParameterType -eq [securestring]) 'The name-only Backend credential must be SecureString.'
Assert-True ('Backend' -in $nameCommand.Parameters['TargetTenantId'].ParameterSets.Keys -and 'Backend' -notin $nameCommand.Parameters['Method'].ParameterSets.Keys) 'Name-only Direct and Backend parameter sets must remain distinct.'
foreach ($spec in @(@('Set-WindowsDeviceLinkTenant','BackendById'),@('Set-WindowsDeviceLinkTenant','BackendByName'),@('Initialize-WindowsDeviceLink','Backend'))) {
    $command=Get-Command $spec[0] -Module WindowsDeviceLink
    Assert-True ($spec[1] -in $command.Parameters['DeviceName'].ParameterSets.Keys -or '__AllParameterSets' -in $command.Parameters['DeviceName'].ParameterSets.Keys) "DeviceName is missing from $($spec[0])/$($spec[1])."
}
Write-Host 'PASS: naming is exposed through all Backend command parameter sets'

$status=& $module {
    function script:Get-WindowsDeviceLinkStatus { param($TimeoutSeconds,$WindowsManagementServicePath) [pscustomobject]@{SerialNumber='TEST-SERIAL';AssignedDeviceName='STALE-NAME';AssignedDeviceNameKnown=$true} }
    function script:Invoke-WindowsDeviceLinkBackendTenantCatalog {
        param($BackendUri,$BackendApiKey,$TimeoutSeconds)
        [pscustomobject]@{tenants=@([pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';name='Tenant Alpha'})}
    }
    function script:Invoke-WindowsDeviceLinkBackendLookup {
        param($BackendUri,$BackendApiKey,$SerialNumber,$TimeoutSeconds)
        [pscustomobject]@{
            success=$true;serialNumber='TEST-SERIAL';searchedTenantCount=1;successfulTenantCount=1;failedTenantCount=0;matchCount=1;tenantErrors=@()
            tenants=@([pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';success=$true;matchCount=1})
            matches=@([pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';associationId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';serialNumber='TEST-SERIAL';associationState='preassociated';managedDeviceId=[guid]::Empty.ToString();managedDeviceName='ENROLLED-OLD';assignedDeviceName='DEVICE-010';assignedDeviceNameKnown=$true})
        }
    }
    Get-WindowsDeviceLinkBackendStatus -BackendUri 'https://example.test/api/devicelink' -BackendApiKey 'synthetic-key'
}
Assert-True ($status.AssignedDeviceNameKnown -and $status.AssignedDeviceName -ceq 'DEVICE-010' -and $status.ManagedDeviceName -ceq 'ENROLLED-OLD' -and -not $status.ManagedDeviceId) 'Backend status must retain distinct assigned/enrolled names and normalize the empty managed ID.'
Write-Host 'PASS: Backend status maps assigned and enrolled names separately'

foreach ($scenario in @('Verified','MissingProof','WrongTenant','WrongAssociation','WrongSerial','WrongRequestedName','WrongReadback','UnknownReadback','WrongRequest','ReportedFailure','OuterFailure','MissingOuterSuccess','StringOuterSuccess','OuterNameFailure','MissingOuterNameSuccess','WrongOuterIdentity')) {
    $result=& $module {
        param($Scenario,$Tenant,$Association)
        $name=[pscustomobject]@{success=$true;changed=$true;status='Verified';retrySafe=$true;tenantId=$Tenant;associationId=$Association;serialNumber='TEST-SERIAL';requestedDeviceName='DEVICE-010';previousAssignedDeviceName='DEVICE-009';assignedDeviceName='DEVICE-010';assignedDeviceNameKnown=$true;message='Synthetic'}
        $response=[pscustomobject]@{success=$true;nameUpdateSucceeded=$true;requestId='request-1';nameUpdateResult=$name}
        switch ($Scenario) {
            MissingProof { $response.nameUpdateResult=$null }
            WrongTenant { $name.tenantId='22222222-2222-2222-2222-222222222222' }
            WrongAssociation { $name.associationId='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' }
            WrongSerial { $name.serialNumber='ANOTHER-SERIAL' }
            WrongRequestedName { $name.requestedDeviceName='DEVICE-011' }
            WrongReadback { $name.assignedDeviceName='DEVICE-009' }
            UnknownReadback { $name.assignedDeviceNameKnown=$false }
            WrongRequest { $response.requestId='request-2' }
            ReportedFailure { $name.success=$false; $name.status='Unverified'; $response.success=$false; $response.nameUpdateSucceeded=$false }
            OuterFailure { $response.success=$false }
            MissingOuterSuccess { $response.PSObject.Properties.Remove('success') }
            StringOuterSuccess { $response.success='true' }
            OuterNameFailure { $response.nameUpdateSucceeded=$false }
            MissingOuterNameSuccess { $response.PSObject.Properties.Remove('nameUpdateSucceeded') }
            WrongOuterIdentity { $response | Add-Member -NotePropertyName targetTenantId -NotePropertyValue '22222222-2222-2222-2222-222222222222' }
        }
        ConvertTo-WindowsDeviceLinkBackendNameResult -Response $response -TargetTenantId $Tenant -AssociationId $Association -SerialNumber 'TEST-SERIAL' -DeviceName 'DEVICE-010' -RequestId 'request-1'
    } $scenario $tenant $association
    Assert-True ($result.Success -eq ($scenario -eq 'Verified')) "$scenario was incorrectly accepted as verified."
    if ($scenario -ne 'Verified') { Assert-True (-not $result.RetrySafe -and $result.Status -eq 'Unverified') "$scenario must remain unverified and not automatically retryable." }
}
Write-Host 'PASS: exact identity, request, name and read-back proof are required'

$transport=& $module {
    param($Tenant,$Association,$Key)
    $script:NamePosts=0
    $result=Invoke-WindowsDeviceLinkBackendName -BackendUri 'https://example.test/api/devicelink' -BackendApiKey $Key -TargetTenantId $Tenant -AssociationId $Association -SerialNumber 'TEST-SERIAL' -DeviceName 'DEVICE-010' -RequestScript {
        param($Uri,$Headers,$Body,$Timeout)
        $script:NamePosts++
        $request=$Body | ConvertFrom-Json
        if ($request.PSObject.Properties['expectedAssociationState'] -or [string]$Uri -ne 'https://example.test/api/devicelink/name' -or $request.requestType -ne 'DeviceLinkAssignedName' -or $request.deviceName -cne 'DEVICE-010' -or $request.requestId -ne $Headers['X-WindowsDeviceLink-RequestId']) { throw 'Incorrect name payload.' }
        [pscustomobject]@{success=$true;nameUpdateSucceeded=$true;requestId=$request.requestId;nameUpdateResult=[pscustomobject]@{success=$true;changed=$true;status='Verified';tenantId=$request.targetTenantId;associationId=$request.associationId;serialNumber=$request.serialNumber;requestedDeviceName=$request.deviceName;assignedDeviceName=$request.deviceName;assignedDeviceNameKnown=$true}}
    }
    $failed=Invoke-WindowsDeviceLinkBackendName -BackendUri 'https://example.test/api/devicelink' -BackendApiKey $Key -TargetTenantId $Tenant -AssociationId $Association -SerialNumber 'TEST-SERIAL' -DeviceName 'DEVICE-010' -RequestScript {
        param($Uri,$Headers,$Body,$Timeout)
        $script:NamePosts++
        throw "HTTP 504 Bearer $($Headers['X-WindowsDeviceLink-Key'])"
    }
    [pscustomobject]@{Result=$result;Failed=$failed;Posts=$script:NamePosts}
} $tenant $association $key
Assert-True ($transport.Result.Success -and -not $transport.Failed.Success -and $transport.Posts -eq 2) 'The name transport must send one request per invocation and never blindly retry.'
Assert-True (-not $transport.Failed.Message.Contains($key)) 'Backend name transport leaked its API key.'
Write-Host 'PASS: name-only payload, transport failure and secret redaction'

# Test the transport independently of the catalog, including the GUI's original name guard.
$clearChecks=& $module {
    param($Tenant,$Association,$Key)
    $script:NamePosts=0
    $call=@{
        BackendUri='https://example.test/api/devicelink'; BackendApiKey=$Key; TargetTenantId=$Tenant
        AssociationId=$Association; SerialNumber='TEST-SERIAL'; DeviceName=''; ClearAssignment=$true
        ExpectedAssignedDeviceName='DEVICE-010'
        RequestScript={
            param($Uri,$Headers,$Body,$Timeout)
            $script:NamePosts++
            $request=$Body | ConvertFrom-Json
            if ($request.schemaVersion -ne 1 -or $request.requestType -cne 'DeviceLinkAssignedName' -or
                $request.nameAction -cne 'Clear' -or $request.expectedAssignedDeviceName -cne 'DEVICE-010' -or
                $request.PSObject.Properties['deviceName'] -or $request.PSObject.Properties['expectedAssociationState']) {
                throw 'Incorrect pre-associated clear request.'
            }
            $name=[pscustomobject]@{
                success=$true; changed=$true; status='Verified'; tenantId=$request.targetTenantId
                associationId=$request.associationId; serialNumber=$request.serialNumber; associationState='preassociated'
                requestedDeviceName=''; previousAssignedDeviceName='DEVICE-010'; nameAction='Clear'
                assignedDeviceName=''; assignedDeviceNameKnown=$true
            }
            $outer=[pscustomobject]@{
                success=$true; changed=$true; status='Verified'; requestId=$Headers['X-WindowsDeviceLink-RequestId']
                nameUpdateSucceeded=$true; nameUpdateResult=$name; requestedDeviceName=''
                assignedDeviceName=''; assignedDeviceNameKnown=$true
            }
            switch ($script:NameScenario) {
                ExplicitNull { $name.assignedDeviceName=$null; $outer.assignedDeviceName=$null }
                NoOp { $name.changed=$false; $outer.changed=$false; $name.previousAssignedDeviceName=$null }
                Stale { $name.previousAssignedDeviceName='DEVICE-011' }
                MissingName { $name.PSObject.Properties.Remove('assignedDeviceName') }
                MissingOuterName { $outer.PSObject.Properties.Remove('assignedDeviceName') }
                NotCleared { $name.assignedDeviceName='DEVICE-010' }
                MissingRequested { $name.PSObject.Properties.Remove('requestedDeviceName') }
                NullRequested { $outer.requestedDeviceName=$null }
                MissingAction { $name.PSObject.Properties.Remove('nameAction') }
                MissingState { $name.PSObject.Properties.Remove('associationState') }
                MalformedName { $name.assignedDeviceName=@() }
                Whitespace { $name.assignedDeviceName=' ' }
                Unknown { $name.assignedDeviceNameKnown=$false }
                WrongState { $name.associationState='associated' }
                WrongRequest { $outer.requestId='another-request' }
                WrongIdentity { $name.serialNumber='ANOTHER-SERIAL' }
                Failure {
                    $outer.success=$false; $outer.nameUpdateSucceeded=$false; $name.success=$false
                    $name.message="HTTP 500 Bearer $($Headers['X-WindowsDeviceLink-Key'])"
                }
                Timeout { throw 'Timeout during clear.' }
            }
            $outer
        }
    }
    foreach ($invalid in @(
        @{DeviceName=$null}, @{DeviceName=' '}, @{DeviceName='OTHER-PC'}, @{DeviceName=@('')},
        @{ClearAssignment=$false}, @{ExpectedAssignedDeviceName=' '}, @{ExpectedAssignedDeviceName=$null}
    )) {
        $argsForTest=$call.Clone()
        foreach ($field in $invalid.Keys) { $argsForTest[$field]=$invalid[$field] }
        $failed=$false
        try { $null=Invoke-WindowsDeviceLinkBackendName @argsForTest } catch { $failed=$true }
        if (-not $failed -or $script:NamePosts) { throw 'Invalid clear was not blocked before transport.' }
    }
    foreach ($scenario in @('Verified','ExplicitNull','NoOp','Stale','MissingName','MissingOuterName','NotCleared','MissingRequested','NullRequested','MissingAction','MissingState','MalformedName','Whitespace','Unknown','WrongState','WrongRequest','WrongIdentity','Failure','Timeout')) {
        $script:NameScenario=$scenario
        $script:NamePosts=0
        $result=Invoke-WindowsDeviceLinkBackendName @call
        [pscustomobject]@{Scenario=$scenario;Result=$result;Posts=$script:NamePosts}
    }
} $tenant $association $key
foreach ($check in $clearChecks) {
    $result=$check.Result
    $scenario=$check.Scenario
    $verified=$scenario -in @('Verified','ExplicitNull','NoOp')
    Assert-True ($check.Posts -eq 1 -and $result.Success -eq $verified -and $result.RetrySafe -eq $verified) "$scenario returned incorrect clear proof or repeated a write. $($result.Message)"
    Assert-True ($result.Changed -eq ($verified -and $scenario -ne 'NoOp') -and -not $result.Message.Contains($key)) "$scenario reported the wrong change or leaked a key."
    if ($verified) {
        Assert-True ($result.AssignedDeviceNameKnown -and [string]::IsNullOrEmpty($result.AssignedDeviceName) -and $result.RequestedDeviceName -ceq '') "$scenario lacks explicit clear evidence."
    }
}
Write-Host 'PASS: Backend clear requires explicit intent, a matching original name and unambiguous empty read-back'

foreach ($scenario in @('Verified','WhatIf','OldBackend')) {
    $module=Import-TestModule
    & $module {
        param($Scenario)
        $script:NameScenario=$Scenario; $script:NameWrites=0
        function script:Invoke-WindowsDeviceLinkBackendTenantCatalog {
            param($BackendUri,$BackendApiKey,$TimeoutSeconds)
            [pscustomobject]@{capabilities=if($script:NameScenario -eq 'OldBackend'){@('TenantCatalog')}else{@('AssignedDeviceName')};tenants=@([pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';name='Test'})}
        }
        function script:Invoke-WindowsDeviceLinkBackendName {
            param($BackendUri,$BackendApiKey,$TargetTenantId,$AssociationId,$SerialNumber,$DeviceName,$TimeoutSeconds)
            $script:NameWrites++
            [pscustomobject]@{Success=$true;Changed=$true;Status='Verified';RetrySafe=$true;AssignedDeviceName=$DeviceName;AssignedDeviceNameKnown=$true}
        }
    } $scenario
    $threw=$false; $result=$null
    try { $result=Set-WindowsDeviceLinkDeviceName -BackendUri 'https://example.test/api/devicelink' -BackendApiKey $secureKey -TargetTenantId $tenant -AssociationId $association -SerialNumber 'TEST-SERIAL' -DeviceName 'DEVICE-010' -WhatIf:($scenario -eq 'WhatIf') -Confirm:$false } catch { $threw=$true }
    $writes=& $module { $script:NameWrites }
    Assert-True ($writes -eq $(if($scenario -eq 'Verified'){1}else{0})) "$scenario sent an unexpected number of name mutations."
    Assert-True ($threw -eq ($scenario -eq 'OldBackend')) "$scenario capability outcome was incorrect."
}
Write-Host 'PASS: public Backend name command and WhatIf/old-backend gates'

# Mock only the HTTP boundary so catalog validation, request serialization and
# the public command's response verification all run together.
$module=Import-TestModule
& $module {
    param($Tenant,$Association)
    $script:NameTenant=$Tenant
    $script:NameAssociation=$Association
    function script:Get-WindowsDeviceLinkStatus {
        param($TimeoutSeconds,$WindowsManagementServicePath)
        [pscustomobject]@{SerialNumber='TEST-SERIAL';CanUpdateAssociatedName=$true}
    }
    function script:Invoke-RestMethod {
        [CmdletBinding()]
        param($Method,[uri]$Uri,$Headers,$TimeoutSec,$Body,$ContentType)
        $script:NameCalls += "$Method $($Uri.PathAndQuery)"
        if ($Method -eq 'GET' -and $Uri.AbsolutePath -eq '/api/devicelink/tenants') {
            $capabilities=@('TenantCatalog','MultitenantLookup','Reconcile','Offboarding')
            if ($script:NameScenario -ne 'MissingBase') { $capabilities+='AssignedDeviceName' }
            if ($script:NameScenario -ne 'Legacy') { $capabilities+='AssociatedDeviceName' }
            if ($script:NameScenario -in @('Clear','ClearPreview')) { $capabilities+='ClearAssignedDeviceName' }
            return [pscustomobject]@{
                success=$true;apiVersion='1.0';minimumModuleVersion='1.0.0';capabilities=$capabilities
                tenantCount=1;tenants=@([pscustomobject]@{tenantId=$script:NameTenant;name='Test'})
            }
        }
        $record=[pscustomobject]@{
            tenantId=$script:NameTenant;associationId=$script:NameAssociation;serialNumber='TEST-SERIAL'
            associationState='associated';canUpdateAssociatedName=$true
            assignedDeviceName='DEVICE-010';assignedDeviceNameKnown=$true
        }
        switch ($script:NameScenario) {
            MissingState { $record.PSObject.Properties.Remove('associationState') }
            WrongState   { $record.associationState='preassociated' }
            MissingFlag  { $record.PSObject.Properties.Remove('canUpdateAssociatedName') }
            FalseFlag    { $record.canUpdateAssociatedName=$false }
            StringFlag   { $record.canUpdateAssociatedName='false' }
        }
        if ($Method -eq 'POST' -and $Uri.AbsolutePath -eq '/api/devicelink/name') {
            $script:NameBody=$Body | ConvertFrom-Json
            if ($script:NameBody.nameAction -ceq 'Clear') {
                $record.assignedDeviceName=$null
                $record | Add-Member -NotePropertyMembers @{success=$true;changed=$true;status='Verified';requestedDeviceName='';nameAction='Clear';previousAssignedDeviceName='DEVICE-010'}
                return [pscustomobject]@{
                    success=$true;nameUpdateSucceeded=$true;requestId=$Headers['X-WindowsDeviceLink-RequestId'];nameUpdateResult=$record
                    requestedDeviceName='';assignedDeviceName=$null;assignedDeviceNameKnown=$true;changed=$true;status='Verified'
                }
            }
            $record | Add-Member -NotePropertyMembers @{success=$true;changed=$true;status='Verified';requestedDeviceName='DEVICE-010'}
            return [pscustomobject]@{success=$true;nameUpdateSucceeded=$true;requestId=$Headers['X-WindowsDeviceLink-RequestId'];nameUpdateResult=$record}
        }
        if ($Method -eq 'GET' -and $Uri.PathAndQuery -eq '/api/devicelink/lookup?serialNumber=TEST-SERIAL') {
            $record | Add-Member -NotePropertyMembers @{managedDeviceId=$null;managedDeviceName=$null;enrolledDateTime=$null}
            switch ($script:NameScenario) {
                MissingName { $record.PSObject.Properties.Remove('assignedDeviceName') }
                ExplicitNull { $record.assignedDeviceName=$null }
                ExplicitEmpty { $record.assignedDeviceName='' }
                InvalidName { $record.assignedDeviceName=@() }
                MissingId   { $record.PSObject.Properties.Remove('managedDeviceId') }
                MissingDate { $record.PSObject.Properties.Remove('enrolledDateTime') }
                Enrolled    {
                    $record.managedDeviceId='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
                    $record.managedDeviceName='ENROLLED-PC'
                    $record.enrolledDateTime='2026-12-29T09:00:00Z'
                }
            }
            return [pscustomobject]@{
                success=$true;serialNumber='TEST-SERIAL';searchedTenantCount=1;successfulTenantCount=1;failedTenantCount=0;matchCount=1;tenantErrors=@()
                tenants=@([pscustomobject]@{tenantId=$script:NameTenant;success=$true;matchCount=1});matches=@($record)
            }
        }
        throw "Unexpected Backend request: $Method $Uri"
    }
} $tenant $association
$associatedParameters=@{
    BackendUri='https://example.test/api/devicelink';BackendApiKey=$secureKey;TargetTenantId=$tenant
    AssociationId=$association;SerialNumber='TEST-SERIAL';DeviceName='DEVICE-010';ExpectedAssociationState='Associated'
}
foreach ($scenario in @('Verified','Legacy','MissingBase','MissingState','WrongState','MissingFlag','FalseFlag','StringFlag')) {
    & $module { param($Scenario) $script:NameScenario=$Scenario; $script:NameCalls=@(); $script:NameBody=$null } $scenario
    $failure=$null; $result=$null
    try { $result=Set-WindowsDeviceLinkDeviceName @associatedParameters -Confirm:$false } catch { $failure=$_.Exception.Message }
    $calls=& $module { $script:NameCalls -join ', ' }
    if ($scenario -in @('Legacy','MissingBase')) {
        $missing=if ($scenario -eq 'Legacy') { 'AssociatedDeviceName' } else { 'AssignedDeviceName' }
        Assert-True ($calls -eq 'GET /api/devicelink/tenants' -and $failure -match $missing) "Missing $missing capability must block associated writes."
        continue
    }
    Assert-True (-not $failure -and $calls -eq 'GET /api/devicelink/tenants, POST /api/devicelink/name') "$scenario expected one catalog check and one associated name request. $failure"
    $request=& $module { $script:NameBody }
    Assert-True ($request.expectedAssociationState -ceq 'associated' -and $request.targetTenantId -eq $tenant -and $request.associationId -eq $association -and $request.serialNumber -ceq 'TEST-SERIAL' -and $request.deviceName -ceq 'DEVICE-010') "$scenario lost the association opt-in or request identity."
    if ($scenario -eq 'Verified') {
        Assert-True ($result.Success -and $result.Status -eq 'Verified' -and $result.AssignedDeviceName -ceq 'DEVICE-010') 'Associated naming must accept verified proof.'
    } else {
        Assert-True (-not $result.Success -and -not $result.RetrySafe -and $result.Status -eq 'Unverified') "$scenario must reject ambiguous associated naming proof."
    }
}
Write-Host 'PASS: associated name opt-in, catalog capability and verified Backend proof'

foreach ($scenario in @('MissingName','ExplicitNull','ExplicitEmpty','InvalidName')) {
    $status=& $module {
        param($Scenario,$Key)
        $script:NameScenario=$Scenario
        Get-WindowsDeviceLinkBackendStatus -BackendUri 'https://example.test/api/devicelink' -BackendApiKey $Key
    } $scenario $key
    Assert-True (-not $status.AssociationError -and $status.AssignedDeviceNameKnown -eq ($scenario -in @('ExplicitNull','ExplicitEmpty'))) "$scenario confused absent or invalid evidence with a clear."
}
Write-Host 'PASS: Backend status distinguishes an explicit empty assignment from absent or malformed data'

$clearParameters=$associatedParameters.Clone()
$clearParameters.DeviceName=''
foreach ($scenario in @('Clear','ClearPreview','NoClearCapability')) {
    & $module { param($Scenario) $script:NameScenario=$Scenario; $script:NameCalls=@(); $script:NameBody=$null } $scenario
    $failure=$null; $result=$null
    try { $result=Set-WindowsDeviceLinkDeviceName @clearParameters -WhatIf:($scenario -eq 'ClearPreview') -Confirm:$false } catch { $failure=$_.Exception.Message }
    $calls=& $module { $script:NameCalls -join ', ' }
    if ($scenario -eq 'Clear') {
        $request=& $module { $script:NameBody }
        Assert-True (-not $failure -and $calls -eq 'GET /api/devicelink/tenants, POST /api/devicelink/name' -and $result.Success -and $result.Changed) "Clear failed: $failure $($result.Message)"
        Assert-True ($request.nameAction -ceq 'Clear' -and $request.expectedAssociationState -ceq 'associated' -and -not $request.PSObject.Properties['deviceName'] -and -not $request.PSObject.Properties['expectedAssignedDeviceName']) 'Clear must never send an implicit or replacement name.'
    } else {
        Assert-True ($calls -eq 'GET /api/devicelink/tenants') "$scenario attempted a mutation."
        if ($scenario -eq 'ClearPreview') { Assert-True (-not $failure -and $result.Status -eq 'Skipped') "Preview failed: $failure" }
        else { Assert-True ($failure -match 'ClearAssignedDeviceName') 'A version without ClearAssignedDeviceName must block the clear.' }
    }
}
Write-Host 'PASS: Backend clear supports preview and rejects a backend without the clear capability'

foreach ($scenario in @('Eligible','Legacy','MissingBase','MissingFlag','FalseFlag','StringFlag','MissingId','MissingDate','Enrolled')) {
    $status=& $module {
        param($Scenario,$Key)
        $script:NameScenario=$Scenario
        Get-WindowsDeviceLinkBackendStatus -BackendUri 'https://example.test/api/devicelink' -BackendApiKey $Key
    } $scenario $key
    Assert-True (-not $status.AssociationError -and $status.AssociationState -eq 'associated' -and $status.AssignedDeviceName -ceq 'DEVICE-010') "$scenario must retain the associated lookup. $($status.AssociationError)"
    Assert-True ($status.CanUpdateAssociatedName -is [bool] -and $status.CanUpdateAssociatedName -eq ($scenario -in @('Eligible','MissingId','MissingDate','Enrolled'))) "$scenario returned incorrect associated name eligibility."
    if ($scenario -eq 'Enrolled') {
        Assert-True ($status.EnrolledDateTime -eq '2026-12-29T09:00:00Z' -and $status.ManagedDeviceName -ceq 'ENROLLED-PC' -and $status.ManagedDeviceId -eq 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') 'Backend status must retain the enrollment date, ID and name.'
    }
}
Write-Host 'PASS: Backend status requires explicit eligibility and preserves enrollment information'

foreach ($scenario in @('DefaultTenant','Partial','MissingProof','OldBackend','UnnamedCustom')) {
    $module=Import-TestModule
    $outcome=& $module {
        param($Scenario,$Key)
        $script:WebhookNameScenario=$Scenario; $script:WebhookNamePosts=0; $script:WebhookNameCatalogs=0
        function script:Invoke-WindowsDeviceLinkBackendTenantCatalog {
            param($BackendUri,$BackendApiKey,$TimeoutSeconds)
            $script:WebhookNameCatalogs++
            [pscustomobject]@{capabilities=if($script:WebhookNameScenario -eq 'OldBackend'){@()}else{@('AssignedDeviceName')};defaultTenantId='11111111-1111-1111-1111-111111111111';tenants=@([pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';name='Test'})}
        }
        $device=[pscustomobject]@{PSTypeName='Windows.DeviceLink.Information';SerialNumber='TEST-SERIAL';DeviceLink='synthetic-payload'}
        $parameters=@{InputObject=$device;WebhookUri='https://example.test/api/devicelink/preassociate';WebhookApiKey=$Key;RequestScript={
            param($Uri,$Headers,$Body)
            $script:WebhookNamePosts++
            $request=$Body | ConvertFrom-Json
            if ($script:WebhookNameScenario -eq 'UnnamedCustom') { return [pscustomobject]@{success=$true} }
            if ($request.tenantId -ne '11111111-1111-1111-1111-111111111111' -or $request.deviceName -cne 'DEVICE-010') { throw 'Default tenant or name was not sent.' }
            $success=$script:WebhookNameScenario -ne 'Partial'
            $response=[pscustomobject]@{success=$success;nameUpdateSucceeded=$success;associationSucceeded=$true;requestId=$request.requestId;tenantId=$request.tenantId;associationId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';serialNumber='TEST-SERIAL';nameUpdateResult=[pscustomobject]@{success=$success;changed=$success;status=if($success){'Verified'}else{'Unverified'};tenantId=$request.tenantId;associationId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';serialNumber='TEST-SERIAL';requestedDeviceName=$request.deviceName;assignedDeviceName=if($success){$request.deviceName}else{$null};assignedDeviceNameKnown=$success;message='Synthetic name outcome'}}
            if ($script:WebhookNameScenario -eq 'MissingProof') { $response.nameUpdateResult=$null }
            $response
        }}
        if ($Scenario -eq 'UnnamedCustom') { $parameters.WebhookUri='https://custom.example.test/import' } else { $parameters.DeviceName='DEVICE-010' }
        $result=$null; $blocked=$false
        try { $result=Invoke-WindowsDeviceLinkWebhook @parameters } catch { $blocked=$true }
        [pscustomobject]@{Result=$result;Blocked=$blocked;Posts=$script:WebhookNamePosts;Catalogs=$script:WebhookNameCatalogs}
    } $scenario $key
    if ($scenario -eq 'OldBackend') { Assert-True ($outcome.Blocked -and $outcome.Posts -eq 0) 'Old webhook backend must be rejected before importing.' }
    elseif ($scenario -eq 'UnnamedCustom') { Assert-True (-not $outcome.Blocked -and $outcome.Posts -eq 1 -and $outcome.Catalogs -eq 0) 'Unnamed custom webhooks must retain their existing contract.' }
    else {
        Assert-True (-not $outcome.Blocked -and $outcome.Posts -eq 1 -and $outcome.Result.RegistrationSucceeded) "$scenario lost the verified registration outcome."
        Assert-True ($outcome.Result.Success -eq ($scenario -eq 'DefaultTenant')) "$scenario incorrectly accepted a missing/failed name."
    }
}
Write-Host 'PASS: webhook default tenant, partial naming and unnamed compatibility'

$module=Import-TestModule
$reconciled=& $module {
    function script:Invoke-WindowsDeviceLinkBackendTenantCatalog {
        param($BackendUri,$BackendApiKey,$TimeoutSeconds)
        [pscustomobject]@{capabilities=@('AssignedDeviceName');tenants=@([pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';name='Target'})}
    }
    $device=[pscustomobject]@{PSTypeName='Windows.DeviceLink.Information';SerialNumber='TEST-SERIAL';DeviceLink='synthetic-payload'}
    Invoke-WindowsDeviceLinkBackendReconcile -BackendUri 'https://example.test/api/devicelink' -BackendApiKey 'synthetic-key' -InputObject $device -TargetTenantId '11111111-1111-1111-1111-111111111111' -DeviceName 'DEVICE-010' -RequestScript {
        param($Uri,$Headers,$Body,$TimeoutSeconds)
        $request=$Body | ConvertFrom-Json
        if([string]$Uri -ne 'https://example.test/api/devicelink/reconcile' -or $request.deviceName -cne 'DEVICE-010'){throw 'Reconcile payload omitted requested name.'}
        [pscustomobject]@{success=$false;associationSucceeded=$true;nameUpdateSucceeded=$false;targetTenantId=$request.targetTenantId;associationId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';serialNumber='TEST-SERIAL';decision='New';requestId=$request.requestId;nameUpdateResult=[pscustomobject]@{success=$false;changed=$false;status='Unverified';tenantId=$request.targetTenantId;associationId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';serialNumber='TEST-SERIAL';requestedDeviceName=$request.deviceName;assignedDeviceName=$null;assignedDeviceNameKnown=$false;message='Synthetic verification failure'}}
    }
}
Assert-True (-not $reconciled.success -and $reconciled.associationSucceeded -and $reconciled.decision -eq 'New' -and -not $reconciled.nameUpdateResult.Success -and -not $reconciled.retrySafe) 'Reconcile adapter must preserve a known partial outcome rather than throwing away registration evidence.'
Write-Host 'PASS: reconcile payload and structured partial outcome'

foreach ($scenario in @('New','Move','Repair','Same','MoveNameFailure','OldBackend','WhatIf')) {
    $module=Import-TestModule
    & $module {
        param($Scenario)
        $script:BackendNameScenario=$Scenario; $script:BackendNameReset=0; $script:BackendNameReconcile=0; $script:BackendNameOnly=0
        function script:Invoke-WindowsDeviceLinkBackendTenantCatalog {
            param($BackendUri,$BackendApiKey,$TimeoutSeconds)
            [pscustomobject]@{capabilities=if($script:BackendNameScenario -eq 'OldBackend'){@()}else{@('AssignedDeviceName')};tenantCount=2;tenants=@([pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';name='Source'},[pscustomobject]@{tenantId='22222222-2222-2222-2222-222222222222';name='Target'})}
        }
        function script:Get-WindowsDeviceLink {
            param($TimeoutSeconds,$WindowsManagementServicePath)
            [pscustomobject]@{PSTypeName='Windows.DeviceLink.Information';SerialNumber='TEST-SERIAL';DeviceLink='synthetic';LinkId=if($script:BackendNameReset){'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'}else{'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'}}
        }
        function script:Get-WindowsDeviceLinkLocalAssociation { [pscustomobject]@{ConflictDetected=$false;FirmwareState='2/4';TenantId=$null} }
        function script:Reset-WindowsDeviceLinkFirmwareState { param($Confirm) $script:BackendNameReset++ }
        function script:Invoke-WindowsDeviceLinkBackendLookup {
            param($BackendUri,$BackendApiKey,$SerialNumber,$TimeoutSeconds)
            $matches=@()
            if ($script:BackendNameReconcile -or $script:BackendNameScenario -in @('Same','Repair')) {
                $matches=@([pscustomobject]@{tenantId='22222222-2222-2222-2222-222222222222';associationId='cccccccc-cccc-cccc-cccc-cccccccccccc';associationState=if($script:BackendNameScenario -eq 'Repair' -and -not $script:BackendNameReconcile){'associated'}else{'preassociated'};serialNumber='TEST-SERIAL';assignedDeviceName='DEVICE-010';assignedDeviceNameKnown=$true})
            } elseif ($script:BackendNameScenario -in @('Move','MoveNameFailure','WhatIf','OldBackend')) {
                $matches=@([pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';associationId='dddddddd-dddd-dddd-dddd-dddddddddddd';associationState='associated';serialNumber='TEST-SERIAL'})
            }
            [pscustomobject]@{success=$true;failedTenantCount=0;successfulTenantCount=2;searchedTenantCount=2;tenantErrors=@();matchCount=$matches.Count;matches=$matches;tenants=@([pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';success=$true},[pscustomobject]@{tenantId='22222222-2222-2222-2222-222222222222';success=$true})}
        }
        function script:Invoke-WindowsDeviceLinkBackendReconcile {
            param($BackendUri,$BackendApiKey,$InputObject,$SourceTenantId,$TargetTenantId,$RepairExistingAssociation,$DeviceName,$TimeoutSeconds)
            if ($DeviceName -cne 'DEVICE-010') { throw 'Reconcile lost DeviceName.' }
            $script:BackendNameReconcile++
            $success=$script:BackendNameScenario -ne 'MoveNameFailure'
            [pscustomobject]@{success=$success;associationSucceeded=$true;requestId='synthetic-request';nameUpdateResult=[pscustomobject]@{Success=$success;Changed=$success;Status=if($success){'Verified'}else{'Unverified'};RetrySafe=$false;AssociationId='cccccccc-cccc-cccc-cccc-cccccccccccc';AssignedDeviceName=if($success){$DeviceName}else{$null};AssignedDeviceNameKnown=$success;Message='Synthetic naming outcome'}}
        }
        function script:Invoke-WindowsDeviceLinkBackendName {
            param($BackendUri,$BackendApiKey,$TargetTenantId,$AssociationId,$SerialNumber,$DeviceName,$TimeoutSeconds)
            $script:BackendNameOnly++
            [pscustomobject]@{Success=$true;Changed=$true;Status='Verified';RetrySafe=$true;AssignedDeviceName=$DeviceName;AssignedDeviceNameKnown=$true;Message='Synthetic name verified'}
        }
    } $scenario
    $result=$null; $blocked=$false
    $parameters=@{BackendUri='https://example.test/api/devicelink';BackendApiKey=$secureKey;TargetTenantName='Target';DeviceName='DEVICE-010';Confirm=$false}
    if($scenario -eq 'Repair'){$parameters.RepairExistingAssociation=$true}
    if($scenario -eq 'WhatIf'){$parameters.WhatIf=$true}
    try { $result=Set-WindowsDeviceLinkTenant @parameters } catch { $blocked=$true; if($scenario -ne 'OldBackend'){throw} }
    $counts=& $module { [pscustomobject]@{Reset=$script:BackendNameReset;Reconcile=$script:BackendNameReconcile;NameOnly=$script:BackendNameOnly} }
    if($scenario -eq 'OldBackend'){Assert-True ($blocked -and $counts.Reset -eq 0 -and $counts.Reconcile -eq 0) 'Old backend must block before firmware or cloud changes.'}
    elseif($scenario -eq 'WhatIf'){Assert-True ($counts.Reset -eq 0 -and $counts.Reconcile -eq 0 -and $counts.NameOnly -eq 0) 'Named WhatIf must not change state.'}
    elseif($scenario -eq 'Same'){Assert-True ($result.Success -and $result.Changed -and $counts.Reset -eq 0 -and $counts.Reconcile -eq 0 -and $counts.NameOnly -eq 1) 'Same-tenant name update must avoid registration or firmware operations.'}
    else {
        Assert-True ($counts.Reconcile -eq 1 -and $counts.NameOnly -eq 0 -and $result.Changed -and $result.AssociationSucceeded) "$scenario must preserve one verified lifecycle outcome."
        Assert-True ($result.Success -eq ($scenario -ne 'MoveNameFailure')) "$scenario has incorrect overall naming success."
        if($scenario -eq 'MoveNameFailure'){Assert-True (-not $result.RetrySafe -and $result.Decision -eq 'Move' -and $result.AssociationId -eq 'cccccccc-cccc-cccc-cccc-cccccccccccc') 'A naming failure must retain the successful Move and forbid blind retry.'}
    }
}
Write-Host 'PASS: named New, Move, Repair and same-tenant paths, partial outcomes and pre-mutation gates'

foreach ($scenario in @('Existing','ExistingNameFailure','Register','RegisterNameFailure','OldBackend','WhatIf')) {
    $module=Import-TestModule
    & $module {
        param($Scenario)
        $script:InitNameScenario=$Scenario; $script:InitNameState=if($Scenario -like 'Register*'){'LocalOnly'}else{'Preassociated'}
        $script:InitNamePosts=0; $script:InitNameImports=0; $script:InitNameCompletes=0
        function script:Invoke-WindowsDeviceLinkBackendTenantCatalog {
            param($BackendUri,$BackendApiKey,$TimeoutSeconds)
            [pscustomobject]@{capabilities=if($script:InitNameScenario -eq 'OldBackend'){@()}else{@('AssignedDeviceName')};tenants=@([pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';name='Target'})}
        }
        function script:Get-WindowsDeviceLinkBackendStatus {
            param($BackendUri,$BackendApiKey,$TimeoutSeconds,$WindowsManagementServicePath)
            [pscustomobject]@{State=$script:InitNameState;AssociationPresent=$script:InitNameState -ne 'LocalOnly';TenantId='11111111-1111-1111-1111-111111111111';SerialNumber='TEST-SERIAL';LinkId='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';AssociationId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';AssociationState=if($script:InitNameState -eq 'Associated'){'associated'}else{'preassociated'};AssignedDeviceName='DEVICE-010';AssignedDeviceNameKnown=$true;FirmwareVariablesPresent='2/4'}
        }
        function script:Test-WindowsDeviceLinkSupport { [pscustomobject]@{Supported=$true;Environment='Windows';ActivationMode='RegisteredWinRT'} }
        function script:Test-WindowsDeviceLinkHealth {
            [CmdletBinding()]param([Parameter(ValueFromPipeline)]$InputObject)
            process { [pscustomobject]@{State=$InputObject.State;Severity='Information';Summary='Synthetic state';RecommendedAction='None'} }
        }
        function script:Get-WindowsDeviceLink { param($TimeoutSeconds,$WindowsManagementServicePath) [pscustomobject]@{SerialNumber='TEST-SERIAL';DeviceLink='synthetic'} }
        function script:Invoke-WindowsDeviceLinkBackendName {
            param($BackendUri,$BackendApiKey,$TargetTenantId,$AssociationId,$SerialNumber,$DeviceName,$TimeoutSeconds)
            $script:InitNamePosts++
            $success=$script:InitNameScenario -ne 'ExistingNameFailure'
            [pscustomobject]@{Success=$success;Changed=$success;Status=if($success){'Verified'}else{'Unverified'};RetrySafe=$false;AssociationId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';AssignedDeviceName=if($success){$DeviceName}else{$null};AssignedDeviceNameKnown=$success;Message='Synthetic name outcome'}
        }
        function script:Invoke-WindowsDeviceLinkWebhook {
            param($InputObject,$WebhookUri,$WebhookApiKey,$TenantId,$DeviceName,$TimeoutSeconds)
            if($DeviceName -cne 'DEVICE-010'){throw 'Initializer lost requested name.'}
            $script:InitNameImports++; $script:InitNameState='Preassociated'
            $success=$script:InitNameScenario -ne 'RegisterNameFailure'
            [pscustomobject]@{RegistrationSucceeded=$true;NameUpdateResult=[pscustomobject]@{Success=$success;Changed=$success;Status=if($success){'Verified'}else{'Unverified'};RetrySafe=$false;AssociationId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';AssignedDeviceName=if($success){$DeviceName}else{$null};AssignedDeviceNameKnown=$success;Message='Synthetic name outcome'}}
        }
        function script:Complete-WindowsDeviceLinkAssociation { param($TimeoutSeconds,$Confirm) $script:InitNameCompletes++;$script:InitNameState='Associated';[pscustomobject]@{Result='AssociatedLocally';Changed=$true} }
    } $scenario
    $blocked=$false; $result=$null
    try { $result=Initialize-WindowsDeviceLink -BackendUri 'https://example.test/api/devicelink' -BackendApiKey $key -TargetTenantId $tenant -DeviceName 'DEVICE-010' -Associate -WhatIf:($scenario -eq 'WhatIf') -Confirm:$false } catch { $blocked=$true; if($scenario -ne 'OldBackend'){throw} }
    $counts=& $module { [pscustomobject]@{Posts=$script:InitNamePosts;Imports=$script:InitNameImports;Completes=$script:InitNameCompletes} }
    if($scenario -eq 'OldBackend'){Assert-True ($blocked -and $counts.Posts -eq 0 -and $counts.Imports -eq 0 -and $counts.Completes -eq 0) 'Unsupported naming must block initialization before changing state.'}
    elseif($scenario -eq 'WhatIf'){Assert-True ($counts.Posts -eq 0 -and $counts.Imports -eq 0 -and $counts.Completes -eq 0) 'Initializer WhatIf must not send naming/import/completion requests.'}
    elseif($scenario -like '*NameFailure'){Assert-True (-not $result.Success -and $counts.Completes -eq 0) 'Unverified requested name must block native completion.'}
    else { Assert-True ($result.Success -and $counts.Completes -eq 1) 'Verified name must permit one native completion.' }
    if($scenario -like 'Register*'){Assert-True ($counts.Imports -eq 1 -and $counts.Posts -eq 0) 'Combined registration must not blindly retry naming through a second name-only request.'}
}
Write-Host 'PASS: Backend initializer preserves registration and completes only after a verified name'
Write-Host 'Backend assigned-name module validation passed. No network or firmware operations were performed.'
