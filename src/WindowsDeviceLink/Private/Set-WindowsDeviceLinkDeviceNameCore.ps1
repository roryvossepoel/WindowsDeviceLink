function Assert-WindowsDeviceLinkNameContext {
    param([Parameter(Mandatory)][guid]$TenantId, [switch]$SdkMode, [AllowNull()][string]$AccessToken)
    if ($TenantId -eq [guid]::Empty) { throw 'An explicit effective tenant is required.' }
    if ($SdkMode) {
        Assert-WindowsDeviceLinkDelegatedContext
        $context = Get-MgContext
        if ([string]$context.TenantId -ine $TenantId.ToString()) {
            throw 'Graph is not connected to the expected tenant.'
        }
    }
    else {
        if ([string]::IsNullOrWhiteSpace($AccessToken)) { throw 'Native name update requires an authenticated token.' }
        $tokenTenant = Resolve-WindowsDeviceLinkAccessTokenTenantId -AccessToken $AccessToken
        if ($tokenTenant -and $tokenTenant -ine $TenantId.ToString()) { throw 'Graph access token tenant differs from the expected tenant.' }
    }
}

function Get-WindowsDeviceLinkNameTarget {
    param([Parameter(Mandatory)][guid]$AssociationId, [Parameter(Mandatory)][guid]$TenantId,
          [AllowNull()][string]$ExpectedSerialNumber, [switch]$SdkMode, [AllowNull()][string]$AccessToken)
    Assert-WindowsDeviceLinkNameContext -TenantId $TenantId -SdkMode:$SdkMode -AccessToken $AccessToken
    $uri = "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$AssociationId"
    $record = Invoke-WindowsDeviceLinkGraphGet -Uri $uri -SdkMode:$SdkMode -AccessToken $AccessToken
    $parameters = @{Record=$record; TenantId=$TenantId.ToString(); ExpectedAssociationId=$AssociationId.ToString()}
    if ($ExpectedSerialNumber) { $parameters.ExpectedSerialNumber = $ExpectedSerialNumber }
    $result = ConvertTo-WindowsDeviceLinkAssociationResult @parameters
    if ([string]::IsNullOrWhiteSpace($result.SerialNumber)) { throw 'Device Association serial number is missing.' }
    if ($result.AssociationState -ine 'preassociated' -or
        -not (Test-WindowsDeviceLinkGraphRecordProperty -Record $record -Name 'managedDeviceId') -or
        $result.ManagedDeviceId) {
        throw 'Assigned name update requires a pre-associated record with no managed-device link.'
    }
    $result
}

function Set-WindowsDeviceLinkAssignedNameWithContext {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact='Medium')]
    param(
        [Parameter(Mandatory)][guid]$AssociationId,
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][string]$DeviceName,
        [AllowNull()][string]$ExpectedSerialNumber,
        [switch]$SdkMode,
        [AllowNull()][string]$AccessToken
    )
    if ($AssociationId -eq [guid]::Empty) { throw 'AssociationId must not be empty.' }
    Assert-WindowsDeviceLinkDeviceName -DeviceName $DeviceName
    $read = @{ AssociationId=$AssociationId; TenantId=$TenantId; SdkMode=$SdkMode; AccessToken=$AccessToken; ExpectedSerialNumber=$ExpectedSerialNumber }
    $before = Get-WindowsDeviceLinkNameTarget @read
    $read.ExpectedSerialNumber = $before.SerialNumber
    $result = [ordered]@{
        PSTypeName='Windows.DeviceLink.AssignedNameResult'; Success=$false; Changed=$false
        Status='NotAttempted'; RetrySafe=$false; TenantId=$TenantId.ToString(); AssociationId=$AssociationId.ToString()
        SerialNumber=$before.SerialNumber; RequestedDeviceName=$DeviceName
        PreviousAssignedDeviceName=$before.AssignedDeviceName; AssignedDeviceName=$before.AssignedDeviceName
        AssignedDeviceNameKnown=$before.AssignedDeviceNameKnown; Message=$null
    }
    if ($before.AssignedDeviceNameKnown -and [string]::Equals($before.AssignedDeviceName,$DeviceName,[StringComparison]::Ordinal)) {
        $result.Success=$true; $result.Status='Verified'; $result.RetrySafe=$true; $result.Message='The requested assigned name already matches. No change was made.'
        return [pscustomobject]$result
    }
    if (-not $PSCmdlet.ShouldProcess("$($before.SerialNumber) in tenant $TenantId", "Assign device name '$DeviceName'")) {
        $result.Status='Skipped'; $result.RetrySafe=$true; $result.Message='The assigned name was not changed.'
        return [pscustomobject]$result
    }
    # Revalidate identity and eligibility immediately before the PATCH.
    $before = Get-WindowsDeviceLinkNameTarget @read
    $result.PreviousAssignedDeviceName=$before.AssignedDeviceName
    $result.AssignedDeviceName=$before.AssignedDeviceName
    $result.AssignedDeviceNameKnown=$before.AssignedDeviceNameKnown
    if ($before.AssignedDeviceNameKnown -and [string]::Equals($before.AssignedDeviceName,$DeviceName,[StringComparison]::Ordinal)) {
        $result.Success=$true; $result.Status='Verified'; $result.RetrySafe=$true; $result.Message='The requested assigned name already matches. No change was made.'
        return [pscustomobject]$result
    }
    Assert-WindowsDeviceLinkNameContext -TenantId $TenantId -SdkMode:$SdkMode -AccessToken $AccessToken
    $uri = "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$AssociationId"
    try {
        Invoke-WindowsDeviceLinkGraphAssignedNamePatch -Uri $uri -DeviceName $DeviceName -SdkMode:$SdkMode -AccessToken $AccessToken
    }
    catch {
        $result.Status='Unverified'; $result.AssignedDeviceName=$null; $result.AssignedDeviceNameKnown=$false
        $result.Message=Protect-WindowsDeviceLinkSensitiveText -Text ([string]$_.Exception.Message) -SensitiveValue @($AccessToken)
        return [pscustomobject]$result
    }
    try { $after = Get-WindowsDeviceLinkNameTarget @read }
    catch {
        $result.Status='Unverified'; $result.AssignedDeviceName=$null; $result.AssignedDeviceNameKnown=$false
        $result.Message='PATCH returned, but post-write association verification failed. Read the association before another mutation.'
        return [pscustomobject]$result
    }
    $result.AssignedDeviceName=$after.AssignedDeviceName
    $result.AssignedDeviceNameKnown=$after.AssignedDeviceNameKnown
    if (-not $after.AssignedDeviceNameKnown -or -not [string]::Equals($after.AssignedDeviceName,$DeviceName,[StringComparison]::Ordinal)) {
        $result.Status='Unverified'; $result.Message='PATCH returned, but the requested assigned name could not be verified. Do not blindly retry.'
        return [pscustomobject]$result
    }
    $result.Success=$true; $result.Changed=$true; $result.Status='Verified'; $result.RetrySafe=$true
    $result.Message='Assigned device name was updated and verified in Microsoft Graph. OOBE behavior has not been verified by this operation.'
    [pscustomobject]$result
}

