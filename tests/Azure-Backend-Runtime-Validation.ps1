[CmdletBinding()]
param([string]$FunctionRoot = (Join-Path $PSScriptRoot '../function-app'))

$ErrorActionPreference = 'Stop'
Import-Module Microsoft.PowerShell.Utility

# Only the Functions output binding and outbound HTTP transport are mocked.
# The deployed run.ps1, certificate loading/signing and result handling execute unchanged.
class HttpResponseContext {
    [int]$StatusCode
    [hashtable]$Headers
    [object]$Body
}

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}

$global:wdlBackendTest_tenantA = '11111111-1111-1111-1111-111111111111'
$global:wdlBackendTest_tenantB = '22222222-2222-2222-2222-222222222222'
$global:wdlBackendTest_serial = 'UNASSOCIATED-TEST-DEVICE'
$global:wdlBackendTest_correlation = '33333333-3333-3333-3333-333333333333'
$global:wdlBackendTest_secretMarker = 'DO-NOT-EXPOSE-UPSTREAM-BODY'
$global:wdlBackendTest_scenario = 'absent'
$global:wdlBackendTest_httpCalls = [System.Collections.Generic.List[object]]::new()
$global:wdlBackendTest_tokenClients = @{}
$global:wdlBackendTest_response = $null

function Push-OutputBinding {
    param([string]$Name, [object]$Value)
    Assert-True ($Name -eq 'Response') 'Unexpected output binding.'
    $global:wdlBackendTest_response = $Value
}

function Throw-UpstreamTestError {
    param([int]$StatusCode, [string]$Detail)
    $http = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]$StatusCode)
    $exception = [Microsoft.PowerShell.Commands.HttpResponseException]::new($global:wdlBackendTest_secretMarker, $http)
    $record = [System.Management.Automation.ErrorRecord]::new($exception, 'MockUpstreamFailure', 'InvalidOperation', $null)
    $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new($Detail)
    throw $record
}

function Invoke-RestMethod {
    [CmdletBinding()]
    param([string]$Method, [string]$Uri, [object]$Headers, [object]$Body, [string]$ContentType)
    $global:wdlBackendTest_httpCalls.Add([pscustomobject]@{ Method = $Method; Uri = $Uri })
    if ($Uri -like 'https://login.microsoftonline.com/*/oauth2/v2.0/token') {
        Assert-True ($Method -eq 'POST') 'Token request must use POST.'
        Assert-True ($Body.scope -eq 'https://graph.microsoft.com/.default') 'Unexpected token scope.'
        Assert-True ((-not [string]::IsNullOrWhiteSpace($Body.client_assertion)) -xor (-not [string]::IsNullOrWhiteSpace($Body.client_secret))) 'Token request must contain exactly one configured credential type.'
        $tenant = ([uri]$Uri).Segments[1].TrimEnd('/')
        $global:wdlBackendTest_tokenClients[$tenant] = [string]$Body.client_id
        if ($tenant -eq $global:wdlBackendTest_tenantB) {
            Assert-True ($Body.client_secret -eq 'synthetic-client-secret') 'Tenant B did not use its configured client secret.'
        }
        if ($global:wdlBackendTest_scenario -in @('token401','naming-token401') -or ($global:wdlBackendTest_scenario -eq 'partial' -and $tenant -eq $global:wdlBackendTest_tenantB)) {
            Throw-UpstreamTestError 401 (@{
                error = 'invalid_client'
                error_codes = @(700027)
                error_description = $global:wdlBackendTest_secretMarker
                correlation_id = $global:wdlBackendTest_correlation
            } | ConvertTo-Json -Compress)
        }
        return @{ access_token = "mock-token-$tenant" }
    }

    Assert-True ($Uri -like 'https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices*') 'Unexpected outbound endpoint.'
    if ($global:wdlBackendTest_scenario.StartsWith('naming-')) {
        return Invoke-NamingGraphMock -Method $Method -Uri $Uri -Headers $Headers -Body $Body
    }
    if ($Method -eq 'GET') {
        Assert-True ($Uri.Contains('?')) 'Serial lookup must not enumerate the unfiltered collection.'
        if ($Uri -notmatch 'skiptoken=') {
            $decodedUri = [uri]::UnescapeDataString($Uri)
            $expectedFilter = "serialNumber eq '$($global:wdlBackendTest_serial.Replace("'", "''"))'"
            Assert-True ($decodedUri.Contains('$filter=' + $expectedFilter)) 'Lookup must filter on the escaped exact serial number.'
        }
    }
    $tenant = ([string]$Headers.Authorization).Replace('Bearer mock-token-', '')
    if ($global:wdlBackendTest_scenario.StartsWith('operation-')) {
        $scenario = $global:wdlBackendTest_scenario
        if ($Method -eq 'DELETE') {
            Assert-True ($tenant -eq $global:wdlBackendTest_sourceTenant -and $Uri.EndsWith("/association-$tenant")) 'Delete must target the exact source record.'
            $global:wdlBackendTest_deleteAttempted = $true
            if ($scenario -eq 'operation-delete403') {
                Throw-UpstreamTestError 403 '{"error":{"code":"Authorization_RequestDenied","message":"DO-NOT-EXPOSE-UPSTREAM-BODY"}}'
            }
            $global:wdlBackendTest_graphState[$tenant] = $false
            return
        }
        if ($Method -eq 'POST') {
            Assert-True ($Uri.EndsWith('/importTenantAssociatedDevice')) 'Unexpected mutation endpoint.'
            Assert-True ($tenant -eq $global:wdlBackendTest_targetTenant) 'Import must target the selected tenant.'
            Assert-True (($Body | ConvertFrom-Json).deviceLink -eq 'synthetic-device-link') 'Import lost the DeviceLink payload.'
            $global:wdlBackendTest_postAttempted = $true
            if ($scenario -match '^operation-import(403|409|429)$') {
                $status = [int]$Matches[1]
                $code = switch ($status) { 403 { 'Authorization_RequestDenied' } 409 { 'BadRequest' } 429 { 'TooManyRequests' } }
                Throw-UpstreamTestError $status (@{ error = @{ code = $code; message = $global:wdlBackendTest_secretMarker; innerError = @{ 'request-id' = $global:wdlBackendTest_correlation } } } | ConvertTo-Json -Depth 5 -Compress)
            }
            $global:wdlBackendTest_graphState[$tenant] = $true
            if ($scenario -eq 'operation-committed500') {
                Throw-UpstreamTestError 500 '{"error":{"code":"InternalServerError","message":"DO-NOT-EXPOSE-UPSTREAM-BODY"}}'
            }
            return @{ id = "association-$tenant"; associationState = 'preassociated' }
        }
        Assert-True ($Method -eq 'GET') 'Unexpected operation method.'
        if ($scenario -eq 'operation-lookup403' -or
            ($scenario -eq 'operation-verify503' -and $global:wdlBackendTest_postAttempted) -or
            ($scenario -eq 'operation-deleteVerify503' -and $global:wdlBackendTest_deleteAttempted)) {
            Throw-UpstreamTestError 503 '{"error":{"code":"ServiceNotAvailable","message":"DO-NOT-EXPOSE-UPSTREAM-BODY"}}'
        }
        if ($global:wdlBackendTest_graphState[$tenant]) {
            return @{ value = @([pscustomobject]@{ id = "association-$tenant"; serialNumber = $global:wdlBackendTest_serial; associationState = 'preassociated' }) }
        }
        return @{ value = @() }
    }
    Assert-True ($Method -eq 'GET') 'Lookup must never mutate Graph state.'
    if ($global:wdlBackendTest_scenario -eq 'graph401') {
        Throw-UpstreamTestError 401 (@{
            error = @{ code = 'InvalidAuthenticationToken'; message = $global:wdlBackendTest_secretMarker }
        } | ConvertTo-Json -Depth 4 -Compress)
    }
    if ($global:wdlBackendTest_scenario -eq 'malformed401') {
        Throw-UpstreamTestError 401 "<html>$($global:wdlBackendTest_secretMarker)</html>"
    }
    if ($global:wdlBackendTest_scenario -in @('paged','pageFailure')) {
        if (-not $Uri.Contains('skiptoken=')) {
            return @{ value = @(); '@odata.nextLink' = ($Uri + '&skiptoken=second') }
        }
        if ($global:wdlBackendTest_scenario -eq 'pageFailure') {
            Throw-UpstreamTestError 401 '{"error":{"code":"InvalidAuthenticationToken"}}'
        }
    }
    if ($global:wdlBackendTest_scenario -eq 'duplicate' -or
        (($global:wdlBackendTest_scenario -in @('one','partial','paged')) -and $tenant -eq $global:wdlBackendTest_tenantA)) {
        return @{ value = @([pscustomobject]@{
            id = "association-$tenant"
            serialNumber = $global:wdlBackendTest_serial
            associationState = 'preassociated'
        }) }
    }
    return @{ value = @() }
}

function Invoke-LookupTest {
    param([string]$Scenario, [string]$ApiKey = 'synthetic-api-key', [string]$TenantId)
    $global:wdlBackendTest_scenario = $Scenario
    $global:wdlBackendTest_httpCalls.Clear()
    $global:wdlBackendTest_tokenClients = @{}
    $global:wdlBackendTest_response = $null
    $query = @{ serialNumber = $global:wdlBackendTest_serial }
    if ($TenantId) { $query.tenantId = $TenantId }
    $request = [pscustomobject]@{
        Headers = @{ 'X-WindowsDeviceLink-Key' = $ApiKey }
        Query = $query
    }
    $logs = & $global:wdlBackendTest_lookupScript -Request $request -TriggerMetadata @{} *>&1
    Assert-True ($null -ne $global:wdlBackendTest_response) "$Scenario produced no HTTP response."
    $body = $global:wdlBackendTest_response.Body | ConvertFrom-Json
    $captured = ($logs | Out-String) + [string]$global:wdlBackendTest_response.Body
    Assert-True (-not $captured.Contains($global:wdlBackendTest_secretMarker)) "$Scenario leaked upstream exception/body content."
    Assert-True (-not $captured.Contains('synthetic-api-key')) "$Scenario leaked the API key."
    Assert-True (-not $captured.Contains('mock-token-')) "$Scenario leaked an access token."
    [pscustomobject]@{ StatusCode = $global:wdlBackendTest_response.StatusCode; Body = $body }
}

