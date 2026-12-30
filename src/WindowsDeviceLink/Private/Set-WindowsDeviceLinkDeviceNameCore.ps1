function Format-WindowsDeviceLinkGraphSession {
    param([Parameter(Mandatory)]$GraphContext)
    # Show the selected delegated route and requested scope only.
    # Never dump the entire SDK context or infer a PIM role from it.
    $authType = if ([string]$graphContext.AuthType -in @('Delegated','AppOnly')) { [string]$graphContext.AuthType } else { 'Unknown' }
    $credentialType = if ([string]$graphContext.TokenCredentialType -in @('InteractiveBrowser','DeviceCode')) { [string]$graphContext.TokenCredentialType } else { 'Unknown' }
    $wam = if ($graphContext.WamEnabled -is [bool]) { $graphContext.WamEnabled } else { 'Unknown' }
    $hasScope = if ($null -ne $graphContext.Scopes) { 'DeviceManagementServiceConfig.ReadWrite.All' -in @($graphContext.Scopes) } else { 'Unknown' }
    "AuthType=$authType | TokenCredentialType=$credentialType | WamEnabled=$wam | DeviceManagementServiceConfig.ReadWrite.All=$hasScope"
}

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
          [AllowNull()][string]$ExpectedSerialNumber, [switch]$SdkMode, [AllowNull()][string]$AccessToken,
          [Parameter(Mandatory)][ValidateSet('Preassociated','Associated')][string]$ExpectedAssociationState)
    Assert-WindowsDeviceLinkNameContext -TenantId $TenantId -SdkMode:$SdkMode -AccessToken $AccessToken
    $uri = "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$AssociationId"
    $record = Invoke-WindowsDeviceLinkGraphGet -Uri $uri -SdkMode:$SdkMode -AccessToken $AccessToken
    if ($record -is [array]) { throw 'Expected a single Device Association record.' }
    $parameters = @{Record=$record; TenantId=$TenantId.ToString(); ExpectedAssociationId=$AssociationId.ToString()}
    if ($ExpectedSerialNumber) { $parameters.ExpectedSerialNumber = $ExpectedSerialNumber }
    $result = ConvertTo-WindowsDeviceLinkAssociationResult @parameters
    if ([string]::IsNullOrWhiteSpace($result.SerialNumber)) { throw 'Device Association serial number is missing.' }
    if ($record.tenantId -and [string]$record.tenantId -ine $TenantId.ToString()) {
        throw 'The target association is in a different tenant.'
    }
    if ($ExpectedAssociationState -eq 'Associated') {
        if (-not $result.CanUpdateAssociatedName) {
            throw 'The record is no longer in the expected Associated state. Refresh cloud state and verify the association in Intune.'
        }
    }
    elseif (-not (Test-WindowsDeviceLinkNameTargetState -Record $record -ExpectedAssociationState Preassociated)) {
        throw 'Assigned name update requires a pre-associated record with no managed-device link. For an associated device, explicitly specify -ExpectedAssociationState Associated and -SerialNumber.'
    }
    $result
}

function Test-WindowsDeviceLinkNameAlreadySet {
    param(
        [Parameter(Mandatory)]$Target,
        [Parameter(Mandatory)][AllowEmptyString()][string]$DeviceName,
        [switch]$ClearAssignment,
        [string]$ExpectedAssignedDeviceName
    )
    if (-not $ClearAssignment) {
        return ($Target.AssignedDeviceNameKnown -and [string]::Equals($Target.AssignedDeviceName,$DeviceName,[StringComparison]::Ordinal))
    }
    if ($Target.AssignedDeviceNameKnown -ne $true) {
        throw 'The individual assignment is unknown. Refresh cloud state before clearing the name.'
    }
    if ([string]::IsNullOrEmpty($Target.AssignedDeviceName)) { return $true }
    if ([string]::IsNullOrWhiteSpace($Target.AssignedDeviceName) -or
        ($ExpectedAssignedDeviceName -and -not [string]::Equals($Target.AssignedDeviceName,$ExpectedAssignedDeviceName,[StringComparison]::Ordinal))) {
        throw 'The individual assignment changed or is invalid. Refresh cloud state and confirm the current name.'
    }
    return $false
}

