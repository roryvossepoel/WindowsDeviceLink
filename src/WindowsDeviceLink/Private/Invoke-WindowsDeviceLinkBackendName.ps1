function Assert-WindowsDeviceLinkBackendNameCapability {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][uri]$BackendUri,
        [Parameter(Mandatory)][string]$BackendApiKey,
        [Parameter(Mandatory)][guid]$TargetTenantId,
        [ValidateRange(5,600)][int]$TimeoutSeconds = 120,
        [AllowNull()]$Catalog
    )
    if ($TargetTenantId -eq [guid]::Empty) { throw 'Naming requires an explicit effective target tenant.' }
    if (-not $Catalog) {
        $Catalog = Invoke-WindowsDeviceLinkBackendTenantCatalog -BackendUri $BackendUri -BackendApiKey $BackendApiKey -TimeoutSeconds $TimeoutSeconds
    }
    if ('AssignedDeviceName' -notin @($Catalog.capabilities)) {
        throw 'The Function backend does not advertise AssignedDeviceName support. Update the Function App before requesting a name. No state was changed.'
    }
    $target = $TargetTenantId.ToString()
    if (@($Catalog.tenants | Where-Object { [string]$_.tenantId -ieq $target }).Count -ne 1) {
        throw 'The requested naming tenant is not uniquely present in the authenticated Function catalog.'
    }
    $Catalog
}

function Resolve-WindowsDeviceLinkWebhookNameContext {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][uri]$WebhookUri,
        [Parameter(Mandatory)][string]$WebhookApiKey,
        [AllowNull()][string]$TenantId,
        [ValidateRange(5,600)][int]$TimeoutSeconds = 120
    )
    if (-not $WebhookUri.IsAbsoluteUri -or $WebhookUri.Scheme -ne 'https' -or
        $WebhookUri.Query -or $WebhookUri.Fragment -or
        $WebhookUri.AbsolutePath.TrimEnd('/') -notmatch '(?i)/api/devicelink/preassociate$') {
        throw 'Webhook naming requires the WindowsDeviceLink HTTPS endpoint ending in /api/devicelink/preassociate so backend capabilities can be checked before registration.'
    }
    $base = [uri]($WebhookUri.AbsoluteUri.TrimEnd('/') -replace '(?i)/preassociate$','')
    $catalog = Invoke-WindowsDeviceLinkBackendTenantCatalog -BackendUri $base -BackendApiKey $WebhookApiKey -TimeoutSeconds $TimeoutSeconds
    $effectiveTenant = if ($TenantId) { $TenantId } else { [string]$catalog.defaultTenantId }
    $parsed = [guid]::Empty
    if (-not [guid]::TryParse($effectiveTenant,[ref]$parsed) -or $parsed -eq [guid]::Empty) {
        throw 'Webhook naming requires -TenantId or a configured default tenant advertised by the Function backend.'
    }
    $null = Assert-WindowsDeviceLinkBackendNameCapability -BackendUri $base -BackendApiKey $WebhookApiKey -TargetTenantId $parsed -TimeoutSeconds $TimeoutSeconds -Catalog $catalog
    [pscustomobject]@{ BackendUri=$base; TenantId=$parsed.ToString(); Catalog=$catalog }
}

