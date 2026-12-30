# Optional part of the one Interactive GET recovery attempt. Never return an
# MSAL result, a raw broker error or any account details to the pipeline.
function Invoke-WindowsDeviceLinkWamRefresh {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)][hashtable]$Identity
    )

    $scope = 'DeviceManagementServiceConfig.ReadWrite.All'
    if ($Context.WamEnabled -ne $true -or $Identity.Environment -ne 'Global' -or
        $Identity.ClientId -ne '14d82eec-204b-4c2f-b7e8-296a70dab67e' -or
        @($Context.Scopes) -notcontains $scope -or @($Context.Scopes) -notcontains 'User.Read') {
        return 'Unavailable'
    }

    # Guest and incomplete identities stay on the standard SDK path. Only use
    # a canonical home-tenant ID for the authority, never a URL from a response.
    $tenantId = [guid]::Empty
    $objectId = [guid]::Empty
    $parts = ([string]$Identity.HomeAccountId).Split('.')
    if ($parts.Count -ne 2 -or $parts[1] -ine $Identity.TenantId -or
        -not [guid]::TryParseExact($parts[1], 'D', [ref]$tenantId) -or $tenantId -eq [guid]::Empty -or
        -not [guid]::TryParseExact($parts[0], 'D', [ref]$objectId) -or $objectId -eq [guid]::Empty) {
        return 'Unavailable'
    }

    $target = $tenantId.ToString('D')
    $cancel = $null
    try {
        # An absolute request can leave the SDK in a temporary environment
        # without an authority. Verify the Graph host and leave SDK state intact.
        $cloud = [Microsoft.Graph.PowerShell.Authentication.GraphSession]::Instance.Environment
        $authority = ([string]$cloud.AzureADEndpoint).TrimEnd('/')
        $temporary = $cloud.Name -eq 'MSGraphInvokeGraphRequest' -and [string]::IsNullOrWhiteSpace($authority)
        if (([string]$cloud.GraphEndpoint).TrimEnd('/') -ine 'https://graph.microsoft.com' -or
            ($authority -ine 'https://login.microsoftonline.com' -and -not $temporary)) {
            return 'Mismatch'
        }

        # This GET has no retry hook. It uses only an already-granted permission.
        $me = Invoke-MgGraphRequest -Method GET -Uri 'v1.0/me?$select=id,userPrincipalName' -OutputType PSObject -ErrorAction Stop
        if ([string]$me.id -ine $objectId.ToString('D') -or [string]$me.userPrincipalName -ine $Identity.Account -or
            -not (Test-WindowsDeviceLinkLookupIdentity -Expected $Identity -Context (Get-MgContext -ErrorAction Stop))) {
            return 'Mismatch'
        }

        # Load the adapter lazily against the SDK's own MSAL assembly. No extra
        # dependency is loaded on module import, on normal reads or in WinPE.
        if (-not ('WindowsDeviceLink.Wam.LookupAccount' -as [type])) {
            $msal = [Microsoft.Identity.Client.IAccount].Assembly.Location
            if (-not $msal) { return 'Unavailable' }
            Add-Type -Path (Join-Path $PSScriptRoot 'WamLookupAccount.cs') -ReferencedAssemblies $msal -ErrorAction Stop
        }
        $account = [WindowsDeviceLink.Wam.LookupAccount]::new($Identity.Account, $objectId.ToString('D'), $target)
        $builder = [Microsoft.Identity.Client.PublicClientApplicationBuilder]::Create($Identity.ClientId)
        $builder = $builder.WithAuthority(('https://login.microsoftonline.com/' + $target), $true)
        $builder = $builder.WithClientCapabilities([string[]]@('CP1'))
        $builder = $builder.WithParentActivityOrWindow([WindowsDeviceLink.Wam.LookupAccount]::Parent())
        $options = [Microsoft.Identity.Client.BrokerOptions]::new([Microsoft.Identity.Client.BrokerOptions+OperatingSystems]::Windows)
        $app = [Microsoft.Identity.Client.Broker.BrokerExtension]::WithBroker($builder, $options).Build()

        $cancel = [System.Threading.CancellationTokenSource]::new()
        $cancel.CancelAfter(90000)
        $request = $app.AcquireTokenSilent([string[]]@($scope), $account).WithForceRefresh($true)
        $result = $request.ExecuteAsync($cancel.Token).GetAwaiter().GetResult()
        if (-not $result -or $result.TenantId -ine $target -or
            $result.Account.HomeAccountId.Identifier -ine $Identity.HomeAccountId) {
            return 'Mismatch'
        }
        if ($result.AuthenticationResultMetadata.TokenSource -ne 'Broker') { return 'Unavailable' }
        return 'Refreshed'
    }
    catch {
        # An older SDK or a broker requiring interaction can still use the
        # existing single Interactive reconnect. Never broaden permissions.
        return 'Unavailable'
    }
    finally {
        $result = $null
        $request = $null
        $app = $null
        if ($cancel) { $cancel.Dispose() }
    }
}