function Set-WindowsDeviceLinkDeviceNameCore {
    [CmdletBinding(DefaultParameterSetName='Direct',SupportsShouldProcess,ConfirmImpact='Medium')]
    param(
        [Parameter(Mandatory)][guid]$AssociationId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DeviceName,
        [Parameter(Mandatory,ParameterSetName='Direct')][ValidateSet('Interactive','DeviceCode','AccessToken')][string]$Method,
        [Parameter(ParameterSetName='Direct')][ValidateNotNullOrEmpty()][string]$TenantId,
        [Parameter(ParameterSetName='Direct')][ValidateNotNullOrEmpty()][string]$ClientId,
        [Parameter(ParameterSetName='Direct')][Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNullOrEmpty()][string]$SerialNumber,
        [Parameter(ParameterSetName='Direct')][securestring]$AccessToken,
        [Parameter(ParameterSetName='Direct')][ValidateNotNullOrEmpty()][string]$Environment='Global',
        [Parameter(ParameterSetName='Direct')][ValidateRange(1,600)][double]$ClientTimeout=100,
        [Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNull()][uri]$BackendUri,
        [Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNull()][securestring]$BackendApiKey,
        [Parameter(Mandatory,ParameterSetName='Backend')][guid]$TargetTenantId,
        [Parameter(ParameterSetName='Backend')][ValidateRange(5,600)][int]$TimeoutSeconds=120
    )
    Assert-WindowsDeviceLinkDeviceName -DeviceName $DeviceName
    if ($AssociationId -eq [guid]::Empty) { throw 'AssociationId must not be empty.' }
    if ($PSCmdlet.ParameterSetName -eq 'Backend') {
        $plainKey=$null; $credential=$null
        try {
            $credential=New-Object System.Management.Automation.PSCredential('api-key',$BackendApiKey)
            $plainKey=$credential.GetNetworkCredential().Password
            $null=Assert-WindowsDeviceLinkBackendNameCapability -BackendUri $BackendUri -BackendApiKey $plainKey -TargetTenantId $TargetTenantId -TimeoutSeconds $TimeoutSeconds
            if (-not $PSCmdlet.ShouldProcess("$SerialNumber in tenant $TargetTenantId", "Assign device name '$DeviceName' through the Function backend")) {
                return [pscustomobject]@{
                    PSTypeName='Windows.DeviceLink.AssignedNameResult'; Success=$false; Changed=$false; Status='Skipped'; RetrySafe=$true
                    TenantId=$TargetTenantId.ToString(); AssociationId=$AssociationId.ToString(); SerialNumber=$SerialNumber
                    RequestedDeviceName=$DeviceName; AssignedDeviceName=$null; AssignedDeviceNameKnown=$false
                    Message='The assigned name was not changed.'
                }
            }
            return Invoke-WindowsDeviceLinkBackendName -BackendUri $BackendUri -BackendApiKey $plainKey -TargetTenantId $TargetTenantId -AssociationId $AssociationId -SerialNumber $SerialNumber -DeviceName $DeviceName -TimeoutSeconds $TimeoutSeconds
        }
        finally { $plainKey=$null; $credential=$null }
    }
    if ($Environment -ne 'Global') { throw 'Assigned device naming currently supports the Global Microsoft cloud only.' }
    $plainToken=$null
    try {
        $sdkMode=$false
        $requestedTenant=$TenantId
        switch ($Method) {
            'Interactive' {
                $connect=@{Environment=$Environment; ClientTimeout=$ClientTimeout}
                if ($TenantId) { $connect.TenantId=$TenantId }
                if ($ClientId) { $connect.ClientId=$ClientId }
                Connect-WindowsDeviceLink @connect | Out-Null
                Assert-WindowsDeviceLinkDelegatedContext
                $effectiveTenant=[string](Get-MgContext).TenantId
                $sdkMode=$true
            }
            'DeviceCode' {
                $parameters=@{}
                if ($TenantId) { $parameters.TenantId=$TenantId }
                if ($ClientId) { $parameters.ClientId=$ClientId }
                $token=Get-WindowsDeviceLinkDeviceCodeToken @parameters
                $effectiveTenant=[string]$token.TenantId
                $plainToken=[string]$token.AccessToken
                $token=$null
            }
            'AccessToken' {
                if (-not $AccessToken) { throw 'An internal access token is required.' }
                $credential=New-Object System.Management.Automation.PSCredential('token',$AccessToken)
                $plainToken=$credential.GetNetworkCredential().Password
                $credential=$null
                $effectiveTenant=Resolve-WindowsDeviceLinkAccessTokenTenantId -AccessToken $plainToken
                if (-not $effectiveTenant) { $effectiveTenant=$TenantId }
            }
        }
        $effectiveGuid=[guid]::Empty
        if (-not [guid]::TryParse($effectiveTenant,[ref]$effectiveGuid) -or $effectiveGuid -eq [guid]::Empty) { throw 'Unable to resolve an authenticated tenant GUID.' }
        if ($requestedTenant -and $requestedTenant -ine $effectiveTenant) { throw 'Authenticated tenant differs from the requested tenant.' }
        $update=@{ AssociationId=$AssociationId; TenantId=$effectiveGuid; DeviceName=$DeviceName; ExpectedSerialNumber=$SerialNumber; SdkMode=$sdkMode; AccessToken=$plainToken }
        foreach ($key in @('Confirm','WhatIf')) { if ($PSBoundParameters.ContainsKey($key)) { $update[$key]=$PSBoundParameters[$key] } }
        Set-WindowsDeviceLinkAssignedNameWithContext @update
    }
    finally { $plainToken=$null; $token=$null; $credential=$null }
}