function ConvertTo-WindowsDeviceLinkBackendNameResult {
    [CmdletBinding()]
    param(
        [AllowNull()]$Response,
        [Parameter(Mandatory)][guid]$TargetTenantId,
        [Parameter(Mandatory)][guid]$AssociationId,
        [Parameter(Mandatory)][string]$SerialNumber,
        [Parameter(Mandatory)][string]$DeviceName,
        [AllowNull()][string]$RequestId,
        [ValidateSet('Preassociated','Associated')][string]$ExpectedAssociationState='Preassociated'
    )
    $result = [ordered]@{
        PSTypeName='Windows.DeviceLink.AssignedNameResult'; Success=$false; Changed=$false
        Status='Unverified'; RetrySafe=$false; TenantId=$TargetTenantId.ToString(); AssociationId=$AssociationId.ToString()
        SerialNumber=$SerialNumber; RequestedDeviceName=$DeviceName; PreviousAssignedDeviceName=$null
        AssignedDeviceName=$null; AssignedDeviceNameKnown=$false; RequestId=$RequestId
        Message='The Function response did not verify the requested assigned name. Read cloud state before another mutation.'
    }
    if ($TargetTenantId -eq [guid]::Empty -or $AssociationId -eq [guid]::Empty -or -not $Response -or -not $Response.nameUpdateResult) { return [pscustomobject]$result }
    $name = $Response.nameUpdateResult
    if ($Response.success -isnot [bool] -or $Response.nameUpdateSucceeded -isnot [bool] -or
        $name.success -isnot [bool] -or $name.changed -isnot [bool] -or
        ($name.success -eq $true -and ($Response.success -ne $true -or $Response.nameUpdateSucceeded -ne $true))) {
        $result.Message='The Function response contained missing or contradictory naming success flags. Read cloud state before another mutation.'
        return [pscustomobject]$result
    }
    foreach ($field in @('tenantId','targetTenantId')) {
        if (Test-WindowsDeviceLinkGraphRecordProperty -Record $Response -Name $field) {
            $outerTenant=[guid]::Empty
            if (-not [guid]::TryParse([string]$Response.$field,[ref]$outerTenant) -or $outerTenant -ne $TargetTenantId) { return [pscustomobject]$result }
        }
    }
    foreach ($field in @('associationId','targetAssociationId')) {
        if (Test-WindowsDeviceLinkGraphRecordProperty -Record $Response -Name $field) {
            $outerAssociation=[guid]::Empty
            if (-not [guid]::TryParse([string]$Response.$field,[ref]$outerAssociation) -or $outerAssociation -ne $AssociationId) { return [pscustomobject]$result }
        }
    }
    if ((Test-WindowsDeviceLinkGraphRecordProperty -Record $Response -Name 'serialNumber') -and [string]$Response.serialNumber -ine $SerialNumber) { return [pscustomobject]$result }
    if ((Test-WindowsDeviceLinkGraphRecordProperty -Record $Response -Name 'requestedDeviceName') -and
        -not [string]::Equals([string]$Response.requestedDeviceName,$DeviceName,[StringComparison]::Ordinal)) { return [pscustomobject]$result }
    $responseTenant = [guid]::Empty
    $responseAssociation = [guid]::Empty
    if (($RequestId -and [string]$Response.requestId -ine $RequestId) -or
        -not [guid]::TryParse([string]$name.tenantId,[ref]$responseTenant) -or $responseTenant -ne $TargetTenantId -or
        -not [guid]::TryParse([string]$name.associationId,[ref]$responseAssociation) -or $responseAssociation -ne $AssociationId -or
        [string]$name.serialNumber -ine $SerialNumber -or
        -not [string]::Equals([string]$name.requestedDeviceName,$DeviceName,[StringComparison]::Ordinal)) {
        $result.Message='The Function naming response did not match the requested tenant, device or name. Read cloud state before another mutation.'
        return [pscustomobject]$result
    }
    if ($name.success -and $ExpectedAssociationState -eq 'Associated' -and (
            $name.associationState -isnot [string] -or $name.associationState -ine 'associated' -or
            $name.canUpdateAssociatedName -isnot [bool] -or -not $name.canUpdateAssociatedName)) {
        $result.Message='The Function response did not confirm the expected associated device. Refresh cloud state before another change.'
        return [pscustomobject]$result
    }
    if ($name.success -and $name.associationState -and $name.associationState -ine $ExpectedAssociationState) { return [pscustomobject]$result }
    $result.PreviousAssignedDeviceName = $name.previousAssignedDeviceName
    $known = $name.assignedDeviceNameKnown -is [bool] -and $name.assignedDeviceNameKnown -eq $true -and
        ($null -eq $name.assignedDeviceName -or $name.assignedDeviceName -is [string])
    $result.AssignedDeviceNameKnown = $known
    if ($known) { $result.AssignedDeviceName = $name.assignedDeviceName }
    if ($Response.success -eq $true -and $Response.nameUpdateSucceeded -eq $true -and $name.success -eq $true -and [string]$name.status -eq 'Verified' -and
        $known -and [string]::Equals([string]$name.assignedDeviceName,$DeviceName,[StringComparison]::Ordinal)) {
        $result.Success=$true; $result.Status='Verified'; $result.RetrySafe=$true
        $result.Changed=$name.changed -is [bool] -and $name.changed -eq $true
        $result.Message='The requested assigned device name was verified by the Function backend. OOBE behavior has not been verified by this operation.'
    }
    elseif ([string]$name.message) {
        $result.Message=[string]$name.message
    }
    [pscustomobject]$result
}