function Invoke-WorkflowTest {
    param(
        [ValidateSet('Register','Reconcile','Offboard')][string]$FunctionName,
        [string]$Scenario,
        [bool]$SourcePresent = $false,
        [string]$SourceTenantId,
        [string]$TargetTenantId = $global:wdlBackendTest_tenantB,
        [switch]$RepairExistingAssociation,
        [hashtable]$BodyOverrides = @{}
    )
    $global:wdlBackendTest_scenario = $Scenario
    $global:wdlBackendTest_httpCalls.Clear()
    $global:wdlBackendTest_tokenClients = @{}
    $global:wdlBackendTest_response = $null
    $global:wdlBackendTest_postAttempted = $false
    $global:wdlBackendTest_deleteAttempted = $false
    $global:wdlBackendTest_graphState = @{}
    $global:wdlBackendTest_graphState[$global:wdlBackendTest_tenantA] = $SourcePresent
    $global:wdlBackendTest_graphState[$global:wdlBackendTest_tenantB] = $false
    $global:wdlBackendTest_sourceTenant = $SourceTenantId
    $global:wdlBackendTest_targetTenant = $TargetTenantId
    $requestId = [guid]::NewGuid().ToString()
    $requestType = switch ($FunctionName) {
        'Register' { 'DeviceLinkPreassociation' }
        'Reconcile' { 'DeviceLinkReconcile' }
        'Offboard' { 'DeviceLinkOffboard' }
    }
    $body = @{
        schemaVersion = 1
        requestType = $requestType
        requestId = $requestId
        tenantId = $TargetTenantId
        targetTenantId = $TargetTenantId
        serialNumber = $global:wdlBackendTest_serial
        device = @{ serialNumber = $global:wdlBackendTest_serial; deviceLink = 'synthetic-device-link' }
    }
    if ($SourceTenantId) { $body.sourceTenantId = $SourceTenantId }
    if ($RepairExistingAssociation) { $body.repairExistingAssociation = $true }
    foreach ($key in $BodyOverrides.Keys) { $body[$key] = $BodyOverrides[$key] }
    $request = [pscustomobject]@{
        Headers = @{ 'X-WindowsDeviceLink-Key' = 'synthetic-api-key'; 'X-WindowsDeviceLink-Schema' = '1'; 'X-WindowsDeviceLink-RequestId' = $requestId }
        Body = $body
    }
    $path = Join-Path $global:wdlBackendTest_stageRoot "$FunctionName-WindowsDeviceLink/run.ps1"
    $logs = & $path -Request $request -TriggerMetadata @{} *>&1
    Assert-True ($null -ne $global:wdlBackendTest_response) "$FunctionName / $Scenario produced no response."
    $captured = ($logs | Out-String) + [string]$global:wdlBackendTest_response.Body
    foreach ($sensitive in @($global:wdlBackendTest_secretMarker,'synthetic-api-key','mock-token-','synthetic-device-link')) {
        Assert-True (-not $captured.Contains($sensitive)) "$FunctionName / $Scenario leaked sensitive material."
    }
    [pscustomobject]@{
        StatusCode = $global:wdlBackendTest_response.StatusCode
        Body = $global:wdlBackendTest_response.Body | ConvertFrom-Json
        DeleteCount = @($global:wdlBackendTest_httpCalls.ToArray() | Where-Object Method -eq DELETE).Count
        ImportCount = @($global:wdlBackendTest_httpCalls.ToArray() | Where-Object { $_.Method -eq 'POST' -and $_.Uri.EndsWith('/importTenantAssociatedDevice') }).Count
    }
}


function New-NamingTestRecord {
    param([string]$TenantId, [string]$Name='OLD-NAME')
    [pscustomobject]@{
        id=$global:wdlBackendTest_namingIds[$TenantId]
        serialNumber=$global:wdlBackendTest_serial
        associationState='preassociated'
        managedDeviceId=$null
        displayName=$Name
        managedDeviceName='ENROLLED-NAME'
        tenantId=$TenantId
    }
}

function Invoke-NamingGraphMock {
    param([string]$Method,[string]$Uri,[object]$Headers,[object]$Body)
    $tenant=([string]$Headers.Authorization).Replace('Bearer mock-token-', '')
    Assert-True ($tenant -in @($global:wdlBackendTest_tenantA,$global:wdlBackendTest_tenantB)) 'Naming used an unexpected tenant token.'
    $scenario=$global:wdlBackendTest_scenario
    if ($Method -eq 'GET' -and $Uri.Contains('?')) {
        $expectedFilter="serialNumber eq '$($global:wdlBackendTest_serial.Replace("'", "''"))'"
        Assert-True ([uri]::UnescapeDataString($Uri).Contains('$filter=' + $expectedFilter)) 'Named lifecycle lookup must remain serial-filtered.'
        if ($scenario -eq 'naming-new-target-race' -and $tenant -eq $global:wdlBackendTest_tenantB) {
            $global:wdlBackendTest_newTargetReads++
            if ($global:wdlBackendTest_newTargetReads -eq 2) {
                $global:wdlBackendTest_namingState[$tenant]=New-NamingTestRecord -TenantId $tenant -Name 'CONCURRENT-RECORD'
            }
        }
        $records=if ($global:wdlBackendTest_namingState[$tenant]) { @($global:wdlBackendTest_namingState[$tenant]) } else { @() }
        return @{ value=@($records) }
    }
    if ($Method -eq 'POST') {
        Assert-True ($Uri.EndsWith('/importTenantAssociatedDevice')) 'Naming must not change the registration endpoint.'
        $payload=$Body | ConvertFrom-Json
        Assert-True (@($payload.PSObject.Properties).Count -eq 1 -and $payload.deviceLink -eq 'synthetic-device-link') 'Named registration must preserve the original import payload.'
        if ($scenario -eq 'naming-new-target-race') {
            Throw-UpstreamTestError 409 '{"error":{"code":"BadRequest"}}'
        }
        if ($scenario -in @('naming-import-conflict','naming-import-id-mismatch')) {
            # The concurrent record appears only after every pre-import lookup.
            $global:wdlBackendTest_namingState[$tenant]=New-NamingTestRecord -TenantId $tenant -Name 'CONCURRENT-RECORD'
            if ($scenario -eq 'naming-import-conflict') { Throw-UpstreamTestError 409 '{"error":{"code":"BadRequest"}}' }
            return @{ id='cccccccc-cccc-cccc-cccc-cccccccccccc'; associationState='preassociated' }
        }
        $global:wdlBackendTest_namingState[$tenant]=New-NamingTestRecord -TenantId $tenant
        if ($scenario -eq 'naming-import-committed500') {
            Throw-UpstreamTestError 500 '{"error":{"code":"InternalServerError"}}'
        }
        if ($scenario -eq 'naming-import-no-id') { return @{ associationState='preassociated' } }
        return @{ id=$global:wdlBackendTest_namingIds[$tenant]; associationState='preassociated' }
    }
    Assert-True ($Uri.EndsWith('/' + $global:wdlBackendTest_namingIds[$tenant])) 'Naming must address the exact association in the authenticated tenant.'
    if ($Method -eq 'DELETE') {
        $global:wdlBackendTest_namingState[$tenant]=$null
        return
    }
    if ($Method -eq 'PATCH') {
        $payload=$Body | ConvertFrom-Json
        Assert-True (@($payload.PSObject.Properties).Count -eq 1 -and $payload.displayName -is [string] -and $payload.displayName -ceq $global:wdlBackendTest_requestedName) 'Name PATCH must contain only the exact displayName string.'
        $global:wdlBackendTest_namingPatchCount++
        if ($scenario -match '^naming-patch(400|403|404|429|500|504)$') {
            Throw-UpstreamTestError ([int]$Matches[1]) '{"error":{"code":"UnknownError","message":"DO-NOT-EXPOSE-UPSTREAM-BODY"}}'
        }
        $global:wdlBackendTest_namingState[$tenant].displayName=[string]$payload.displayName
        if ($scenario -eq 'naming-committed500') {
            Throw-UpstreamTestError 500 '{"error":{"code":"UnknownError","message":"DO-NOT-EXPOSE-UPSTREAM-BODY"}}'
        }
        return
    }
    Assert-True ($Method -eq 'GET') 'Unexpected name operation method.'
    $global:wdlBackendTest_namingReadCount++
    if (-not $global:wdlBackendTest_namingState[$tenant]) {
        Throw-UpstreamTestError 404 '{"error":{"code":"ResourceNotFound","message":"DO-NOT-EXPOSE-UPSTREAM-BODY"}}'
    }
    if ($scenario -eq 'naming-postread503' -and $global:wdlBackendTest_namingPatchCount -gt 0) {
        Throw-UpstreamTestError 503 '{"error":{"code":"ServiceNotAvailable","message":"DO-NOT-EXPOSE-UPSTREAM-BODY"}}'
    }
    # Return independent records so a later mutation cannot change an earlier read.
    $copy=$global:wdlBackendTest_namingState[$tenant] | ConvertTo-Json -Compress | ConvertFrom-Json
    $race=$scenario.StartsWith('naming-race-') -and $global:wdlBackendTest_namingReadCount -gt 1
    switch ($scenario) {
        'naming-wrong-id' { $copy.id='99999999-9999-9999-9999-999999999999' }
        'naming-wrong-serial' { $copy.serialNumber='ANOTHER-DEVICE' }
        'naming-wrong-tenant' { $copy.tenantId='99999999-9999-9999-9999-999999999999' }
        'naming-associated' { $copy.associationState='associated' }
        'naming-managed' { $copy.managedDeviceId='99999999-9999-9999-9999-999999999999' }
        'naming-missing-managed' { $copy.PSObject.Properties.Remove('managedDeviceId') }
        'naming-race-id' { if ($race) { $copy.id='99999999-9999-9999-9999-999999999999' } }
        'naming-race-serial' { if ($race) { $copy.serialNumber='ANOTHER-DEVICE' } }
        'naming-race-name' { if ($race) { $copy.displayName='A-NEW-ASSIGNMENT' } }
        'naming-race-missing' { if ($race) { $copy.PSObject.Properties.Remove('displayName') } }
        'naming-race-empty' { if ($race) { $copy.displayName='' } }
        'naming-race-state' { if ($race) { $copy.associationState='associated' } }
        'naming-race-managed' { if ($race) { $copy.managedDeviceId='99999999-9999-9999-9999-999999999999' } }
        'naming-race-enrolled' { if ($race) { $copy.enrolledDateTime='2026-01-01T10:00:00Z' } }
        'naming-race-preassociated' { if ($race) { $copy.associationState='preassociated' } }
        'naming-postread-enrolled' { if ($global:wdlBackendTest_namingPatchCount) { $copy.enrolledDateTime='2026-01-01T10:00:00Z' } }
        'naming-postread-preassociated' { if ($global:wdlBackendTest_namingPatchCount) { $copy.associationState='preassociated' } }
        'naming-initial-missing' { if ($global:wdlBackendTest_namingPatchCount -eq 0) { $copy.PSObject.Properties.Remove('displayName') } }
        'naming-postread-mismatch' { if ($global:wdlBackendTest_namingPatchCount -gt 0) { $copy.displayName='UNEXPECTED-NAME' } }
        'naming-postread-missing' { if ($global:wdlBackendTest_namingPatchCount -gt 0) { $copy.PSObject.Properties.Remove('displayName') } }
        'naming-postread-malformed' { if ($global:wdlBackendTest_namingPatchCount -gt 0) { $copy.displayName=12345 } }
        'naming-postread-null' { if ($global:wdlBackendTest_namingPatchCount -gt 0) { $copy.displayName=$null } }
        'naming-postread-whitespace' { if ($global:wdlBackendTest_namingPatchCount -gt 0) { $copy.displayName=' ' } }
        'naming-postread-serial' { if ($global:wdlBackendTest_namingPatchCount -gt 0) { $copy.serialNumber='ANOTHER-DEVICE' } }
    }
    $copy
}

