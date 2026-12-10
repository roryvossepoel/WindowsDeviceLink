function Register-WindowsDeviceLinkCore {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [PSTypeName('Windows.DeviceLink.Information')]
        [psobject]$InputObject,
        [ValidateSet(
            'DeviceCode',
            'Interactive',
            'AccessToken',
            'Webhook'
        )]
        [string]$Method,
        [ValidateNotNullOrEmpty()][string]$DeviceName,
        [ValidateNotNullOrEmpty()]
        [string]$TenantId,
        [ValidateNotNullOrEmpty()]
        [string]$ClientId,
        [securestring]$AccessToken,
        [uri]$WebhookUri,
        [ValidateNotNullOrEmpty()]
        [string]$WebhookApiKey,
        [ValidateNotNullOrEmpty()]
        [string]$Environment = 'Global',
        [ValidateRange(1, 600)]
        [double]$ClientTimeout = 100
    )

    process {
        $nameRequested = $PSBoundParameters.ContainsKey('DeviceName')
        $requestedTenant = $TenantId
        if ($nameRequested) {
            Assert-WindowsDeviceLinkDeviceName -DeviceName $DeviceName
            if ($Environment -ne 'Global') { throw 'Assigned naming currently supports the Global Microsoft cloud only.' }
        }
        if ($Method) {
            $allowedByMethod = @{
                DeviceCode = @('TenantId','ClientId')
                Interactive = @('TenantId','ClientId')

                AccessToken = @('TenantId','AccessToken')

                Webhook = @('WebhookUri','WebhookApiKey','TenantId')
            }

            $methodSpecificParameters = @(
                'TenantId','ClientId','AccessToken','WebhookUri','WebhookApiKey'
            )
            $invalidParameters = $methodSpecificParameters | Where-Object {
                $PSBoundParameters.ContainsKey($_) -and $_ -notin $allowedByMethod[$Method]
            }
            if ($invalidParameters) {
                throw "The following parameters are not valid with -Method $Method`: $($invalidParameters -join ', ')."
            }

            switch ($Method) {
                'AccessToken' {
                    if (-not $PSBoundParameters.ContainsKey('AccessToken')) { throw '-AccessToken is required for -Method AccessToken.' }
                }

                'Webhook' {
                    if (-not $WebhookUri) { throw '-WebhookUri is required for -Method Webhook.' }
                    if (-not $PSBoundParameters.ContainsKey('WebhookApiKey')) {
                        Write-Warning 'No -WebhookApiKey was supplied. A webhook API key is strongly recommended unless equivalent protection is implemented at the webhook endpoint.'
                    }
                }
            }
        }

        if ($Method -eq 'Webhook') {
            $webhookParameters = @{ InputObject = $InputObject; WebhookUri = $WebhookUri }
            if ($PSBoundParameters.ContainsKey('WebhookApiKey')) { $webhookParameters.WebhookApiKey = $WebhookApiKey }
            if ($TenantId) { $webhookParameters.TenantId = $TenantId }
            $webhookAction = 'Create the tenant-side preassociation through the API'
            if ($nameRequested) {
                $nameContext = Resolve-WindowsDeviceLinkWebhookNameContext -WebhookUri $WebhookUri -WebhookApiKey $WebhookApiKey -TenantId $TenantId
                $webhookParameters.TenantId = $nameContext.TenantId
                $webhookParameters.DeviceName = $DeviceName
                $webhookAction += " in tenant $($nameContext.TenantId) and assign device name '$DeviceName'"
            }
            if ($PSCmdlet.ShouldProcess($InputObject.SerialNumber, $webhookAction)) {
                return Invoke-WindowsDeviceLinkWebhook @webhookParameters
            }
            return
        }

        if ($Method -in @('DeviceCode','AccessToken')) {
            if ($Environment -ne 'Global') {
                throw 'Native registration currently supports the Global Microsoft cloud only.'
            }

            $plainToken = $null
            try {
                switch ($Method) {
                    'DeviceCode' {
                        $tokenParameters = @{}
                        if ($TenantId) { $tokenParameters.TenantId = $TenantId }
                        if ($ClientId) { $tokenParameters.ClientId = $ClientId }
                        Write-Information -InformationAction Continue -MessageData 'Using native OAuth device-code authentication for Device Association registration.'
                        $token = Get-WindowsDeviceLinkDeviceCodeToken @tokenParameters
                        $plainToken = $token.AccessToken
                        $TenantId = $token.TenantId
                    }

                    'AccessToken' {
                        $credential = New-Object System.Management.Automation.PSCredential('token', $AccessToken)
                        $plainToken = $credential.GetNetworkCredential().Password
                        $credential = $null
                    }
                }

                $tokenTenant = Resolve-WindowsDeviceLinkAccessTokenTenantId -AccessToken $plainToken
                if ($tokenTenant) {
                    if ($TenantId -and $TenantId -ine $tokenTenant) { throw 'Authenticated tenant differs from the requested tenant.' }
                    $TenantId = $tokenTenant
                }
                if ($requestedTenant -and $requestedTenant -ine $TenantId) { throw 'Authenticated tenant differs from the requested tenant.' }

                $action = "Create the Intune DeviceLink pre-association in tenant $TenantId"
                if ($nameRequested) {
                    Assert-WindowsDeviceLinkNameContext -TenantId ([guid]$TenantId) -AccessToken $plainToken
                    $action += " and assign device name '$DeviceName'"
                }
                if ($PSCmdlet.ShouldProcess($InputObject.SerialNumber, $action)) {
                    $registration = Invoke-WindowsDeviceLinkGraphRegistration -InputObject $InputObject -AccessToken $plainToken -TenantId $TenantId
                    if ($nameRequested) { return Invoke-WindowsDeviceLinkNameAfterRegistration -Registration $registration -DeviceName $DeviceName -AccessToken $plainToken }
                    return $registration
                }
                return
            }
            finally {
                $plainToken = $null
            }
        }

        if ($Method) {
            $connectParams = @{ Environment = $Environment; ClientTimeout = $ClientTimeout }
            switch ($Method) {
                'Interactive' {
                    if ($TenantId) { $connectParams.TenantId = $TenantId }
                    if ($ClientId) { $connectParams.ClientId = $ClientId }
                }

            }
            Connect-WindowsDeviceLink @connectParams | Out-Null
        }

        if (-not (Get-Command Invoke-MgGraphRequest -ErrorAction SilentlyContinue)) {
            throw 'Microsoft.Graph.Authentication is required for this registration mode. Use -Method DeviceCode or run Connect-WindowsDeviceLink first.'
        }

        $context = Get-MgContext
        if (-not $context) {
            throw 'No Microsoft Graph session exists. Supply -Method or run Connect-WindowsDeviceLink first.'
        }

        Assert-WindowsDeviceLinkDelegatedContext
        if ($requestedTenant -and $requestedTenant -ine [string]$context.TenantId) {
            throw 'Authenticated tenant differs from the requested tenant.'
        }

        $uri = 'https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/importTenantAssociatedDevice'
        $body = @{ deviceLink = $InputObject.DeviceLink } | ConvertTo-Json -Compress

        $action = "Create the Intune DeviceLink pre-association in tenant $($context.TenantId)"
        if ($nameRequested) {
            Assert-WindowsDeviceLinkNameContext -TenantId ([guid]$context.TenantId) -SdkMode
            $action += " and assign device name '$DeviceName'"
        }
        if ($PSCmdlet.ShouldProcess($InputObject.SerialNumber, $action)) {
            try {
                $response = Invoke-MgGraphRequest -Method POST -Uri $uri -Body $body -ContentType 'application/json' -OutputType PSObject -ErrorAction Stop
            }
            catch {
                $statusCode = $null
                try {
                    if ($_.Exception.Response -and $_.Exception.Response.StatusCode) { $statusCode = [int]$_.Exception.Response.StatusCode }
                }
                catch { $statusCode = $null }

                if ($statusCode -eq 409 -or $_.Exception.Message -match '409\s+Conflict') {
                    throw "A DeviceLink pre-association already exists or conflicts with this device (HTTP 409). Serial number: $($InputObject.SerialNumber). Remove the existing association in Intune before registering the device again."
                }
                throw
            }

            $result = ConvertTo-WindowsDeviceLinkAssociationResult `
                -Record $response `
                -TenantId $context.TenantId `
                -ResultType Registration `
                -ExpectedSerialNumber ([string]$InputObject.SerialNumber)

            Write-Information -InformationAction Continue -MessageData ("DeviceLink registration succeeded. Serial number: {0}; Association state: {1}; Association ID: {2}" -f $result.SerialNumber, $result.AssociationState, $result.Id)
            if ($nameRequested) { return Invoke-WindowsDeviceLinkNameAfterRegistration -Registration $result -DeviceName $DeviceName -SdkMode }
            $result
        }
    }
}

