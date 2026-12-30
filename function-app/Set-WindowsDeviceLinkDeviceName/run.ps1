using namespace System.Net

param($Request, $TriggerMetadata)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\shared\BackendAuth.ps1')
. (Join-Path $PSScriptRoot '..\shared\AssociationOperations.ps1')

function Get-HeaderValue {
    param([Parameter(Mandatory)][object]$Headers,[Parameter(Mandatory)][string]$Name)
    foreach ($key in $Headers.Keys) {
        if ([string]$key -ieq $Name) { return [string]$Headers[$key] }
    }
    $null
}

function Write-JsonResponse {
    param([Parameter(Mandatory)][int]$StatusCode,[Parameter(Mandatory)][hashtable]$Body)
    Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
        StatusCode=$StatusCode
        Headers=@{ 'Content-Type'='application/json'; 'Cache-Control'='no-store' }
        Body=($Body | ConvertTo-Json -Depth 8 -Compress)
    })
}

$requestId=Get-HeaderValue -Headers $Request.Headers -Name 'X-WindowsDeviceLink-RequestId'
$provided=Get-HeaderValue -Headers $Request.Headers -Name 'X-WindowsDeviceLink-Key'
$expected=[Environment]::GetEnvironmentVariable('WINDOWSDEVICELINK_API_KEY')
if ([string]::IsNullOrWhiteSpace($expected)) {
    Write-JsonResponse -StatusCode 500 -Body @{ success=$false; requestId=$requestId; error='BackendConfigurationError'; message='The API key is not configured.' }
    return
}
if ([string]::IsNullOrWhiteSpace($provided) -or -not (Test-WindowsDeviceLinkSharedSecret -Expected $expected -Provided $provided)) {
    Write-JsonResponse -StatusCode 401 -Body @{ success=$false; requestId=$requestId; error='Unauthorized'; message='API key validation failed.' }
    return
}
if ((Get-HeaderValue -Headers $Request.Headers -Name 'X-WindowsDeviceLink-Schema') -ne '1') {
    Write-JsonResponse -StatusCode 400 -Body @{ success=$false; requestId=$requestId; error='UnsupportedSchema'; message='X-WindowsDeviceLink-Schema must be 1.' }
    return
}
try {
    $body=$Request.Body
    if ($body -is [string]) { $body=$body | ConvertFrom-Json -ErrorAction Stop }
    if (-not $body -or [int]$body.schemaVersion -ne 1 -or [string]$body.requestType -ne 'DeviceLinkAssignedName') {
        throw 'A schema v1 DeviceLinkAssignedName request is required.'
    }
    if ([string]::IsNullOrWhiteSpace([string]$body.requestId) -or ($requestId -and $requestId -ne [string]$body.requestId)) {
        throw 'Request ID header and body must match.'
    }
    $requestId=[string]$body.requestId
    $tenantId=[guid]::Empty
    $associationId=[guid]::Empty
    if (-not [guid]::TryParse([string]$body.targetTenantId,[ref]$tenantId) -or $tenantId -eq [guid]::Empty) { throw 'A nonempty targetTenantId GUID is required.' }
    if (-not [guid]::TryParse([string]$body.associationId,[ref]$associationId) -or $associationId -eq [guid]::Empty) { throw 'A nonempty associationId GUID is required.' }
    $serialNumber=([string]$body.serialNumber).Trim()
    if ([string]::IsNullOrWhiteSpace($serialNumber)) { throw 'serialNumber is required.' }
    # Older clients have only authorized changes to a pre-association.
    $expectedState='preassociated'
    if (Test-WindowsDeviceLinkBackendRecordProperty -Record $body -Name 'expectedAssociationState') {
        if ($body.expectedAssociationState -isnot [string] -or $body.expectedAssociationState -notin @('preassociated','associated')) {
            throw 'Invalid expectedAssociationState.'
        }
        $expectedState=$body.expectedAssociationState
    }
    # A missing, null or blank literal name must never imply permission to clear.
    $hasExpectedName=Test-WindowsDeviceLinkBackendRecordProperty -Record $body -Name 'expectedAssignedDeviceName'
    if (Test-WindowsDeviceLinkBackendRecordProperty -Record $body -Name 'nameAction') {
        if ($body.nameAction -isnot [string] -or $body.nameAction -cne 'Clear' -or
            (Test-WindowsDeviceLinkBackendRecordProperty -Record $body -Name 'deviceName')) {
            throw 'Invalid or conflicting name action.'
        }
        $nameParameters=@{ Clear=$true }
        if ($hasExpectedName) {
            if ($body.expectedAssignedDeviceName -isnot [string] -or [string]::IsNullOrWhiteSpace($body.expectedAssignedDeviceName)) {
                throw 'Expected an existing assigned name.'
            }
            $nameParameters.ExpectedAssignedDeviceName=$body.expectedAssignedDeviceName
        }
    }
    else {
        if ($hasExpectedName) { throw 'expectedAssignedDeviceName is reserved for clearing a name.' }
        Assert-WindowsDeviceLinkBackendDeviceName -DeviceName $body.deviceName
        $nameParameters=@{ DeviceName=$body.deviceName }
    }
}
catch {
    Write-JsonResponse -StatusCode 400 -Body @{ success=$false; requestId=$requestId; error='InvalidRequest'; message='Supply a matching request ID, target tenant, association, serial number and either a supported literal deviceName or nameAction Clear. Optional expectedAssociationState must be preassociated or associated.' }
    return
}
try { $allowed=@(Get-WindowsDeviceLinkAllowedTenants) }
catch {
    Write-JsonResponse -StatusCode 500 -Body @{ success=$false; requestId=$requestId; error='BackendConfigurationError'; message='The backend tenant configuration could not be loaded.' }
    return
}
if ($tenantId.ToString() -notin $allowed) {
    Write-JsonResponse -StatusCode 403 -Body @{ success=$false; requestId=$requestId; error='TenantNotAllowed'; message='The requested tenant is not in the backend allow list.' }
    return
}
try {
    $result=Set-WindowsDeviceLinkBackendAssignedName -TenantId $tenantId -AssociationId $associationId -SerialNumber $serialNumber -ExpectedAssociationState $expectedState @nameParameters
    Write-JsonResponse -StatusCode 200 -Body @{
        success=[bool]$result.success
        requestId=$requestId
        tenantId=$tenantId.ToString()
        targetTenantId=$tenantId.ToString()
        associationId=$associationId.ToString()
        serialNumber=$serialNumber
        requestedDeviceName=$result.requestedDeviceName
        assignedDeviceName=$result.assignedDeviceName
        assignedDeviceNameKnown=[bool]$result.assignedDeviceNameKnown
        changed=[bool]$result.changed
        status=$result.status
        retrySafe=[bool]$result.retrySafe
        nameUpdateSucceeded=[bool]$result.success
        nameUpdateResult=$result
        message=$result.message
    }
}
catch {
    Write-JsonResponse -StatusCode 502 -Body @{ success=$false; requestId=$requestId; retrySafe=$false; error='NameUpdateUnverified'; message='The assigned-name operation could not be verified. Read the association before another mutation.' }
}