function Invoke-WindowsDeviceLinkNameAfterRegistration {
    param(
        [Parameter(Mandatory)]$Registration,
        [Parameter(Mandatory)][string]$DeviceName,
        [switch]$SdkMode,
        [AllowNull()][string]$AccessToken
    )
    try {
        $nameResult=Set-WindowsDeviceLinkAssignedNameWithContext -AssociationId ([guid]$Registration.Id) -TenantId ([guid]$Registration.TenantId) -ExpectedSerialNumber $Registration.SerialNumber -DeviceName $DeviceName -SdkMode:$SdkMode -AccessToken $AccessToken -Confirm:$false
    }
    catch {
        $nameResult=[pscustomobject]@{Success=$false; Changed=$false; Status='Unverified'; RetrySafe=$false; AssignedDeviceName=$null; AssignedDeviceNameKnown=$false; Message=(Protect-WindowsDeviceLinkSensitiveText -Text ([string]$_.Exception.Message) -SensitiveValue @($AccessToken))}
    }
    $Registration.AssignedDeviceName=$nameResult.AssignedDeviceName
    $Registration.AssignedDeviceNameKnown=$nameResult.AssignedDeviceNameKnown
    $Registration | Add-Member -NotePropertyName RegistrationSucceeded -NotePropertyValue $true -Force
    $Registration | Add-Member -NotePropertyName NameUpdateSucceeded -NotePropertyValue ([bool]$nameResult.Success) -Force
    $Registration | Add-Member -NotePropertyName NameUpdateResult -NotePropertyValue $nameResult -Force
    $Registration | Add-Member -NotePropertyName Success -NotePropertyValue ([bool]$nameResult.Success) -Force
    $Registration | Add-Member -NotePropertyName RetrySafe -NotePropertyValue $false -Force
    if (-not $nameResult.Success) { Write-Warning 'Registration succeeded, but naming is not verified. The association was retained. Inspect it before another mutation.' }
    $Registration
}