function Invoke-NamingTest {
    param(
        [ValidateSet('Name','Register','Reconcile','Lookup')][string]$FunctionName='Name',
        [string]$Scenario='naming-success',
        [ValidateSet('Absent','Same','Other')][string]$Existing='Same',
        [string]$TargetTenantId=$global:wdlBackendTest_tenantB,
        [AllowNull()]$DeviceName='NAMED-123',
        [switch]$Associated,
        [hashtable]$RecordOverrides=@{},
        [string[]]$OmitRecordFields=@(),
        [switch]$OmitName,
        [switch]$JsonBody,
        [switch]$RepairExistingAssociation,
        [string]$ApiKey='synthetic-api-key',
        [hashtable]$BodyOverrides=@{},
        [hashtable]$HeaderOverrides=@{}
    )
    $global:wdlBackendTest_scenario=$Scenario
    $global:wdlBackendTest_httpCalls.Clear()
    $global:wdlBackendTest_tokenClients=@{}
    $global:wdlBackendTest_response=$null
    $global:wdlBackendTest_requestedName=[string]$DeviceName
    $global:wdlBackendTest_namingPatchCount=0
    $global:wdlBackendTest_namingReadCount=0
    $global:wdlBackendTest_namingIds=@{}
    $global:wdlBackendTest_namingIds[$global:wdlBackendTest_tenantA]='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
    $global:wdlBackendTest_namingIds[$global:wdlBackendTest_tenantB]='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
    $global:wdlBackendTest_namingState=@{}
    $global:wdlBackendTest_namingState[$global:wdlBackendTest_tenantA]=$null
    $global:wdlBackendTest_namingState[$global:wdlBackendTest_tenantB]=$null
    $sourceTenant=$null
    if ($Existing -eq 'Same') { $sourceTenant=$TargetTenantId }
    elseif ($Existing -eq 'Other') {
        $sourceTenant=if ($TargetTenantId -eq $global:wdlBackendTest_tenantA) { $global:wdlBackendTest_tenantB } else { $global:wdlBackendTest_tenantA }
    }
    if ($sourceTenant) {
        $initialName=if ($Scenario -eq 'naming-noop') { [string]$DeviceName } else { 'OLD-NAME' }
        $initialRecord=New-NamingTestRecord -TenantId $sourceTenant -Name $initialName
        if ($Associated) {
            $initialRecord.associationState='associated'
            $initialRecord.managedDeviceName=$null
            $initialRecord | Add-Member -NotePropertyName enrolledDateTime -NotePropertyValue $null
        }
        foreach ($key in $RecordOverrides.Keys) {
            $initialRecord | Add-Member -NotePropertyName $key -NotePropertyValue $RecordOverrides[$key] -Force
        }
        foreach ($key in $OmitRecordFields) { $initialRecord.PSObject.Properties.Remove($key) }
        $global:wdlBackendTest_namingState[$sourceTenant]=$initialRecord
    }
    $requestId=[guid]::NewGuid().ToString()
    $requestType=switch ($FunctionName) { 'Name' { 'DeviceLinkAssignedName' } 'Register' { 'DeviceLinkPreassociation' } 'Reconcile' { 'DeviceLinkReconcile' } }
    $body=@{
        schemaVersion=1; requestType=$requestType; requestId=$requestId
        tenantId=$TargetTenantId; targetTenantId=$TargetTenantId
        associationId=$global:wdlBackendTest_namingIds[$TargetTenantId]
        serialNumber=$global:wdlBackendTest_serial
        device=@{ serialNumber=$global:wdlBackendTest_serial; deviceLink='synthetic-device-link' }
    }
    if (-not $OmitName) { $body.deviceName=$DeviceName }
    if ($Existing -eq 'Other' -or $RepairExistingAssociation) { $body.sourceTenantId=$sourceTenant }
    if ($RepairExistingAssociation) { $body.repairExistingAssociation=$true }
    foreach ($key in $BodyOverrides.Keys) { $body[$key]=$BodyOverrides[$key] }
    $headers=@{ 'X-WindowsDeviceLink-Key'=$ApiKey; 'X-WindowsDeviceLink-Schema'='1'; 'X-WindowsDeviceLink-RequestId'=$requestId }
    foreach ($key in $HeaderOverrides.Keys) { $headers[$key]=$HeaderOverrides[$key] }
    $request=[pscustomobject]@{ Headers=$headers; Body=$body; Query=@{ serialNumber=$global:wdlBackendTest_serial } }
    if ($JsonBody) { $request.Body=($body | ConvertTo-Json -Depth 6 -Compress) }
    $relative=if ($FunctionName -eq 'Name') { 'Set-WindowsDeviceLinkDeviceName/run.ps1' } else { "$FunctionName-WindowsDeviceLink/run.ps1" }
    $logs=& (Join-Path $global:wdlBackendTest_stageRoot $relative) -Request $request -TriggerMetadata @{} *>&1
    Assert-True ($null -ne $global:wdlBackendTest_response) "$FunctionName / $Scenario produced no response."
    $captured=($logs | Out-String) + [string]$global:wdlBackendTest_response.Body
    foreach ($sensitive in @($global:wdlBackendTest_secretMarker,'synthetic-api-key','mock-token-','synthetic-device-link')) {
        Assert-True (-not $captured.Contains($sensitive)) "$FunctionName / $Scenario leaked sensitive material."
    }
    [pscustomobject]@{
        StatusCode=$global:wdlBackendTest_response.StatusCode
        Body=($global:wdlBackendTest_response.Body | ConvertFrom-Json)
        PatchCount=$global:wdlBackendTest_namingPatchCount
        NameReadCount=$global:wdlBackendTest_namingReadCount
        DeleteCount=@($global:wdlBackendTest_httpCalls.ToArray() | Where-Object Method -eq DELETE).Count
        ImportCount=@($global:wdlBackendTest_httpCalls.ToArray() | Where-Object { $_.Method -eq 'POST' -and $_.Uri.EndsWith('/importTenantAssociatedDevice') }).Count
    }
}

