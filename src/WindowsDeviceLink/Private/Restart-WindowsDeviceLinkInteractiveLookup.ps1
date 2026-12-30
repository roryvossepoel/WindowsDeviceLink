# The SDK can return the same mutable context object on successive calls. Copy
# only the identity fields needed to compare sessions, never tokens or scopes.
function Get-WindowsDeviceLinkLookupIdentity {
    param([AllowNull()]$Context)

    if (-not $Context -or $Context.AuthType -ne 'Delegated' -or
        $Context.ContextScope -ne 'Process' -or $Context.TokenCredentialType -ne 'InteractiveBrowser') {
        return
    }

    $identity = @{}
    foreach ($field in @('Account','TenantId','ClientId','Environment')) {
        $value = [string]$Context.$field
        if ([string]::IsNullOrWhiteSpace($value)) { return }
        $identity[$field] = $value
    }
    # Graph SDK versions differ in the optional identity information exposed.
    if ($Context.HomeAccountId) { $identity.HomeAccountId = [string]$Context.HomeAccountId }
    if ($Context.WamEnabled -eq $true) { $identity.WamEnabled = $true }
    return $identity
}

function Test-WindowsDeviceLinkLookupIdentity {
    param([hashtable]$Expected, [AllowNull()]$Context)

    $actual = Get-WindowsDeviceLinkLookupIdentity -Context $Context
    if (-not $Expected -or -not $actual) { return $false }
    foreach ($field in $Expected.Keys) {
        if ($actual[$field] -ine $Expected[$field]) { return $false }
    }
    return $true
}

function Restart-WindowsDeviceLinkInteractiveLookup {
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Session)

    $failure = 'Microsoft Graph rejected the Intune Device Association lookup after Interactive sign-in (HTTP 401). The association state is unknown.'
    $guidance = 'Check the account, tenant, active PIM role and Intune permissions. If permitted, retry explicitly with -Method DeviceCode or use a configured Backend.'
    if ($Session.Attempted) {
        throw "$failure The lookup was still unauthorized after one Interactive recovery attempt. $guidance"
    }

    # One recovery budget for the entire lookup, including every page.
    $Session.Attempted = $true
    $identity = $Session.Identity
    $context = Get-MgContext -ErrorAction Stop
    if (-not $identity -or -not (Test-WindowsDeviceLinkLookupIdentity -Expected $identity -Context $context)) {
        throw "$failure The original process session could not be verified. No retry was made. $guidance"
    }

    $reuseWamRecord = $false
    $tags = @('WindowsDeviceLinkInteractiveRetry')
    $message = 'Intune returned HTTP 401. Signing in again once for this lookup.'
    if ($identity.WamEnabled) {
        Write-Information -InformationAction Continue -Tags 'WindowsDeviceLinkWamRefresh' -MessageData 'Intune returned HTTP 401. Checking whether the current WAM session can be refreshed.'
        $refresh = Invoke-WindowsDeviceLinkWamRefresh -Context $context -Identity $identity
        switch ($refresh) {
            'Mismatch' { throw "$failure The account, tenant or Graph environment could not be verified. No retry was made. $guidance" }
            'Refreshed' {
                $reuseWamRecord = $true
                $tags += 'WindowsDeviceLinkWamRefreshed'
                $message = 'WAM session refreshed. Reconnecting with the existing sign-in record.'
            }
            'Unavailable' { $message = 'Silent WAM refresh unavailable. Signing in again once for this lookup.' }
        }
    }
    Write-Information -InformationAction Continue -Tags $tags -MessageData "$message Choose the same work account if prompted."
    # Both the broker and GUI event handlers can run while we wait. Never
    # disconnect a different process context or remove accounts from Windows.
    if (-not (Test-WindowsDeviceLinkLookupIdentity -Expected $identity -Context (Get-MgContext -ErrorAction Stop))) {
        throw "$failure The original process session changed. No retry was made. $guidance"
    }
    try {
        # Disconnect-MgGraph deletes the SDK sign-in record even in Process
        # scope. After broker refresh, rebuild the Graph client with that
        # record intact. Only the original fallback requires a fresh sign-in.
        if (-not $reuseWamRecord) {
            Disconnect-MgGraph -ErrorAction Stop | Out-Null
        }
        $connect = $Session.Parameters.Clone()
        $connect.TenantId = $identity.TenantId
        Connect-WindowsDeviceLink @connect -ErrorAction Stop | Out-Null
        $context = Get-MgContext -ErrorAction Stop
    }
    catch {
        $detail = Protect-WindowsDeviceLinkSensitiveText -Text ([string]$_.Exception.Message)
        throw "$failure Interactive reconnection failed. $detail"
    }
    if (-not (Test-WindowsDeviceLinkLookupIdentity -Expected $identity -Context $context)) {
        if ($context -and $context.ContextScope -eq 'Process') {
            try { Disconnect-MgGraph -ErrorAction Stop | Out-Null } catch {}
        }
        throw "$failure The account, tenant, client or environment changed or could not be verified. No retry was made. Sign in with the original account."
    }
}