function Set-WindowsDeviceLinkAssignedNameWithContext {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact='Medium')]
    param(
        [Parameter(Mandatory)][guid]$AssociationId,
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][AllowEmptyString()][ValidateNotNull()][object]$DeviceName,
        [switch]$ClearAssignment,
        [string]$ExpectedAssignedDeviceName,
        [AllowNull()][string]$ExpectedSerialNumber,
        [AllowNull()][string]$ExpectedAccount,
        [ValidateSet('Preassociated','Associated')][string]$ExpectedAssociationState='Preassociated',
        [switch]$SdkMode,
        [AllowNull()][string]$AccessToken
    )
    if ($AssociationId -eq [guid]::Empty) { throw 'AssociationId must not be empty.' }
    Assert-WindowsDeviceLinkDeviceName -DeviceName $DeviceName -ClearAssignment:$ClearAssignment
    if ($ClearAssignment -and [string]::IsNullOrWhiteSpace($ExpectedSerialNumber)) {
        throw 'Clearing the assigned name requires the expected serial number.'
    }
    if ($ExpectedAssociationState -eq 'Associated' -and [string]::IsNullOrWhiteSpace($ExpectedSerialNumber)) {
        throw 'An associated name update requires the expected serial number.'
    }
    $read = @{ AssociationId=$AssociationId; TenantId=$TenantId; SdkMode=$SdkMode; AccessToken=$AccessToken; ExpectedSerialNumber=$ExpectedSerialNumber; ExpectedAssociationState=$ExpectedAssociationState }
    $before = Get-WindowsDeviceLinkNameTarget @read
    $read.ExpectedSerialNumber = $before.SerialNumber
    $result = [ordered]@{
        PSTypeName='Windows.DeviceLink.AssignedNameResult'; Success=$false; Changed=$false
        Status='NotAttempted'; RetrySafe=$false; TenantId=$TenantId.ToString(); AssociationId=$AssociationId.ToString()
        SerialNumber=$before.SerialNumber; RequestedDeviceName=$DeviceName
        PreviousAssignedDeviceName=$before.AssignedDeviceName; AssignedDeviceName=$before.AssignedDeviceName
        AssignedDeviceNameKnown=$before.AssignedDeviceNameKnown; Message=$null
    }
    if (Test-WindowsDeviceLinkNameAlreadySet -Target $before -DeviceName $DeviceName -ClearAssignment:$ClearAssignment -ExpectedAssignedDeviceName $ExpectedAssignedDeviceName) {
        $result.Success=$true; $result.Status='Verified'; $result.RetrySafe=$true; $result.Message='The requested assigned name already matches. No change was made.'
        return [pscustomobject]$result
    }
    $action = if ($ClearAssignment) {
        "Clear the individual Autopilot name '$($before.AssignedDeviceName)' for the next enrollment. Keep the current PC and Intune name"
    } else { "Assign Autopilot device name '$DeviceName' for the next enrollment" }
    if (-not $PSCmdlet.ShouldProcess("$($before.SerialNumber) ($ExpectedAssociationState) in tenant $TenantId", $action)) {
        $result.Status='Skipped'; $result.RetrySafe=$true; $result.Message='The assigned name was not changed.'
        return [pscustomobject]$result
    }
    # Revalidate identity and eligibility immediately before the PATCH.
    $confirmedName = $before.AssignedDeviceName
    $before = Get-WindowsDeviceLinkNameTarget @read
    $result.PreviousAssignedDeviceName=$before.AssignedDeviceName
    $result.AssignedDeviceName=$before.AssignedDeviceName
    $result.AssignedDeviceNameKnown=$before.AssignedDeviceNameKnown
    if (Test-WindowsDeviceLinkNameAlreadySet -Target $before -DeviceName $DeviceName -ClearAssignment:$ClearAssignment -ExpectedAssignedDeviceName $confirmedName) {
        $result.Success=$true; $result.Status='Verified'; $result.RetrySafe=$true; $result.Message='The requested assigned name already matches. No change was made.'
        return [pscustomobject]$result
    }
    Assert-WindowsDeviceLinkNameContext -TenantId $TenantId -SdkMode:$SdkMode -AccessToken $AccessToken
    $uri = "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$AssociationId"
    if ($SdkMode) {
        $graphContext = Get-MgContext
        if ($ExpectedAccount -and $ExpectedAccount -ine [string]$graphContext.Account) {
            throw 'The signed-in account changed. Refresh cloud state and confirm the account before applying a name.'
        }
        Write-Information -Tags WindowsDeviceLinkNamePatch -MessageData ("Name PATCH | " + (Format-WindowsDeviceLinkGraphSession -GraphContext $graphContext))
    }
    try {
        Invoke-WindowsDeviceLinkGraphAssignedNamePatch -Uri $uri -DeviceName $DeviceName -ClearAssignment:$ClearAssignment -SdkMode:$SdkMode -AccessToken $AccessToken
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
    # Graph may return an explicitly null or empty displayName. An omitted or
    # malformed field is never sufficient proof, even after HTTP 200.
    $matchesRequest = if ($ClearAssignment) { [string]::IsNullOrEmpty($after.AssignedDeviceName) }
        else { [string]::Equals($after.AssignedDeviceName,$DeviceName,[StringComparison]::Ordinal) }
    if (-not $after.AssignedDeviceNameKnown -or -not $matchesRequest) {
        $result.Status='Unverified'; $result.Message='PATCH returned, but the requested assigned name could not be verified. Do not blindly retry.'
        return [pscustomobject]$result
    }
    $result.Success=$true; $result.Changed=$true; $result.Status='Verified'; $result.RetrySafe=$true
    $result.Message=if ($ClearAssignment) { 'Individual assigned name cleared and verified in Microsoft Graph. The current PC and Intune names are unchanged.' }
        else { 'Assigned device name was updated and verified in Microsoft Graph. OOBE behavior has not been verified by this operation.' }
    [pscustomobject]$result
}