$stageRoot = Join-Path ([IO.Path]::GetTempPath()) ('wdl-backend-test-' + [guid]::NewGuid().ToString('N'))
$savedEnvironment = @{}
$environmentNames = @(
    'WINDOWSDEVICELINK_API_KEY','WINDOWSDEVICELINK_CONFIGURATION_JSON',
    'WINDOWSDEVICELINK_GRAPH_TEST_CERTIFICATE','WINDOWSDEVICELINK_GRAPH_TEST_CERTIFICATE_PASSWORD','WINDOWSDEVICELINK_GRAPH_TEST_SECRET'
)
foreach ($name in $environmentNames) {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name)
}
$rsa = $null
$certificate = $null
try {
    $null = New-Item -ItemType Directory -Path $stageRoot
    Copy-Item -Path (Join-Path $FunctionRoot '*') -Destination $stageRoot -Recurse
    foreach ($config in Get-ChildItem $stageRoot -Filter function.json -Recurse) {
        Copy-Item (Join-Path $stageRoot 'shared/BackendAuth.ps1') $config.Directory.FullName -Force
        Copy-Item (Join-Path $stageRoot 'shared/AssociationOperations.ps1') $config.Directory.FullName -Force
    }
    $global:wdlBackendTest_lookupScript = Join-Path $stageRoot 'Lookup-WindowsDeviceLink/run.ps1'
    $global:wdlBackendTest_stageRoot = $stageRoot
    foreach ($path in Get-ChildItem $stageRoot -Filter '*.ps1' -Recurse) {
        $tokens = $null
        $parseErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($path.FullName, [ref]$tokens, [ref]$parseErrors)
        Assert-True ($parseErrors.Count -eq 0) "Parse errors in $($path.FullName)"
    }

    $rsa = [System.Security.Cryptography.RSA]::Create(2048)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
        'CN=WindowsDeviceLink-Offline-Test', $rsa,
        [System.Security.Cryptography.HashAlgorithmName]::SHA256,
        [System.Security.Cryptography.RSASignaturePadding]::Pkcs1
    )
    $certificate = $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddMinutes(-5), [DateTimeOffset]::UtcNow.AddHours(1))
    $env:WINDOWSDEVICELINK_API_KEY = 'synthetic-api-key'
    $backendConfiguration = @{
        schemaVersion = 1
        mode = 'Backend'
        authenticationProfiles = @{
            'app-a' = @{ method='Certificate'; clientId='44444444-4444-4444-4444-444444444444'; credentialSetting='WINDOWSDEVICELINK_GRAPH_TEST_CERTIFICATE'; certificatePasswordSetting='WINDOWSDEVICELINK_GRAPH_TEST_CERTIFICATE_PASSWORD' }
            'app-b' = @{ method='ClientSecret'; clientId='55555555-5555-5555-5555-555555555555'; credentialSetting='WINDOWSDEVICELINK_GRAPH_TEST_SECRET' }
        }
        tenants = @(
            @{ name='Tenant A'; tenantId=$global:wdlBackendTest_tenantA; authenticationProfile='app-a' }
            @{ name='Tenant B'; tenantId=$global:wdlBackendTest_tenantB; authenticationProfile='app-b' }
        )
    }
    $env:WINDOWSDEVICELINK_CONFIGURATION_JSON = $backendConfiguration | ConvertTo-Json -Depth 8 -Compress
    $env:WINDOWSDEVICELINK_GRAPH_TEST_CERTIFICATE = [Convert]::ToBase64String($certificate.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx))
    $env:WINDOWSDEVICELINK_GRAPH_TEST_CERTIFICATE_PASSWORD = ''
    $env:WINDOWSDEVICELINK_GRAPH_TEST_SECRET = 'synthetic-client-secret'

    $global:wdlBackendTest_response = $null
    $tenantRequest = [pscustomobject]@{ Headers=@{ 'X-WindowsDeviceLink-Key'='synthetic-api-key' } }
    $tenantLogs = & (Join-Path $stageRoot 'Get-WindowsDeviceLinkTenants/run.ps1') -Request $tenantRequest -TriggerMetadata @{} *>&1
    $tenantBody = $global:wdlBackendTest_response.Body | ConvertFrom-Json
    Assert-True ($global:wdlBackendTest_response.StatusCode -eq 200 -and $tenantBody.success -eq $true -and $tenantBody.tenantCount -eq 2) 'Tenant catalog did not return both allowed tenants.'
    Assert-True ($tenantBody.apiVersion -eq '1.0' -and $tenantBody.minimumModuleVersion -eq '0.10.0') 'Tenant catalog did not return the expected compatibility contract.'
    Assert-True (@($tenantBody.capabilities).Count -ge 5 -and 'Reconcile' -in @($tenantBody.capabilities) -and 'Offboarding' -in @($tenantBody.capabilities) -and 'AssignedDeviceName' -in @($tenantBody.capabilities)) 'Tenant catalog did not advertise required capabilities.'
    Assert-True ('AssociatedDeviceName' -in @($tenantBody.capabilities)) 'Tenant catalog did not advertise associated name changes.'
    Assert-True ('ClearAssignedDeviceName' -in @($tenantBody.capabilities)) 'Tenant catalog did not advertise explicit name clearing.'
    Assert-True (@($tenantBody.tenants | Where-Object name -eq 'Tenant A').Count -eq 1) 'Tenant catalog lost its friendly-name mapping.'
    Assert-True (-not $tenantBody.tenants[0].PSObject.Properties['authenticationProfile']) 'Tenant catalog exposed an internal authentication profile.'
    Assert-True (-not (($tenantLogs | Out-String) + $global:wdlBackendTest_response.Body).Contains('synthetic-api-key')) 'Tenant catalog leaked the API key.'
    $global:wdlBackendTest_response = $null
    $tenantRequest.Headers['X-WindowsDeviceLink-Key'] = 'wrong-key'
    $null = & (Join-Path $stageRoot 'Get-WindowsDeviceLinkTenants/run.ps1') -Request $tenantRequest -TriggerMetadata @{} *>&1
    Assert-True ($global:wdlBackendTest_response.StatusCode -eq 401) 'Tenant catalog must reject an invalid API key.'
    Write-Host 'PASS: authenticated tenant catalog and friendly names'

    $result = Invoke-LookupTest absent
    Assert-True ($result.StatusCode -eq 200) 'Absent device must return HTTP 200.'
    Assert-True ($result.Body.matchCount -eq 0 -and $result.Body.successfulTenantCount -eq 2 -and $result.Body.failedTenantCount -eq 0) 'Absent device must have zero matches and two successful tenant searches.'
    Assert-True ($result.Body.matches -is [array] -and $result.Body.matches.Count -eq 0) 'Zero matches must serialize as an empty JSON array.'
    Assert-True ($result.Body.tenantErrors -is [array] -and $result.Body.tenantErrors.Count -eq 0) 'Zero failures must serialize as an empty JSON array.'
    Assert-True ($global:wdlBackendTest_httpCalls.Count -eq 4) 'Absent device must use one token request and one filtered Graph request per tenant.'
    Assert-True (@($result.Body.tenants | Where-Object lookupMode -ne 'ServerFilter').Count -eq 0) 'Empty successful searches must retain ServerFilter lookup mode.'
    Write-Host 'PASS: absent device / empty Graph collections'

    foreach ($case in @('one','duplicate','paged')) {
        $result = Invoke-LookupTest $case
        $expectedCount = if ($case -eq 'duplicate') { 2 } else { 1 }
        Assert-True ($result.Body.matchCount -eq $expectedCount -and $result.Body.failedTenantCount -eq 0) "$case returned incorrect results."
        Assert-True ($result.Body.matches -is [array] -and $result.Body.matches.Count -eq $expectedCount) "$case did not preserve JSON array shape."
        $expectedCalls = if ($case -eq 'paged') { 6 } else { 4 }
        Assert-True ($global:wdlBackendTest_httpCalls.Count -eq $expectedCalls) "$case made unexpected Graph requests."
        Write-Host "PASS: $case"
    }

    $result = Invoke-LookupTest token401
    Assert-True ($result.StatusCode -eq 200 -and $result.Body.successfulTenantCount -eq 0 -and $result.Body.failedTenantCount -eq 2) 'Two token failures must return the partial-results contract without crashing.'
    foreach ($errorItem in $result.Body.tenantErrors) {
        Assert-True ($errorItem.stage -eq 'GraphToken' -and $errorItem.statusCode -eq 401) 'Token failure stage/status missing.'
        Assert-True ($errorItem.upstreamErrorCode -eq 'invalid_client' -and $errorItem.aadstsCodes[0] -eq 'AADSTS700027') 'Sanitized Entra diagnostic missing.'
        Assert-True ($errorItem.upstreamCorrelationId -eq $global:wdlBackendTest_correlation) 'Entra correlation ID missing.'
    }
    Assert-True ($global:wdlBackendTest_httpCalls.Count -eq 2) 'Token failures must not call Graph.'
    Write-Host 'PASS: both tenants return token 401; sanitized diagnostics'

    foreach ($case in @('graph401','pageFailure','malformed401')) {
        $result = Invoke-LookupTest $case
        $expectedStage = 'GraphLookup'
        Assert-True ($result.Body.failedTenantCount -eq 2) "$case must retain both tenant errors."
        foreach ($errorItem in $result.Body.tenantErrors) {
            Assert-True ($errorItem.stage -eq $expectedStage -and $errorItem.statusCode -eq 401) "$case stage/status incorrect."
        }
        Write-Host "PASS: $case"
    }

    $result = Invoke-LookupTest partial
    Assert-True ($result.Body.successfulTenantCount -eq 1 -and $result.Body.failedTenantCount -eq 1 -and $result.Body.matchCount -eq 1) 'Partial failure lost successful results or coverage information.'
    Write-Host 'PASS: partial failure retains successful match'

    $result = Invoke-LookupTest absent -ApiKey 'incorrect-api-key'
    Assert-True ($result.StatusCode -eq 401 -and $global:wdlBackendTest_httpCalls.Count -eq 0) 'Invalid API key must be rejected before outbound HTTP.'
    $result = Invoke-LookupTest absent -TenantId '55555555-5555-5555-5555-555555555555'
    Assert-True ($result.StatusCode -eq 403 -and $global:wdlBackendTest_httpCalls.Count -eq 0) 'Disallowed tenant must be rejected before outbound HTTP.'
    Write-Host 'PASS: API key and tenant boundaries'

    . (Join-Path $stageRoot 'shared/BackendAuth.ps1')
    . (Join-Path $stageRoot 'shared/AssociationOperations.ps1')
    $global:wdlBackendTest_scenario = 'absent'
    $global:wdlBackendTest_httpCalls.Clear()
    $empty = Get-WindowsDeviceLinkTenantAssociation -TenantId $global:wdlBackendTest_tenantA -SerialNumber $global:wdlBackendTest_serial
    Assert-True ($empty.Matches -is [array] -and $empty.Matches.Count -eq 0) 'Shared association lookup must support an absent device.'
    Assert-True ($empty.LookupMode -eq 'ServerFilter' -and $global:wdlBackendTest_httpCalls.Count -eq 2) 'Shared lookup must return an empty filtered result without enumerating the tenant.'
    Assert-True ($global:wdlBackendTest_tokenClients[$global:wdlBackendTest_tenantA] -eq '44444444-4444-4444-4444-444444444444') 'Tenant A did not use its authentication profile.'
    $null = Get-WindowsDeviceLinkTenantAssociation -TenantId $global:wdlBackendTest_tenantB -SerialNumber $global:wdlBackendTest_serial
    Assert-True ($global:wdlBackendTest_tokenClients[$global:wdlBackendTest_tenantB] -eq '55555555-5555-5555-5555-555555555555') 'Tenant B did not use its authentication profile.'
    Write-Host 'PASS: shared association helper accepts an empty collection'

    foreach ($status in @(403,409,429)) {
        $result = Invoke-WorkflowTest Reconcile "operation-import$status" -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA
        Assert-True ($result.StatusCode -eq 502 -and $result.Body.error -eq 'MoveIncomplete' -and $result.Body.decision -eq 'Move') 'Failed target import must retain the MoveIncomplete contract.'
        Assert-True ($result.Body.stage -eq 'GraphImportTarget' -and $result.Body.upstreamStatusCode -eq $status -and $result.Body.upstreamErrorCode) 'Move failure lost its upstream diagnostic.'
        Assert-True ($result.Body.upstreamCorrelationId -eq $global:wdlBackendTest_correlation) 'Move failure lost its Graph request ID.'
        Assert-True ($result.DeleteCount -eq 1 -and $result.ImportCount -eq 1) 'A move must not retry DELETE or POST.'
        Assert-True (-not $global:wdlBackendTest_graphState[$global:wdlBackendTest_tenantA] -and -not $global:wdlBackendTest_graphState[$global:wdlBackendTest_tenantB]) 'Failed target import must not claim a registered device.'
        Write-Host "PASS: Move target HTTP $status; safe diagnostics; one DELETE and one POST"
    }

    foreach ($functionName in @('Register','Reconcile')) {
        $result = Invoke-WorkflowTest $functionName 'operation-import403'
        Assert-True ($result.StatusCode -eq 502 -and $result.Body.upstreamStatusCode -eq 403 -and $result.Body.stage -eq 'GraphImportTarget') "$functionName creation failure lost its diagnostic."
        Assert-True ($result.DeleteCount -eq 0 -and $result.ImportCount -eq 1) 'Creation from empty state must not delete or retry.'
        $result = Invoke-WorkflowTest $functionName 'operation-success'
        Assert-True ($result.StatusCode -eq 200 -and $result.Body.success -and $result.Body.associationState -eq 'preassociated') "$functionName recovery failed."
        Assert-True ($result.DeleteCount -eq 0 -and $result.ImportCount -eq 1) 'Recovery must create once without deletion.'
        if ($functionName -eq 'Reconcile') { Assert-True ($result.Body.decision -eq 'New') 'Empty-state recovery must use New.' }
        Write-Host "PASS: $functionName recovery from empty state; no DELETE"
    }

    $result = Invoke-WorkflowTest Reconcile 'operation-success' -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA
    Assert-True ($result.StatusCode -eq 200 -and $result.Body.decision -eq 'Move' -and $result.DeleteCount -eq 1 -and $result.ImportCount -eq 1) 'Successful Move regressed.'
    Assert-True ($global:wdlBackendTest_tokenClients[$global:wdlBackendTest_tenantA] -eq '44444444-4444-4444-4444-444444444444') 'Move did not use the source tenant certificate profile.'
    Assert-True ($global:wdlBackendTest_tokenClients[$global:wdlBackendTest_tenantB] -eq '55555555-5555-5555-5555-555555555555') 'Move did not use the target tenant client-secret profile.'
    $result = Invoke-WorkflowTest Reconcile 'operation-success' -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA -TargetTenantId $global:wdlBackendTest_tenantA -RepairExistingAssociation
    Assert-True ($result.StatusCode -eq 200 -and $result.Body.decision -eq 'Repair' -and $result.DeleteCount -eq 1 -and $result.ImportCount -eq 1) 'Successful same-tenant Repair regressed.'
    $result = Invoke-WorkflowTest Reconcile 'operation-import403' -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA -TargetTenantId $global:wdlBackendTest_tenantA -RepairExistingAssociation
    Assert-True ($result.StatusCode -eq 502 -and $result.Body.error -eq 'RepairIncomplete' -and $result.Body.decision -eq 'Repair') 'Failed same-tenant Repair must retain its own decision and error contract.'
    $result = Invoke-WorkflowTest Reconcile 'operation-committed500' -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA
    Assert-True ($result.StatusCode -eq 200 -and $result.Body.success -and $result.ImportCount -eq 1) 'A committed target must be verified without a repeated POST.'
    Write-Host 'PASS: successful Move and ambiguous POST with verified commit'

    $result = Invoke-WorkflowTest Reconcile 'operation-delete403' -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA
    Assert-True ($result.StatusCode -eq 502 -and $result.Body.stage -eq 'GraphDeleteSource' -and $result.Body.upstreamStatusCode -eq 403 -and $result.DeleteCount -eq 1 -and $result.ImportCount -eq 0) 'Failed source deletion must block import and preserve its diagnostic.'
    Write-Host 'PASS: source DELETE failure blocks import'

    $result = Invoke-WorkflowTest Offboard 'operation-success' -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA
    Assert-True ($result.StatusCode -eq 200 -and $result.Body.decision -eq 'Remove' -and $result.Body.changed -and $result.DeleteCount -eq 1 -and $result.ImportCount -eq 0) 'Backend offboarding must delete and verify exactly one association.'
    $result = Invoke-WorkflowTest Offboard 'operation-success'
    Assert-True ($result.StatusCode -eq 200 -and $result.Body.decision -eq 'None' -and -not $result.Body.changed -and $result.DeleteCount -eq 0) 'Backend offboarding must be idempotent when no cloud association exists.'
    $result = Invoke-WorkflowTest Offboard 'operation-delete403' -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA
    Assert-True ($result.StatusCode -eq 502 -and $result.Body.error -eq 'RemovalUncertain' -and $result.DeleteCount -eq 1) 'Backend offboarding must not retry an unsuccessful DELETE.'
    $result = Invoke-WorkflowTest Offboard 'operation-deleteVerify503' -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA
    Assert-True ($result.StatusCode -eq 502 -and $result.Body.error -eq 'RemovalVerificationFailed' -and $result.Body.stage -eq 'GraphVerify' -and $result.DeleteCount -eq 1) 'Backend offboarding must return a structured fail-closed result when DELETE verification cannot be read.'
    Write-Host 'PASS: backend offboarding removal, idempotency and DELETE guard'

    foreach ($present in @($false,$true)) {
        $source = if ($present) { $global:wdlBackendTest_tenantA } else { $null }
        $result = Invoke-WorkflowTest Reconcile 'operation-verify503' -SourcePresent $present -SourceTenantId $source
        Assert-True ($result.StatusCode -eq 502 -and $result.Body.stage -eq 'GraphVerifyTarget' -and $result.Body.upstreamStatusCode -eq 503 -and $result.ImportCount -eq 1) 'Verification read failures must return structured diagnostics without mutation retries.'
    }
    Write-Host 'PASS: verification failure after New and Move'

    $result = Invoke-WorkflowTest Reconcile 'operation-lookup403' -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA
    Assert-True ($result.Body.error -eq 'LookupIncomplete' -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0) 'Incomplete lookup must prevent every mutation.'
    $result = Invoke-WorkflowTest Reconcile 'operation-success' -SourcePresent $false -SourceTenantId $global:wdlBackendTest_tenantA
    Assert-True ($result.Body.error -eq 'SourceStateMismatch' -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0) 'An old Move request must not become New when the source is absent.'
    $result = Invoke-WorkflowTest Reconcile 'operation-success' -SourcePresent $true -SourceTenantId $global:wdlBackendTest_tenantA -TargetTenantId $global:wdlBackendTest_tenantA
    Assert-True ($result.Body.decision -eq 'Update' -and -not $result.Body.changed -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0) 'Same-tenant Update must not mutate state.'
    Write-Host 'PASS: incomplete lookup, stale source and same-tenant Update guards'

    foreach ($tenant in @($global:wdlBackendTest_tenantA,$global:wdlBackendTest_tenantB)) {
        $result=Invoke-NamingTest -TargetTenantId $tenant
        Assert-True ($result.StatusCode -eq 200 -and $result.Body.success -eq $true -and $result.Body.nameUpdateResult.status -eq 'Verified') 'Application naming did not return a verified result.'
        Assert-True ($result.Body.assignedDeviceName -ceq 'NAMED-123' -and $result.Body.assignedDeviceNameKnown -eq $true -and $result.Body.changed -eq $true) 'Application naming lost exact assigned-name evidence.'
        Assert-True ($result.PatchCount -eq 1 -and $result.NameReadCount -eq 3 -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0) 'Name-only update must revalidate, PATCH once and read back without registration/deletion.'
        $expectedClient=if ($tenant -eq $global:wdlBackendTest_tenantA) { '44444444-4444-4444-4444-444444444444' } else { '55555555-5555-5555-5555-555555555555' }
        Assert-True ($global:wdlBackendTest_tokenClients[$tenant] -eq $expectedClient) 'Naming did not use the target tenant application profile.'
    }
    $result=Invoke-NamingTest -Scenario naming-noop
    Assert-True ($result.Body.success -and -not $result.Body.changed -and $result.PatchCount -eq 0 -and $result.NameReadCount -eq 1) 'An exact existing name must be a verified no-op.'
    $result=Invoke-NamingTest -Scenario naming-initial-missing
    Assert-True ($result.Body.success -and $result.PatchCount -eq 1 -and $result.Body.assignedDeviceNameKnown) 'An initially omitted displayName must not prevent a verified later assignment.'
    Write-Host 'PASS: app certificate/secret name-only update, revalidation, read-back and no-op'

    $optIn=@{expectedAssociationState='associated'}
    foreach ($invalid in @($null,'','any','associated ',123,@('associated'))) {
        $result=Invoke-NamingTest -Associated -BodyOverrides @{expectedAssociationState=$invalid}
        Assert-True ($result.StatusCode -eq 400 -and $global:wdlBackendTest_httpCalls.Count -eq 0) 'Invalid expectedAssociationState must fail before any outbound call.'
    }
    $result=Invoke-NamingTest -Associated
    Assert-True (-not $result.Body.success -and $result.PatchCount -eq 0) 'Omission of expectedAssociationState must keep the original pre-association boundary.'
    $result=Invoke-NamingTest -BodyOverrides $optIn
    Assert-True (-not $result.Body.success -and $result.PatchCount -eq 0) 'Associated intent must not apply to a pre-association.'
    $result=Invoke-NamingTest -BodyOverrides @{expectedAssociationState='preassociated'}
    Assert-True ($result.Body.success -and $result.PatchCount -eq 1) 'Explicit pre-association must remain supported.'
    $result=Invoke-NamingTest -FunctionName Reconcile -Associated -BodyOverrides $optIn
    Assert-True (-not $result.Body.success -and $result.PatchCount -eq 0 -and $result.ImportCount -eq 0 -and $result.DeleteCount -eq 0) 'Reconciliation must not inherit associated-name permission.'
    Write-Host 'PASS: associated name updates require explicit state and a standalone request'

    $enrolledFields=@{
        managedDeviceId='99999999-9999-9999-9999-999999999999'
        managedDeviceName='ENROLLED-PC'
        enrolledDateTime='2026-01-01T10:00:00Z'
    }
    foreach ($case in @(
        @{}, @{OmitRecordFields=@('managedDeviceId','managedDeviceName','enrolledDateTime')}, @{RecordOverrides=$enrolledFields}
    )) {
        $result=Invoke-NamingTest -FunctionName Lookup -Associated @case
        $match=@($result.Body.matches)[0]
        Assert-True ($match.canUpdateAssociatedName -is [bool] -and $match.canUpdateAssociatedName) 'Associated lookup must permit assigned naming regardless of enrollment.'
        if ($case.RecordOverrides) {
            # ConvertFrom-Json can materialize UTC timestamps as DateTime objects.
            $observedDate=[datetimeoffset]$match.enrolledDateTime
            $expectedDate=[datetimeoffset]::Parse($enrolledFields.enrolledDateTime)
            Assert-True ($match.managedDeviceId -eq $enrolledFields.managedDeviceId -and $match.managedDeviceName -ceq $enrolledFields.managedDeviceName -and $observedDate.UtcTicks -eq $expectedDate.UtcTicks) 'Lookup must retain existing enrollment details.'
        }
        $result=Invoke-NamingTest -Associated -BodyOverrides $optIn @case
        $verified=$result.Body.nameUpdateResult
        Assert-True ($result.Body.success -and $verified.status -ceq 'Verified' -and $verified.changed -and $verified.assignedDeviceName -ceq 'NAMED-123') 'Associated name was not verified.'
        Assert-True ($verified.associationState -ceq 'associated' -and $verified.canUpdateAssociatedName -is [bool] -and $verified.canUpdateAssociatedName) 'Associated name result must prove the verified state.'
        Assert-True ($result.PatchCount -eq 1 -and $result.NameReadCount -eq 3 -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0) 'Associated name update must perform only one PATCH with revalidation and independent read-back.'
        $after=$global:wdlBackendTest_namingState[$global:wdlBackendTest_tenantB]
        $associationUri="https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$($after.id)"
        $graphCalls=@($global:wdlBackendTest_httpCalls.ToArray() | Where-Object { $_.Uri -like 'https://graph.microsoft.com/*' })
        Assert-True (($graphCalls.Method -join ',') -eq 'GET,GET,PATCH,GET' -and @($graphCalls | Where-Object Uri -ne $associationUri).Count -eq 0) 'Only read and PATCH the association. Never call managedDevices or a device rename action.'
        if ($case.RecordOverrides) {
            Assert-True ($after.displayName -ceq 'NAMED-123' -and $after.managedDeviceId -eq $enrolledFields.managedDeviceId -and $after.managedDeviceName -ceq $enrolledFields.managedDeviceName -and $after.enrolledDateTime -eq $enrolledFields.enrolledDateTime) 'Changing the assigned name must leave enrollment details untouched.'
        }
    }
    $result=Invoke-NamingTest -Associated -Scenario naming-noop -BodyOverrides $optIn -RecordOverrides $enrolledFields
    Assert-True ($result.Body.success -and $result.Body.nameUpdateResult.canUpdateAssociatedName -and -not $result.Body.changed -and $result.PatchCount -eq 0) 'Matching associated name must remain a verified no-op.'
    Write-Host 'PASS: associated device naming before and after enrollment, preserved enrollment details and no managed device rename'

    # The standalone Function request omits deviceName. Its only Graph write must set displayName to "".
    $clear=@{ OmitName=$true; DeviceName=''; BodyOverrides=@{nameAction='Clear'} }
    $clearAssociated=@{
        OmitName=$true; DeviceName=''; Associated=$true; RecordOverrides=$enrolledFields; JsonBody=$true
        BodyOverrides=@{nameAction='Clear';expectedAssociationState='associated';expectedAssignedDeviceName='OLD-NAME'}
    }
    foreach ($case in @($clear,$clearAssociated)) {
        $state=if ($case.Associated) { 'associated' } else { 'preassociated' }
        foreach ($scenario in @('naming-success','naming-postread-null')) {
            $result=Invoke-NamingTest @case -Scenario $scenario
            $verified=$result.Body.nameUpdateResult
            Assert-True ($result.StatusCode -eq 200 -and $result.Body.nameUpdateSucceeded -and $verified.nameAction -ceq 'Clear' -and $verified.associationState -ceq $state -and $verified.previousAssignedDeviceName -ceq 'OLD-NAME') "Clear lacks target or action evidence for $state."
            foreach ($proof in @($result.Body,$verified)) {
                Assert-True ($proof.success -and $proof.changed -and $proof.status -ceq 'Verified' -and $proof.requestedDeviceName -is [string] -and $proof.requestedDeviceName -ceq '') 'Clear requires an explicit requested empty string.'
                Assert-True ($proof.assignedDeviceNameKnown -is [bool] -and $proof.assignedDeviceNameKnown -and $null -ne $proof.PSObject.Properties['assignedDeviceName'] -and [string]::IsNullOrEmpty($proof.assignedDeviceName)) 'Clear lacks a verified empty name.'
            }
            $after=$global:wdlBackendTest_namingState[$global:wdlBackendTest_tenantB]
            $associationUri="https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$($after.id)"
            $graphCalls=@($global:wdlBackendTest_httpCalls.ToArray() | Where-Object { $_.Uri -like 'https://graph.microsoft.com/*' })
            Assert-True (($graphCalls.Method -join ',') -eq 'GET,GET,PATCH,GET' -and @($graphCalls | Where-Object Uri -ne $associationUri).Count -eq 0) 'Clear must use only the exact Device Association URI and independently verify the change.'
            if ($case.Associated) {
                Assert-True ($verified.canUpdateAssociatedName -and $after.managedDeviceId -eq $enrolledFields.managedDeviceId -and $after.managedDeviceName -ceq $enrolledFields.managedDeviceName -and $after.enrolledDateTime -eq $enrolledFields.enrolledDateTime) 'Clear must leave enrollment details untouched.'
            }
        }
    }
    foreach ($empty in @($null,'')) {
        $result=Invoke-NamingTest @clear -RecordOverrides @{displayName=$empty}
        Assert-True ($result.Body.success -and -not $result.Body.changed -and $result.Body.assignedDeviceNameKnown -and $result.NameReadCount -eq 1 -and $result.PatchCount -eq 0) 'Already empty assignments require no mutation.'
    }
    $result=Invoke-NamingTest @clearAssociated -Scenario naming-race-empty
    Assert-True ($result.Body.success -and -not $result.Body.changed -and $result.Body.nameUpdateResult.associationState -ceq 'associated' -and $result.NameReadCount -eq 2 -and $result.PatchCount -eq 0) 'An assignment cleared concurrently must become a verified no-op.'
    Write-Host 'PASS: explicit Clear for pre-associated and enrolled devices, empty-string PATCH, independent reads and no-op'

    foreach ($invalid in @(
        @{}, @{nameAction=$null}, @{nameAction=1}, @{nameAction='clear'}, @{nameAction='Clear '}, @{nameAction=@('Clear')},
        @{nameAction='Clear';deviceName='NEW-NAME'}, @{nameAction='Clear';deviceName=''}, @{nameAction='Clear';deviceName=$null},
        @{nameAction='Clear';expectedAssignedDeviceName=$null}, @{nameAction='Clear';expectedAssignedDeviceName=' '},
        @{nameAction='Clear';expectedAssignedDeviceName=1}, @{expectedAssignedDeviceName='OLD-NAME';deviceName='NEW-NAME'}
    )) {
        $result=Invoke-NamingTest -OmitName -BodyOverrides $invalid
        Assert-True ($result.StatusCode -eq 400 -and $global:wdlBackendTest_httpCalls.Count -eq 0) 'Unknown, ambiguous or malformed clear requests must fail before outbound HTTP.'
    }
    foreach ($route in @('Register','Reconcile')) {
        $result=Invoke-NamingTest @clear -FunctionName $route -Existing Other
        Assert-True ($result.StatusCode -eq 400 -and $global:wdlBackendTest_httpCalls.Count -eq 0) "$route must refuse Clear before lifecycle changes."
    }
    foreach ($badName in @(' ',123,$false,@('OLD-NAME'))) {
        $result=Invoke-NamingTest @clear -RecordOverrides @{displayName=$badName}
        Assert-True (-not $result.Body.success -and $result.PatchCount -eq 0) 'Malformed initial names cannot authorize Clear.'
    }
    $result=Invoke-NamingTest -OmitName -BodyOverrides @{nameAction='Clear';expectedAssignedDeviceName='old-name'}
    Assert-True (-not $result.Body.success -and $result.PatchCount -eq 0) 'Clear must match the exact expected assignment.'
    foreach ($scenario in @('naming-initial-missing','naming-associated','naming-race-name','naming-race-missing','naming-race-serial','naming-race-state','naming-wrong-tenant','naming-race-id')) {
        $result=Invoke-NamingTest @clear -Scenario $scenario
        Assert-True (-not $result.Body.success -and $result.Body.status -eq 'Blocked' -and $result.PatchCount -eq 0) "Clear must block $scenario before PATCH."
    }
    foreach ($scenario in @('naming-committed500','naming-patch403','naming-postread503','naming-postread-missing','naming-postread-malformed','naming-postread-whitespace','naming-postread-serial','naming-postread-mismatch','naming-postread-preassociated')) {
        $result=Invoke-NamingTest @clearAssociated -Scenario $scenario
        Assert-True (-not $result.Body.success -and $result.Body.status -eq 'Unverified' -and -not $result.Body.retrySafe -and $result.PatchCount -eq 1 -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0) "Clear must report $scenario without retrying a mutation."
    }
    Write-Host 'PASS: Clear rejects malformed and stale requests and requires fresh, explicit read-back evidence'

    foreach ($case in @(
        @{OmitRecordFields='associationState'}, @{RecordOverrides=@{associationState='pendingRemoval'}}, @{RecordOverrides=@{associationState=@('associated')}}
    )) {
        $result=Invoke-NamingTest -FunctionName Lookup -Associated @case
        $match=@($result.Body.matches)[0]
        Assert-True ($match.canUpdateAssociatedName -is [bool] -and -not $match.canUpdateAssociatedName) 'Lookup must not advertise associated naming on missing, mismatched or ambiguous association states.'
        $result=Invoke-NamingTest -Associated -BodyOverrides $optIn @case
        Assert-True (-not $result.Body.success -and -not $result.Body.nameUpdateResult.canUpdateAssociatedName -and $result.PatchCount -eq 0) 'A missing, mismatched or ambiguous association state was not blocked.'
    }
    foreach ($scenario in @('naming-race-managed','naming-race-enrolled','naming-postread-enrolled')) {
        $result=Invoke-NamingTest -Associated -BodyOverrides $optIn -Scenario $scenario
        Assert-True ($result.Body.success -and $result.PatchCount -eq 1 -and $result.Body.nameUpdateResult.canUpdateAssociatedName) "$scenario should not affect an assignment on the same association."
    }
    foreach ($scenario in @('naming-wrong-tenant','naming-race-id','naming-race-serial','naming-race-preassociated')) {
        $result=Invoke-NamingTest -Associated -BodyOverrides $optIn -Scenario $scenario
        Assert-True (-not $result.Body.success -and $result.PatchCount -eq 0) "$scenario did not block the associated name write."
    }
    foreach ($scenario in @('naming-postread-preassociated','naming-postread-mismatch','naming-committed500')) {
        $result=Invoke-NamingTest -Associated -BodyOverrides $optIn -Scenario $scenario
        Assert-True (-not $result.Body.success -and $result.Body.nameUpdateResult.status -eq 'Unverified' -and -not $result.Body.nameUpdateResult.canUpdateAssociatedName -and $result.PatchCount -eq 1 -and -not $result.Body.retrySafe) "$scenario repeated or falsely verified an associated name update."
    }
    Write-Host 'PASS: enrollment changes and association identity/state checks before and after PATCH'

    foreach ($scenario in @('naming-wrong-id','naming-wrong-serial','naming-wrong-tenant','naming-associated','naming-managed','naming-missing-managed','naming-race-id','naming-race-serial','naming-race-state','naming-race-managed','naming-token401')) {
        $result=Invoke-NamingTest -Scenario $scenario
        Assert-True (-not $result.Body.success -and $result.PatchCount -eq 0 -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0) "$scenario did not stop the name write."
    }
    foreach ($scenario in @('naming-patch400','naming-patch403','naming-patch404','naming-patch429','naming-patch500','naming-patch504','naming-committed500','naming-postread503','naming-postread-mismatch','naming-postread-missing','naming-postread-malformed')) {
        $result=Invoke-NamingTest -Scenario $scenario
        Assert-True (-not $result.Body.success -and $result.Body.nameUpdateResult.status -eq 'Unverified' -and -not $result.Body.retrySafe) "$scenario falsely reported a verified name."
        Assert-True ($result.PatchCount -eq 1 -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0) "$scenario retried or replaced the association."
    }
    Write-Host 'PASS: assigned-name identity/state races, write failures and read-back uncertainty'

    foreach ($functionName in @('Register','Reconcile')) {
        $result=Invoke-NamingTest -FunctionName $functionName -Existing Absent
        Assert-True ($result.Body.success -and $result.Body.associationSucceeded -and $result.Body.nameUpdateSucceeded -and $result.Body.assignedDeviceName -ceq 'NAMED-123') "$functionName did not verify registration and naming separately."
        Assert-True ($result.ImportCount -eq 1 -and $result.DeleteCount -eq 0 -and $result.PatchCount -eq 1) "$functionName repeated or combined the import/name mutations."
        $result=Invoke-NamingTest -FunctionName $functionName -Existing Absent -Scenario naming-patch403
        Assert-True ($result.StatusCode -eq 200 -and -not $result.Body.success -and $result.Body.associationSucceeded -and -not $result.Body.nameUpdateSucceeded -and -not $result.Body.retrySafe) "$functionName lost its partial success result."
        Assert-True ($result.ImportCount -eq 1 -and $result.DeleteCount -eq 0 -and $result.PatchCount -eq 1 -and $null -ne $global:wdlBackendTest_namingState[$global:wdlBackendTest_tenantB]) "$functionName removed or repeated a successful registration after naming failed."
        $result=Invoke-NamingTest -FunctionName $functionName -Existing Absent -OmitName
        Assert-True ($result.Body.success -and $result.PatchCount -eq 0 -and $null -eq $result.Body.PSObject.Properties['nameUpdateResult']) "$functionName changed behavior when no name was supplied."
    }
    foreach ($repair in @($false,$true)) {
        $existing=if ($repair) { 'Same' } else { 'Other' }
        $decision=if ($repair) { 'Repair' } else { 'Move' }
        $result=Invoke-NamingTest -FunctionName Reconcile -Existing $existing -RepairExistingAssociation:$repair
        Assert-True ($result.Body.success -and $result.Body.decision -eq $decision -and $result.Body.nameUpdateSucceeded -and $result.DeleteCount -eq 1 -and $result.ImportCount -eq 1 -and $result.PatchCount -eq 1) "$decision did not apply the name to the verified target."
        $result=Invoke-NamingTest -FunctionName Reconcile -Existing $existing -RepairExistingAssociation:$repair -Scenario naming-patch403
        Assert-True (-not $result.Body.success -and $result.Body.associationSucceeded -and $result.Body.decision -eq $decision -and $result.DeleteCount -eq 1 -and $result.ImportCount -eq 1 -and $result.PatchCount -eq 1) "$decision naming failure lost or repeated the successful lifecycle outcome."
        Assert-True ($null -ne $global:wdlBackendTest_namingState[$global:wdlBackendTest_tenantB]) "$decision naming failure deleted the target association."
    }
    $result=Invoke-NamingTest -FunctionName Reconcile
    Assert-True ($result.Body.success -and $result.Body.decision -eq 'Update' -and $result.Body.changed -and $result.PatchCount -eq 1 -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0) 'Same-tenant naming must update only the name.'
    $result=Invoke-NamingTest -FunctionName Reconcile -Scenario naming-noop
    Assert-True ($result.Body.success -and -not $result.Body.changed -and $result.PatchCount -eq 0 -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0) 'Same-tenant same-name assignment must remain a verified no-op.'
    $result=Invoke-NamingTest -FunctionName Reconcile -OmitName
    Assert-True ($result.Body.success -and -not $result.Body.changed -and $result.PatchCount -eq 0) 'Omitted name changed the existing Update behavior.'
    Write-Host 'PASS: named registration, New, Update, Move and Repair with preserved partial outcomes'

    $result=Invoke-NamingTest -FunctionName Reconcile -Existing Same -RepairExistingAssociation -BodyOverrides @{sourceTenantId=$null}
    Assert-True ($result.StatusCode -eq 200 -and $result.Body.success -and $result.Body.decision -eq 'Repair' -and $result.Body.sourceTenantId -eq $global:wdlBackendTest_tenantB) 'Same-tenant Repair must use its freshly detected source when the optional source tenant is absent.'
    Assert-True ($result.DeleteCount -eq 1 -and $result.ImportCount -eq 1 -and $result.PatchCount -eq 1) 'Same-tenant Repair without an advisory source must still verify one replacement and its assigned name.'
    $result=Invoke-NamingTest -FunctionName Reconcile -Existing Other -BodyOverrides @{sourceTenantId=$null}
    Assert-True ($result.StatusCode -eq 409 -and $result.Body.error -eq 'SourceTenantRequired' -and $result.DeleteCount -eq 0 -and $result.ImportCount -eq 0 -and $result.PatchCount -eq 0) 'Move must continue to require an explicit source tenant before mutation.'
    Write-Host 'PASS: optional same-tenant Repair source and explicit Move source boundary'

    $global:wdlBackendTest_newTargetReads=0
    $result=Invoke-NamingTest -FunctionName Reconcile -Existing Absent -Scenario naming-new-target-race
    Assert-True ($result.StatusCode -eq 409 -and $result.Body.error -eq 'TargetStateChanged' -and $result.Body.decision -eq 'New') 'New must reject a target record that appeared after the initial tenant scan.'
    Assert-True ($result.ImportCount -eq 0 -and $result.DeleteCount -eq 0 -and $result.PatchCount -eq 0) 'A changed New target must not be imported, removed or renamed.'
    Assert-True ($global:wdlBackendTest_namingState[$global:wdlBackendTest_tenantB].displayName -ceq 'CONCURRENT-RECORD') 'New changed the concurrently created target record.'
    Write-Host 'PASS: New revalidation preserves a concurrently created target association'

    foreach ($route in @(
        @{Name='Register';Function='Register';Existing='Absent';Repair=$false;Status=409;Error='AssociationConflict';Deletes=0},
        @{Name='New';Function='Reconcile';Existing='Absent';Repair=$false;Status=409;Error='TargetCreateConflict';Deletes=0},
        @{Name='Move';Function='Reconcile';Existing='Other';Repair=$false;Status=502;Error='MoveIncomplete';Deletes=1},
        @{Name='Repair';Function='Reconcile';Existing='Same';Repair=$true;Status=502;Error='RepairIncomplete';Deletes=1}
    )) {
        $arguments=@{FunctionName=$route.Function;Existing=$route.Existing;RepairExistingAssociation=$route.Repair}
        $result=Invoke-NamingTest @arguments -Scenario naming-import-conflict
        Assert-True ($result.StatusCode -eq $route.Status -and -not $result.Body.success -and $result.Body.error -eq $route.Error -and $result.Body.upstreamStatusCode -eq 409) "$($route.Name) must not turn a rejected import into its own successful association."
        Assert-True ($result.ImportCount -eq 1 -and $result.DeleteCount -eq $route.Deletes -and $result.PatchCount -eq 0) "$($route.Name) retried a mutation or renamed a record after an explicit import conflict."
        Assert-True ($global:wdlBackendTest_namingState[$global:wdlBackendTest_tenantB].displayName -ceq 'CONCURRENT-RECORD') "$($route.Name) changed the late concurrent record."

        $result=Invoke-NamingTest @arguments -Scenario naming-import-id-mismatch
        Assert-True ($result.StatusCode -eq 502 -and -not $result.Body.success -and $result.Body.stage -eq 'GraphVerifyTarget') "$($route.Name) accepted a read-back belonging to a different import association ID."
        Assert-True ($result.ImportCount -eq 1 -and $result.DeleteCount -eq $route.Deletes -and $result.PatchCount -eq 0) "$($route.Name) mutated a record after import/read-back identity mismatch."

        $result=Invoke-NamingTest @arguments -Scenario naming-import-committed500
        Assert-True ($result.StatusCode -eq 200 -and $result.Body.success -and $result.Body.nameUpdateSucceeded -and $result.ImportCount -eq 1 -and $result.DeleteCount -eq $route.Deletes -and $result.PatchCount -eq 1) "$($route.Name) lost existing read-only recovery of a committed import after an ambiguous service failure."
    }
    $result=Invoke-NamingTest -FunctionName Reconcile -Existing Absent -Scenario naming-import-no-id
    Assert-True ($result.Body.success -and $result.ImportCount -eq 1 -and $result.PatchCount -eq 1) 'A successful response without an import ID must retain the existing serial-read-back compatibility path.'
    Write-Host 'PASS: late import conflicts and identity mismatches block naming; ambiguous commit recovery remains intact'

    foreach ($functionName in @('Register','Reconcile','Offboard')) {
        $result=Invoke-WorkflowTest -FunctionName $functionName -Scenario 'operation-success' -BodyOverrides @{schemaVersion=$global:wdlBackendTest_secretMarker}
        Assert-True ($result.StatusCode -eq 400 -and $result.Body.error -eq 'InvalidRequest' -and $global:wdlBackendTest_httpCalls.Count -eq 0) "$functionName must sanitize invalid request conversions before outbound calls."
    }
    Write-Host 'PASS: request parsing errors do not reflect raw payload values'

    foreach ($functionName in @('Name','Register','Reconcile')) {
        foreach ($invalid in @('', $null, 123, '12345', 'bad name', '-NAME', 'NAME-', 'NAME_', '{serial}', ('A' * 64))) {
            $result=Invoke-NamingTest -FunctionName $functionName -DeviceName $invalid -Existing Other
            Assert-True ($result.StatusCode -eq 400 -and $global:wdlBackendTest_httpCalls.Count -eq 0) "$functionName must reject an invalid name before every outbound request or lifecycle mutation."
        }
        $result=Invoke-NamingTest -FunctionName $functionName -ApiKey 'invalid-key'
        Assert-True ($result.StatusCode -eq 401 -and $global:wdlBackendTest_httpCalls.Count -eq 0) "$functionName did not enforce its API key."
    }
    $result=Invoke-NamingTest -BodyOverrides @{ targetTenantId='99999999-9999-9999-9999-999999999999' }
    Assert-True ($result.StatusCode -eq 403 -and $global:wdlBackendTest_httpCalls.Count -eq 0) 'Name-only requests must reject an unconfigured tenant before obtaining a token.'
    foreach ($override in @(@{ associationId='invalid' },@{ serialNumber='' },@{ requestId='does-not-match' },@{ targetTenantId=[guid]::Empty.ToString() })) {
        $result=Invoke-NamingTest -BodyOverrides $override
        Assert-True ($result.StatusCode -eq 400 -and $global:wdlBackendTest_httpCalls.Count -eq 0) 'Invalid naming identity/correlation must be rejected before outbound HTTP.'
    }
    $result=Invoke-NamingTest -HeaderOverrides @{ 'X-WindowsDeviceLink-Schema'='2' }
    Assert-True ($result.StatusCode -eq 400 -and $global:wdlBackendTest_httpCalls.Count -eq 0) 'Name-only requests must enforce schema v1.'
    Write-Host 'PASS: name request validation before mutation, authentication, tenant and request-ID boundaries'

    $result=Invoke-NamingTest -FunctionName Lookup
    $match=@($result.Body.matches)[0]
    Assert-True ($match.assignedDeviceName -ceq 'OLD-NAME' -and $match.assignedDeviceNameKnown -eq $true -and $match.managedDeviceName -ceq 'ENROLLED-NAME') 'Lookup conflated assigned and enrolled names.'
    $result=Invoke-LookupTest one
    Assert-True (@($result.Body.matches)[0].assignedDeviceNameKnown -eq $false) 'Missing displayName must be reported as unknown, not cleared.'
    $backendConfiguration.defaultTenantId=$global:wdlBackendTest_tenantB
    $env:WINDOWSDEVICELINK_CONFIGURATION_JSON=$backendConfiguration | ConvertTo-Json -Depth 8 -Compress
    $global:wdlBackendTest_response=$null
    $tenantRequest=[pscustomobject]@{ Headers=@{ 'X-WindowsDeviceLink-Key'='synthetic-api-key' } }
    $null=& (Join-Path $stageRoot 'Get-WindowsDeviceLinkTenants/run.ps1') -Request $tenantRequest -TriggerMetadata @{} *>&1
    $tenantBody=$global:wdlBackendTest_response.Body | ConvertFrom-Json
    Assert-True ($tenantBody.defaultTenantId -eq $global:wdlBackendTest_tenantB) 'Authenticated catalog must expose the configured default for named Webhook preflight.'
    Write-Host 'PASS: assigned/enrolled lookup fields and configured default tenant discovery'

    Write-Host "PASS: Azure backend runtime regressions on PowerShell $($PSVersionTable.PSVersion). No live cloud calls were made."
}
finally {
    foreach ($name in $environmentNames) { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name]) }
    if ($certificate) { $certificate.Dispose() }
    if ($rsa) { $rsa.Dispose() }
    Remove-Variable -Name wdlBackendTest_* -Scope Global -ErrorAction SilentlyContinue
    Remove-Item $stageRoot -Recurse -Force -ErrorAction SilentlyContinue
}

