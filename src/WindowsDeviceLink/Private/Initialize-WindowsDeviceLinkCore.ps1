function Initialize-WindowsDeviceLinkCore {
    <#
    .SYNOPSIS
    Safely ensures that the local DeviceLink has a tenant-side preassociation and can optionally complete device-side association.

    .DESCRIPTION
    Orchestrates existing WindowsDeviceLink operations without performing destructive repair.
    The cmdlet obtains the local DeviceLink, checks the tenant-side Device Association, classifies
    health, and creates a preassociation only when the validated state is LocalOnly.

    By default, existing preassociated or associated records are left unchanged. Specify
    -Associate to opt in to association after the state has been verified as
    Preassociated.

    Direct mode uses the selected Microsoft Graph authentication method. Backend mode uses
    the WindowsDeviceLink Azure Function App for authoritative multitenant cloud lookup and
    pre-association, while native association still runs locally on the device.

    Backend mode never performs an implicit tenant move. If the current association is found
    in a different tenant than -TargetTenantId, initialization is blocked and an explicit
    tenant-move workflow is required. Completion uses the guarded Complete-WindowsDeviceLinkAssociation cmdlet and
    therefore performs at most one ConfigureDeviceLinkAsync call, with no retry, reset, cleanup,
    cloud deletion, or reboot.

    Unexpected, incomplete, unsupported, or unknown states are blocked rather than repaired
    automatically.

    For DeviceCode authentication, one token is acquired at the start and reused for lookup,
    registration, and verification so one initialization run requires only one device-code sign-in.

    This cmdlet never resets firmware state, removes an association, or reboots the device.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Direct', SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Direct')]
        [ValidateSet('DeviceCode','Interactive','AccessToken')]
        [string]$Method,
        [Parameter(ParameterSetName = 'Direct')][ValidateNotNullOrEmpty()][string]$TenantId,
        [ValidateNotNullOrEmpty()][string]$DeviceName,
        [Parameter(ParameterSetName = 'Direct')][ValidateNotNullOrEmpty()][string]$ClientId,
        [Parameter(ParameterSetName = 'Direct')][securestring]$AccessToken,
        [Parameter(Mandatory, ParameterSetName = 'Backend')]
        [ValidateNotNull()]
        [uri]$BackendUri,
        [Parameter(Mandatory, ParameterSetName = 'Backend')]
        [ValidateNotNullOrEmpty()]
        [string]$BackendApiKey,
        [Parameter(Mandatory, ParameterSetName = 'Backend')]
        [guid]$TargetTenantId,
        [Parameter(ParameterSetName = 'Direct')][ValidateNotNullOrEmpty()][string]$Environment = 'Global',
        [Parameter(ParameterSetName = 'Direct')][ValidateRange(1, 600)][double]$ClientTimeout = 100,
        [ValidateNotNullOrEmpty()][string]$WindowsManagementServicePath,
        [ValidateRange(5, 600)][int]$TimeoutSeconds = 120,
        [switch]$Associate
    )

    $nameRequested=$PSBoundParameters.ContainsKey('DeviceName')
    if ($nameRequested) { Assert-WindowsDeviceLinkDeviceName -DeviceName $DeviceName }
    if ($Associate) {
        # Completion always uses the registered full-Windows runtime. An explicit
        # DLL remains available for identity/lookup, but cannot enable completion.
        $completionSupport = Test-WindowsDeviceLinkSupport
        if (-not $completionSupport.Supported -or $completionSupport.Environment -ne 'Windows' -or
            $completionSupport.ActivationMode -ne 'RegisteredWinRT') {
            throw 'DeviceLink association completion requires full Windows with the registered DeviceLink runtime. No registration or naming change was made.'
        }
    }

    if ($PSCmdlet.ParameterSetName -eq 'Backend') {
        $targetTenant = $TargetTenantId.ToString().ToLowerInvariant()
        if ($nameRequested) {
            $null=Assert-WindowsDeviceLinkBackendNameCapability -BackendUri $BackendUri -BackendApiKey $BackendApiKey -TargetTenantId $TargetTenantId -TimeoutSeconds $TimeoutSeconds
        }
        $statusParameters = @{
            BackendUri = $BackendUri
            BackendApiKey = $BackendApiKey
            TimeoutSeconds = $TimeoutSeconds
        }
        if ($PSBoundParameters.ContainsKey('WindowsManagementServicePath')) {
            $statusParameters.WindowsManagementServicePath = $WindowsManagementServicePath
        }

        $beforeStatus = Get-WindowsDeviceLinkBackendStatus @statusParameters
        $beforeHealth = $beforeStatus | Test-WindowsDeviceLinkHealth

        if ($beforeStatus.AssociationPresent -and
            -not [string]::IsNullOrWhiteSpace([string]$beforeStatus.TenantId) -and
            ([string]$beforeStatus.TenantId).Trim().ToLowerInvariant() -ne $targetTenant) {

            return [pscustomobject]@{
                PSTypeName='Windows.DeviceLink.InitializationResult'
                Action='Blocked'
                Changed=$false
                AssociationRequested=[bool]$Associate
                AssociationResult=$null
                AssociationDetails=$null
                BeforeState='AssociationInDifferentTenant'
                AfterState='AssociationInDifferentTenant'
                Severity='Warning'
                Message="Initialization was blocked because the Device Association exists in another tenant. Use an explicit tenant-move workflow before targeting tenant '$targetTenant'."
                SerialNumber=$beforeStatus.SerialNumber
                LinkId=$beforeStatus.LinkId
                AssociationId=$beforeStatus.AssociationId
                AssociationState=$beforeStatus.AssociationState
                FirmwareVariables=$beforeStatus.FirmwareVariablesPresent
                RegistrationResult=$null
                BeforeStatus=$beforeStatus
                AfterStatus=$beforeStatus
            }
        }

        $action = Resolve-WindowsDeviceLinkInitializationAction -HealthState $beforeHealth.State
        $changed = $false
        $registration = $null
        $completion = $null
        $associationResult = $null
        $afterStatus = $beforeStatus
        $afterHealth = $beforeHealth
        $message = $beforeHealth.Summary

        switch ($action) {
            'None' {
                if ($beforeHealth.State -eq 'Preassociated') {
                    $message = 'The DeviceLink is already preassociated in the requested target tenant. No cloud change was made.'
                }
                else {
                    $message = 'The DeviceLink is already associated in the requested target tenant. No cloud change was made.'
                }
            }
            'Register' {
                $deviceLinkParameters = @{ TimeoutSeconds = $TimeoutSeconds }
                if ($PSBoundParameters.ContainsKey('WindowsManagementServicePath')) {
                    $deviceLinkParameters.WindowsManagementServicePath = $WindowsManagementServicePath
                }
                $deviceLink = Get-WindowsDeviceLink @deviceLinkParameters

                if ($PSCmdlet.ShouldProcess($deviceLink.SerialNumber, "Create the missing DeviceLink pre-association in target tenant $targetTenant through the Azure Function backend")) {
                    $preassociateUri = Resolve-WindowsDeviceLinkBackendEndpoint -BackendUri $BackendUri -Route preassociate
                    $registrationParameters=@{ InputObject=$deviceLink; WebhookUri=$preassociateUri; WebhookApiKey=$BackendApiKey; TenantId=$targetTenant; TimeoutSeconds=$TimeoutSeconds }
                    if ($nameRequested) { $registrationParameters.DeviceName=$DeviceName }
                    $registration = Invoke-WindowsDeviceLinkWebhook @registrationParameters
                    $changed = $true

                    $afterStatus = Get-WindowsDeviceLinkBackendStatus @statusParameters
                    $afterHealth = $afterStatus | Test-WindowsDeviceLinkHealth
                    if ($afterHealth.State -notin @('Preassociated','Associated')) {
                        throw "Function pre-association returned, but verification did not reach Preassociated or Associated. Verified state: $($afterHealth.State)."
                    }
                    if (([string]$afterStatus.TenantId).Trim().ToLowerInvariant() -ne $targetTenant) {
                        throw 'Function pre-association verification returned an unexpected target tenant.'
                    }
                    $message = "DeviceLink pre-association completed through the Azure Function backend and was verified as $($afterHealth.State)."
                }
                else {
                    $message = 'The DeviceLink is locally valid and not associated; Function-backed pre-association would be performed.'
                    if ($Associate) { $associationResult = 'WouldPreassociateAndComplete' }
                }
            }
            default {
                $message = "Initialization was blocked because the current health state is '$($beforeHealth.State)'. $($beforeHealth.RecommendedAction)"
            }
        }

        $nameResult=$null
        if ($nameRequested) {
            if ($registration) {
                # Registration already attempted the name. Never issue another write to recover it here.
                $nameResult=$registration.NameUpdateResult
                if (-not $nameResult) {
                    $nameResult=ConvertTo-WindowsDeviceLinkBackendNameResult -Response $null -TargetTenantId $TargetTenantId -AssociationId ([guid]$afterStatus.AssociationId) -SerialNumber ([string]$afterStatus.SerialNumber) -DeviceName $DeviceName
                }
                if ($nameResult.Success -eq $true -and
                    ([string]$nameResult.AssociationId -ine [string]$afterStatus.AssociationId -or
                     $afterStatus.AssignedDeviceNameKnown -isnot [bool] -or $afterStatus.AssignedDeviceNameKnown -ne $true -or
                     -not [string]::Equals([string]$afterStatus.AssignedDeviceName,$DeviceName,[StringComparison]::Ordinal))) {
                    $nameResult.Success=$false; $nameResult.Status='Unverified'; $nameResult.RetrySafe=$false
                    $nameResult.AssignedDeviceName=$null; $nameResult.AssignedDeviceNameKnown=$false
                    $nameResult.Message='The registration was retained, but its final lookup did not verify the requested name on the same record.'
                }
            }
            elseif ($afterHealth.State -eq 'Preassociated' -and $afterStatus.AssociationId -and [string]$afterStatus.TenantId -ieq $targetTenant) {
                if ($PSCmdlet.ShouldProcess([string]$afterStatus.SerialNumber,"Assign device name '$DeviceName' in target tenant $targetTenant")) {
                    $nameResult=Invoke-WindowsDeviceLinkBackendName -BackendUri $BackendUri -BackendApiKey $BackendApiKey -TargetTenantId $TargetTenantId -AssociationId ([guid]$afterStatus.AssociationId) -SerialNumber ([string]$afterStatus.SerialNumber) -DeviceName $DeviceName -TimeoutSeconds $TimeoutSeconds
                }
                else {
                    $nameResult=[pscustomobject]@{ Success=$false; Changed=$false; Status='Skipped'; RetrySafe=$true; AssignedDeviceName=$null; AssignedDeviceNameKnown=$false; Message='The assigned name was not changed.' }
                }
            }
            else {
                $nameResult=[pscustomobject]@{ Success=$false; Changed=$false; Status='NotAttempted'; RetrySafe=$false; AssignedDeviceName=$null; AssignedDeviceNameKnown=$false; Message='Naming requires a verified pre-associated record; no name mutation was attempted.' }
            }
            $afterStatus=$afterStatus.PSObject.Copy()
            $afterStatus | Add-Member -NotePropertyName AssignedDeviceName -NotePropertyValue $nameResult.AssignedDeviceName -Force
            $afterStatus | Add-Member -NotePropertyName AssignedDeviceNameKnown -NotePropertyValue ([bool]$nameResult.AssignedDeviceNameKnown) -Force
            if ($nameResult.Changed) { $changed=$true }
            $message += ' ' + [string]$nameResult.Message
            if (-not $nameResult.Success) { $message += ' Existing registration state was retained; read cloud state before another mutation or completion.' }
        }
        $allowCompletion=-not $nameRequested -or $nameResult.Success -eq $true

        if ($Associate -and $allowCompletion -and $afterHealth.State -eq 'Preassociated') {
            $target = if ($afterStatus.SerialNumber) { $afterStatus.SerialNumber } else { 'DeviceLink' }
            if ($PSCmdlet.ShouldProcess($target, 'Associate this device with the tenant')) {
                $completeParameters = @{ TimeoutSeconds = $TimeoutSeconds; Confirm = $false }

                $completion = Complete-WindowsDeviceLinkAssociation @completeParameters
                $associationResult = [string]$completion.Result
                if ($completion.Changed) { $changed = $true }

                $afterStatus = Get-WindowsDeviceLinkBackendStatus @statusParameters
                $afterHealth = $afterStatus | Test-WindowsDeviceLinkHealth
                if ($afterHealth.State -ne 'Associated') {
                    throw "DeviceLink association returned, but Function-backed verification did not reach Associated. Verified state: $($afterHealth.State)."
                }
                if (([string]$afterStatus.TenantId).Trim().ToLowerInvariant() -ne $targetTenant) {
                    throw 'Association verification returned an unexpected target tenant.'
                }
                $message = 'DeviceLink association succeeded and the final Function-backed cloud state was verified as Associated.'
            }
            elseif (-not $associationResult) {
                $associationResult = 'WouldComplete'
                $message = 'The DeviceLink is preassociated; association would be performed.'
            }
        }
        elseif ($Associate -and $allowCompletion -and $afterHealth.State -eq 'Associated') {
            $associationResult = 'AlreadyAssociated'
            $message = 'The DeviceLink is already associated in the requested target tenant. No association change was required.'
        }

        $initializationResult=[pscustomobject]@{
            PSTypeName='Windows.DeviceLink.InitializationResult'
            Action=$action
            Changed=$changed
            AssociationRequested=[bool]$Associate
            AssociationResult=$associationResult
            AssociationDetails=$completion
            BeforeState=$beforeHealth.State
            AfterState=$afterHealth.State
            Severity=$afterHealth.Severity
            Message=$message
            SerialNumber=$beforeStatus.SerialNumber
            LinkId=$beforeStatus.LinkId
            AssociationId=$afterStatus.AssociationId
            AssociationState=$afterStatus.AssociationState
            FirmwareVariables=$afterStatus.FirmwareVariablesPresent
            RegistrationResult=$registration
            BeforeStatus=$beforeStatus
            AfterStatus=$afterStatus
        }
        if ($nameRequested) {
            $initializationResult | Add-Member -NotePropertyName NameUpdateResult -NotePropertyValue $nameResult
            $initializationResult | Add-Member -NotePropertyName Success -NotePropertyValue ([bool]($action -ne 'Blocked' -and $nameResult.Success))
        }
        return $initializationResult
    }

    $nameRequested = $PSBoundParameters.ContainsKey('DeviceName')
    $requestedNameTenant = $TenantId
    if ($nameRequested) {
        Assert-WindowsDeviceLinkDeviceName -DeviceName $DeviceName
        if ($Environment -ne 'Global') { throw 'Assigned naming currently supports the Global Microsoft cloud only.' }
    }
    $effectiveAccessToken = $null
    try {
        $effectiveMethod = $Method
        if ($Method -eq 'DeviceCode') {
            if ($Environment -ne 'Global') { throw 'Native DeviceCode initialization currently supports the Global Microsoft cloud only.' }
            $tokenParameters = @{}
            if ($TenantId) { $tokenParameters.TenantId = $TenantId }
            if ($ClientId) { $tokenParameters.ClientId = $ClientId }
            Write-Information -InformationAction Continue -MessageData 'Using native OAuth device-code authentication for DeviceLink initialization.'
            $token = Get-WindowsDeviceLinkDeviceCodeToken @tokenParameters
            $effectiveAccessToken = ConvertTo-SecureString $token.AccessToken -AsPlainText -Force
            $TenantId = $token.TenantId
            $token = $null
            if ($nameRequested -and $requestedNameTenant -and $requestedNameTenant -ine $TenantId) { throw 'Authenticated tenant differs from the requested tenant.' }
            $effectiveMethod = 'AccessToken'
        }

        $commonOnline = @{ Method = $effectiveMethod; Environment = $Environment; ClientTimeout = $ClientTimeout }
        if ($effectiveAccessToken) {
            $commonOnline.TenantId = $TenantId
            $commonOnline.AccessToken = $effectiveAccessToken
        }
        else {
            foreach ($name in @('TenantId','ClientId','AccessToken')) {
                if ($PSBoundParameters.ContainsKey($name)) { $commonOnline[$name] = $PSBoundParameters[$name] }
            }
        }

        $statusParameters = @{ Online = $true; Method = $effectiveMethod; Environment = $Environment; ClientTimeout = $ClientTimeout; TimeoutSeconds = $TimeoutSeconds }
        foreach ($key in $commonOnline.Keys) {
            if ($key -notin @('Method','Environment','ClientTimeout')) { $statusParameters[$key] = $commonOnline[$key] }
        }
        if ($PSBoundParameters.ContainsKey('WindowsManagementServicePath')) { $statusParameters.WindowsManagementServicePath = $WindowsManagementServicePath }

        $beforeStatus = Get-WindowsDeviceLinkStatusCore @statusParameters
        $nameTenantId = $null
        if ($nameRequested -and $effectiveMethod -eq 'Interactive') {
            Assert-WindowsDeviceLinkDelegatedContext
            $effectiveTenant = [string](Get-MgContext).TenantId
            if ($requestedNameTenant -and $requestedNameTenant -ine $effectiveTenant) { throw 'Authenticated tenant differs from the requested tenant.' }
            Assert-WindowsDeviceLinkNameContext -TenantId ([guid]$effectiveTenant) -SdkMode
            $commonOnline.TenantId = $effectiveTenant
            $statusParameters.TenantId = $effectiveTenant
            $nameTenantId = $effectiveTenant
        }
        elseif ($nameRequested -and $effectiveMethod -eq 'AccessToken') {
            $nameTenantId = [string]$commonOnline.TenantId
            $validNameTenant = [guid]::Empty
            if (-not [guid]::TryParse($nameTenantId,[ref]$validNameTenant) -or $validNameTenant -eq [guid]::Empty) { throw 'Naming requires a resolved tenant GUID.' }
        }
        $beforeHealth = $beforeStatus | Test-WindowsDeviceLinkHealth
        $action = Resolve-WindowsDeviceLinkInitializationAction -HealthState $beforeHealth.State
        $changed = $false
        $registration = $null
        $completion = $null
        $associationResult = $null
        $afterStatus = $beforeStatus
        $afterHealth = $beforeHealth
        $message = $beforeHealth.Summary

        switch ($action) {
            'None' {
                if ($beforeHealth.State -eq 'Preassociated') {
                    $message = 'The DeviceLink is already preassociated. No change was made.'
                }
                else {
                    $message = 'The DeviceLink is already associated. No change was made.'
                }
            }
            'Register' {
                $deviceLinkParameters = @{ TimeoutSeconds = $TimeoutSeconds }
                if ($PSBoundParameters.ContainsKey('WindowsManagementServicePath')) { $deviceLinkParameters.WindowsManagementServicePath = $WindowsManagementServicePath }
                $deviceLink = Get-WindowsDeviceLink @deviceLinkParameters

                if ($PSCmdlet.ShouldProcess($deviceLink.SerialNumber, 'Create the missing tenant-side DeviceLink preassociation')) {
                    $registerParameters = @{}
                    foreach ($key in $commonOnline.Keys) { $registerParameters[$key] = $commonOnline[$key] }
                    $registerParameters.InputObject = $deviceLink
                    $registerParameters.Confirm = $false
                    $registration = Register-WindowsDeviceLinkCore @registerParameters
                    $changed = $true
                    $afterStatus = Get-WindowsDeviceLinkStatusCore @statusParameters
                    $afterHealth = $afterStatus | Test-WindowsDeviceLinkHealth
                    if ($afterHealth.State -notin @('Preassociated','Associated')) {
                        throw "DeviceLink registration returned, but verification did not reach Preassociated or Associated. Verified state: $($afterHealth.State)."
                    }
                    $message = "DeviceLink registration completed and was verified as $($afterHealth.State)."
                }
                else {
                    $message = 'The DeviceLink is locally valid and not associated; registration would be performed.'
                }
            }
            default {
                $message = "Initialization was blocked because the current health state is '$($beforeHealth.State)'. $($beforeHealth.RecommendedAction)"
            }
        }

        $nameResult = $null
        if ($nameRequested) {
            if ($afterHealth.State -eq 'Preassociated' -and $afterStatus.AssociationId -and $afterStatus.TenantId) {
                $plainNameToken = $null
                $nameCredential = $null
                try {
                    $nameParameters = @{
                        AssociationId = [guid]$afterStatus.AssociationId
                        TenantId = [guid]$afterStatus.TenantId
                        ExpectedSerialNumber = [string]$afterStatus.SerialNumber
                        DeviceName = $DeviceName
                    }
                    if (-not $nameTenantId -or $nameTenantId -ine [string]$afterStatus.TenantId) { throw 'Verified association tenant differs from the authenticated naming tenant.' }
                    if ($effectiveMethod -eq 'AccessToken') {
                        $nameCredential = New-Object System.Management.Automation.PSCredential('token',$commonOnline.AccessToken)
                        $plainNameToken = $nameCredential.GetNetworkCredential().Password
                        $nameParameters.AccessToken = $plainNameToken
                    } else { $nameParameters.SdkMode = $true }
                    $nameResult = Set-WindowsDeviceLinkAssignedNameWithContext @nameParameters
                }
                catch {
                    $nameResult = [pscustomobject]@{ Success=$false; Changed=$false; Status='Blocked'; RetrySafe=$false; AssignedDeviceName=$null; AssignedDeviceNameKnown=$false; Message=(Protect-WindowsDeviceLinkSensitiveText -Text ([string]$_.Exception.Message) -SensitiveValue @($plainNameToken)) }
                }
                finally { $plainNameToken=$null; $nameCredential=$null; $nameParameters=$null }
                $afterStatus = $afterStatus.PSObject.Copy()
                $afterStatus | Add-Member -NotePropertyName AssignedDeviceName -NotePropertyValue $nameResult.AssignedDeviceName -Force
                $afterStatus | Add-Member -NotePropertyName AssignedDeviceNameKnown -NotePropertyValue ([bool]$nameResult.AssignedDeviceNameKnown) -Force
                if ($nameResult.Changed) { $changed=$true }
            }
            else {
                $nameResult = [pscustomobject]@{ Success=$false; Changed=$false; Status='NotAttempted'; RetrySafe=$false; AssignedDeviceName=$null; AssignedDeviceNameKnown=$false; Message='Naming requires a verified pre-associated record; no name mutation was attempted.' }
            }
            $message += ' ' + $nameResult.Message
            if (-not $nameResult.Success) { $message += ' Existing registration state was retained; do not blindly repeat registration or complete association.' }
        }
        $allowCompletion = -not $nameRequested -or $nameResult.Success -eq $true

        if ($Associate -and $allowCompletion -and $afterHealth.State -eq 'Preassociated') {
            $target = if ($afterStatus.SerialNumber) { $afterStatus.SerialNumber } else { 'DeviceLink' }
            if ($PSCmdlet.ShouldProcess($target, 'Complete the tenant DeviceLink association on this device')) {
                $completeParameters = @{ TimeoutSeconds = $TimeoutSeconds; Confirm = $false }
                $completion = Complete-WindowsDeviceLinkAssociation @completeParameters
                $associationResult = [string]$completion.Result
                if ($completion.Changed) { $changed = $true }

                $afterStatus = Get-WindowsDeviceLinkStatusCore @statusParameters
                $afterHealth = $afterStatus | Test-WindowsDeviceLinkHealth
                if ($afterHealth.State -ne 'Associated') {
                    throw "DeviceLink completion returned, but verification did not reach Associated. Verified state: $($afterHealth.State)."
                }
                $message = 'DeviceLink association succeeded and the final state was verified as Associated.'
            }
            else {
                $associationResult = 'WouldComplete'
                $message = 'The DeviceLink is preassociated; device-side association would be performed.'
            }
        }
        elseif ($Associate -and $allowCompletion -and $afterHealth.State -eq 'Associated') {
            if ($completion) {
                $associationResult = [string]$completion.Result
                $message = 'DeviceLink association succeeded and the final state was verified as Associated.'
            }
            else {
                $associationResult = 'AlreadyAssociated'
                $message = 'The DeviceLink is already associated. No completion change was required.'
            }
        }

        $initializationResult = [pscustomobject]@{
            PSTypeName='Windows.DeviceLink.InitializationResult'
            Action=$action
            Changed=$changed
            AssociationRequested=[bool]$Associate
            AssociationResult=$associationResult
            AssociationDetails=$completion
            BeforeState=$beforeHealth.State
            AfterState=$afterHealth.State
            Severity=$afterHealth.Severity
            Message=$message
            SerialNumber=$beforeStatus.SerialNumber
            LinkId=$beforeStatus.LinkId
            AssociationId=if ($afterStatus.AssociationId) { $afterStatus.AssociationId } elseif ($registration) { $registration.Id } else { $null }
            AssociationState=$afterStatus.AssociationState
            FirmwareVariables=$afterStatus.FirmwareVariablesPresent
            RegistrationResult=$registration
            BeforeStatus=$beforeStatus
            AfterStatus=$afterStatus
        }
        if ($nameRequested) { $initializationResult | Add-Member -NotePropertyName NameUpdateResult -NotePropertyValue $nameResult }
        $initializationResult
    }
    finally {
        $effectiveAccessToken = $null
    }
}