function Invoke-WindowsDeviceLinkBackendName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][uri]$BackendUri,
        [Parameter(Mandatory)][string]$BackendApiKey,
        [Parameter(Mandatory)][guid]$TargetTenantId,
        [Parameter(Mandatory)][guid]$AssociationId,
        [Parameter(Mandatory)][string]$SerialNumber,
        [Parameter(Mandatory)][string]$DeviceName,
        [ValidateRange(5,600)][int]$TimeoutSeconds = 120,
        [scriptblock]$RequestScript,
        [ValidateSet('Preassociated','Associated')][string]$ExpectedAssociationState='Preassociated'
    )
    Assert-WindowsDeviceLinkDeviceName -DeviceName $DeviceName
    if ($TargetTenantId -eq [guid]::Empty -or $AssociationId -eq [guid]::Empty -or [string]::IsNullOrWhiteSpace($SerialNumber)) {
        throw 'A target tenant, association ID and serial number are required for Backend naming.'
    }
    $endpoint = Resolve-WindowsDeviceLinkBackendEndpoint -BackendUri $BackendUri -Route name
    $requestId = [guid]::NewGuid().ToString()
    $headers = @{ 'X-WindowsDeviceLink-Key'=$BackendApiKey; 'X-WindowsDeviceLink-Schema'='1'; 'X-WindowsDeviceLink-RequestId'=$requestId }
    $payload = [ordered]@{
        schemaVersion=1; requestType='DeviceLinkAssignedName'; requestId=$requestId
        targetTenantId=$TargetTenantId.ToString(); associationId=$AssociationId.ToString(); serialNumber=$SerialNumber; deviceName=$DeviceName
    }
    # Keep the original payload for all pre-association callers and older servers.
    if ($ExpectedAssociationState -eq 'Associated') { $payload.expectedAssociationState='associated' }
    $body = $payload | ConvertTo-Json -Depth 5 -Compress
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $response = if ($RequestScript) { & $RequestScript $endpoint $headers $body $TimeoutSeconds } else {
            Invoke-RestMethod -Method Post -Uri $endpoint -Headers $headers -ContentType 'application/json' -Body $body -TimeoutSec $TimeoutSeconds -ErrorAction Stop
        }
        $safe = Protect-WindowsDeviceLinkObject -InputObject $response -SensitiveValue @($BackendApiKey)
        ConvertTo-WindowsDeviceLinkBackendNameResult -Response $safe -TargetTenantId $TargetTenantId -AssociationId $AssociationId -SerialNumber $SerialNumber -DeviceName $DeviceName -RequestId $requestId -ExpectedAssociationState $ExpectedAssociationState
    }
    catch {
        $result = ConvertTo-WindowsDeviceLinkBackendNameResult -Response $null -TargetTenantId $TargetTenantId -AssociationId $AssociationId -SerialNumber $SerialNumber -DeviceName $DeviceName -RequestId $requestId
        $detail = Protect-WindowsDeviceLinkSensitiveText -Text ([string]$_.Exception.Message) -SensitiveValue @($BackendApiKey)
        $result.Message = "The Function name update was not verified. Request ID: $requestId. Read cloud state before another mutation. $detail"
        $result
    }
    finally { $headers.Remove('X-WindowsDeviceLink-Key') | Out-Null; $body=$null }
}