function Set-WindowsDeviceLinkDeviceNameCore {
    [CmdletBinding(DefaultParameterSetName='Direct',SupportsShouldProcess,ConfirmImpact='Medium')]
    param(
        [Parameter(Mandatory)][guid]$AssociationId,
        [Parameter(Mandatory)][AllowEmptyString()][ValidateNotNull()][object]$DeviceName,
        [switch]$ClearAssignment,
        [ValidateNotNullOrEmpty()][string]$ExpectedAssignedDeviceName,
        [Parameter(Mandatory,ParameterSetName='Direct')][ValidateSet('Interactive','DeviceCode','AccessToken')][string]$Method,
        [Parameter(ParameterSetName='Direct')][ValidateNotNullOrEmpty()][string]$TenantId,
        [Parameter(ParameterSetName='Direct')][ValidateNotNullOrEmpty()][string]$ClientId,
        [Parameter(ParameterSetName='Direct')][Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNullOrEmpty()][string]$SerialNumber,
        [Parameter(ParameterSetName='Direct')][securestring]$AccessToken,
        [Parameter(ParameterSetName='Direct')][string]$ExpectedAccount,
        [Parameter(ParameterSetName='Direct')][ValidateNotNullOrEmpty()][string]$Environment='Global',
        [Parameter(ParameterSetName='Direct')][ValidateRange(1,600)][double]$ClientTimeout=100,
        [Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNull()][uri]$BackendUri,
        [Parameter(Mandatory,ParameterSetName='Backend')][ValidateNotNull()][securestring]$BackendApiKey,
        [Parameter(Mandatory,ParameterSetName='Backend')][guid]$TargetTenantId,
        [Parameter(ParameterSetName='Backend')][ValidateRange(5,600)][int]$TimeoutSeconds=120,
        [ValidateSet('Preassociated','Associated')][string]$ExpectedAssociationState='Preassociated'
    )
    Assert-WindowsDeviceLinkDeviceName -DeviceName $DeviceName -ClearAssignment:$ClearAssignment
    $clearOptions = @{}
    if ($ClearAssignment) {
        if ([string]::IsNullOrWhiteSpace($SerialNumber)) { throw 'Specify -SerialNumber to clear an individual assignment.' }
        if ($PSCmdlet.ParameterSetName -eq 'Direct' -and [string]::IsNullOrWhiteSpace($TenantId)) { throw 'Specify -TenantId to clear an individual assignment.' }
        $clearOptions.ClearAssignment = $true
        if ($PSBoundParameters.ContainsKey('ExpectedAssignedDeviceName')) {
            if ([string]::IsNullOrWhiteSpace($ExpectedAssignedDeviceName)) { throw 'A verified original name is required.' }
            $clearOptions.ExpectedAssignedDeviceName = $ExpectedAssignedDeviceName
        }
    }
    if ($AssociationId -eq [guid]::Empty) { throw 'AssociationId must not be empty.' }
    if ($ExpectedAssociationState -eq 'Associated' -and [string]::IsNullOrWhiteSpace($SerialNumber)) {
        throw 'Specify -SerialNumber for an associated device.'
    }
    if ($PSCmdlet.ParameterSetName -eq 'Backend') {
        $plainKey=$null; $credential=$null
        try {
            $credential=New-Object System.Management.Automation.PSCredential('api-key',$BackendApiKey)
            $plainKey=$credential.GetNetworkCredential().Password
            $catalog=Assert-WindowsDeviceLinkBackendNameCapability -BackendUri $BackendUri -BackendApiKey $plainKey -TargetTenantId $TargetTenantId -TimeoutSeconds $TimeoutSeconds
            if ($ExpectedAssociationState -eq 'Associated' -and 'AssociatedDeviceName' -notin @($catalog.capabilities)) {
                throw 'Update the Function App to a version that advertises AssociatedDeviceName. No name request was sent.'
            }
            if ($ClearAssignment -and 'ClearAssignedDeviceName' -notin @($catalog.capabilities)) {
                throw 'Update the Function App to a version that advertises ClearAssignedDeviceName. No name request was sent.'
            }
            $action = if ($ClearAssignment) { 'Clear the individual Autopilot name for the next enrollment through the Function backend. Keep the current PC and Intune name' }
                else { "Assign Autopilot device name '$DeviceName' for the next enrollment through the Function backend" }
            if (-not $PSCmdlet.ShouldProcess("$SerialNumber ($ExpectedAssociationState) in tenant $TargetTenantId", $action)) {
                return [pscustomobject]@{
                    PSTypeName='Windows.DeviceLink.AssignedNameResult'; Success=$false; Changed=$false; Status='Skipped'; RetrySafe=$true
                    TenantId=$TargetTenantId.ToString(); AssociationId=$AssociationId.ToString(); SerialNumber=$SerialNumber
                    RequestedDeviceName=$DeviceName; AssignedDeviceName=$null; AssignedDeviceNameKnown=$false
                    Message='The assigned name was not changed.'
                }
            }
            return Invoke-WindowsDeviceLinkBackendName -BackendUri $BackendUri -BackendApiKey $plainKey -TargetTenantId $TargetTenantId -AssociationId $AssociationId -SerialNumber $SerialNumber -DeviceName $DeviceName -TimeoutSeconds $TimeoutSeconds -ExpectedAssociationState $ExpectedAssociationState @clearOptions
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
                Connect-WindowsDeviceLink @connect -ErrorAction Stop | Out-Null
                Assert-WindowsDeviceLinkDelegatedContext
                $context=Get-MgContext
                if ($ExpectedAccount -and $ExpectedAccount -ine [string]$context.Account) {
                    throw 'The signed-in account changed. Sign in again before applying a name.'
                }
                $ExpectedAccount=[string]$context.Account
                $effectiveTenant=[string]$context.TenantId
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
        $update=@{ AssociationId=$AssociationId; TenantId=$effectiveGuid; DeviceName=$DeviceName; ExpectedSerialNumber=$SerialNumber; ExpectedAssociationState=$ExpectedAssociationState; SdkMode=$sdkMode; AccessToken=$plainToken }
        if ($sdkMode -and $ExpectedAccount) { $update.ExpectedAccount=$ExpectedAccount }
        foreach ($key in @('Confirm','WhatIf')) { if ($PSBoundParameters.ContainsKey($key)) { $update[$key]=$PSBoundParameters[$key] } }
        Set-WindowsDeviceLinkAssignedNameWithContext @update @clearOptions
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

