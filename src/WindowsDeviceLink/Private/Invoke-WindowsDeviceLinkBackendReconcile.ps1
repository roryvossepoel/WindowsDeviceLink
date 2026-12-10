function Invoke-WindowsDeviceLinkBackendReconcile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateNotNull()][uri]$BackendUri,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BackendApiKey,
        [Parameter(Mandatory)][PSTypeName('Windows.DeviceLink.Information')][psobject]$InputObject,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetTenantId,
        [AllowNull()][AllowEmptyString()][string]$SourceTenantId,
        [switch]$RepairExistingAssociation,
        [ValidateNotNullOrEmpty()][string]$DeviceName,
        [ValidateRange(5,600)][int]$TimeoutSeconds = 120,
        [scriptblock]$RequestScript
    )

    $nameRequested=$PSBoundParameters.ContainsKey('DeviceName')
    if ($nameRequested) {
        Assert-WindowsDeviceLinkDeviceName -DeviceName $DeviceName
        $null=Assert-WindowsDeviceLinkBackendNameCapability -BackendUri $BackendUri -BackendApiKey $BackendApiKey -TargetTenantId ([guid]$TargetTenantId) -TimeoutSeconds $TimeoutSeconds
    }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $endpoint = Resolve-WindowsDeviceLinkBackendEndpoint -BackendUri $BackendUri -Route reconcile
    $requestId = [guid]::NewGuid().ToString()
    $headers = @{
        'X-WindowsDeviceLink-Key' = $BackendApiKey
        'X-WindowsDeviceLink-Schema' = '1'
        'X-WindowsDeviceLink-RequestId' = $requestId
    }
    $payload = [ordered]@{
        schemaVersion = 1
        requestType = 'DeviceLinkReconcile'
        requestId = $requestId
        sourceTenantId = if ($SourceTenantId) { $SourceTenantId } else { $null }
        targetTenantId = $TargetTenantId
        repairExistingAssociation = [bool]$RepairExistingAssociation
        device = [ordered]@{ serialNumber=[string]$InputObject.SerialNumber; deviceLink=[string]$InputObject.DeviceLink }
    }
    if ($nameRequested) { $payload.deviceName=$DeviceName }
    $body = $payload | ConvertTo-Json -Depth 5 -Compress
    try {
        $response = if ($RequestScript) { & $RequestScript $endpoint $headers $body $TimeoutSeconds } else {
            Invoke-RestMethod -Method Post -Uri $endpoint -Headers $headers -ContentType 'application/json' -Body $body -TimeoutSec $TimeoutSeconds -ErrorAction Stop
        }
        if (-not $response -or ($response.success -ne $true -and (-not $nameRequested -or $response.associationSucceeded -ne $true))) { throw 'The Function reconcile operation did not return success.' }
        $safe=Protect-WindowsDeviceLinkObject -InputObject $response -SensitiveValue @($BackendApiKey,[string]$InputObject.DeviceLink)
        if ($nameRequested) {
            $associationId=[guid]::Empty
            $associationText=if($safe.targetAssociationId){[string]$safe.targetAssociationId}else{[string]$safe.associationId}
            $null=[guid]::TryParse($associationText,[ref]$associationId)
            $nameResult=ConvertTo-WindowsDeviceLinkBackendNameResult -Response $safe -TargetTenantId ([guid]$TargetTenantId) -AssociationId $associationId -SerialNumber ([string]$InputObject.SerialNumber) -DeviceName $DeviceName -RequestId $requestId
            $safe | Add-Member -NotePropertyName nameUpdateResult -NotePropertyValue $nameResult -Force
            $safe | Add-Member -NotePropertyName success -NotePropertyValue ([bool]($safe.associationSucceeded -eq $true -and $nameResult.Success)) -Force
            $safe | Add-Member -NotePropertyName nameUpdateSucceeded -NotePropertyValue ([bool]$nameResult.Success) -Force
            $safe | Add-Member -NotePropertyName retrySafe -NotePropertyValue $false -Force
        }
        $safe
    }
    catch {
        $detail = Protect-WindowsDeviceLinkSensitiveText -Text ([string]$_.Exception.Message) -SensitiveValue @($BackendApiKey,[string]$InputObject.DeviceLink)
        throw "WindowsDeviceLink Function reconcile failed. Request ID: $requestId. $detail"
    }
    finally {
        $headers.Remove('X-WindowsDeviceLink-Key') | Out-Null
        $body = $null
    }
}

