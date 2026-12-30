function Get-WindowsDeviceLinkExactSerialMatches {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Records,
        [Parameter(Mandatory)][string]$SerialNumber
    )

    @(
        $Records | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.serialNumber) -and
            ([string]$_.serialNumber).Trim() -ieq $SerialNumber.Trim()
        }
    )
}

function Get-WindowsDeviceLinkTenantAssociation {
    param(
        [Parameter(Mandatory)][string]$TenantId,
        [Parameter(Mandatory)][string]$SerialNumber
    )

    $token = $null
    try {
        $token = Get-WindowsDeviceLinkBackendGraphToken -TenantId $TenantId
        if ([string]::IsNullOrWhiteSpace($token)) {
            throw 'Microsoft identity platform returned no access token.'
        }

        $escapedSerial = $SerialNumber.Replace("'","''")
        $filter = [uri]::EscapeDataString("serialNumber eq '$escapedSerial'")
        $filteredUri = "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices?%24filter=$filter"

        $filtered = @(Invoke-WindowsDeviceLinkGraphCollection -Uri $filteredUri -AccessToken $token)
        $matches = @(Get-WindowsDeviceLinkExactSerialMatches -Records $filtered -SerialNumber $SerialNumber)
        $lookupMode = 'ServerFilter'

        [pscustomobject]@{
            TenantId = $TenantId
            LookupMode = $lookupMode
            Matches = $matches
            AccessToken = $token
        }
    }
    catch {
        $token = $null
        throw
    }
}

function Remove-WindowsDeviceLinkBackendAssociation {
    param(
        [Parameter(Mandatory)][string]$AssociationId,
        [Parameter(Mandatory)][string]$AccessToken
    )

    $uri = "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$AssociationId"
    $headers = @{ Authorization = "Bearer $AccessToken" }

    # Intentionally one DELETE only. Do not retry a mutation after an ambiguous transport failure.
    Invoke-RestMethod -Method DELETE -Uri $uri -Headers $headers -ErrorAction Stop | Out-Null
}

function New-WindowsDeviceLinkBackendAssociation {
    param(
        [Parameter(Mandatory)][string]$DeviceLink,
        [Parameter(Mandatory)][string]$AccessToken
    )

    $uri = 'https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/importTenantAssociatedDevice'
    $headers = @{ Authorization = "Bearer $AccessToken" }
    $body = @{ deviceLink = $DeviceLink } | ConvertTo-Json -Compress

    try {
        # Intentionally one POST only. Do not retry a mutation after an ambiguous transport failure.
        Invoke-RestMethod -Method POST -Uri $uri -Headers $headers -ContentType 'application/json' -Body $body -ErrorAction Stop
    }
    finally {
        $body = $null
    }
}


function Test-WindowsDeviceLinkBackendRecordProperty {
    param([Parameter(Mandatory)]$Record, [Parameter(Mandatory)][string]$Name)
    if ($Record -is [System.Collections.IDictionary]) { return (@($Record.Keys) -contains $Name) }
    return ($null -ne $Record.PSObject.Properties[$Name])
}

function Get-WindowsDeviceLinkBackendAssignedNameState {
    param([Parameter(Mandatory)]$Record)
    $known = Test-WindowsDeviceLinkBackendRecordProperty -Record $Record -Name 'displayName'
    if ($known -and $null -ne $Record.displayName -and $Record.displayName -isnot [string]) { $known = $false }
    [pscustomobject]@{
        Known = $known
        Name = if ($known -and $null -ne $Record.displayName) { [string]$Record.displayName } else { $null }
    }
}

function Assert-WindowsDeviceLinkBackendDeviceName {
    param([AllowNull()]$DeviceName)
    # Match the module's literal-name boundary without coercion, trimming or clearing.
    if ($DeviceName -isnot [string] -or
        $DeviceName -notmatch '\A[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\z' -or
        $DeviceName -match '^[0-9]+$') {
        throw 'Specify an individual name of 1-63 ASCII letters, digits or internal hyphens, not all numeric. Name clearing and templates are not supported by this operation.'
    }
}

function Test-WindowsDeviceLinkBackendNameEligibility {
    param(
        [Parameter(Mandatory)]$Record,
        [Parameter(Mandatory)][ValidateSet('preassociated','associated')][string]$ExpectedAssociationState
    )

    if ($Record.associationState -isnot [string] -or $Record.associationState -ine $ExpectedAssociationState) {
        return $false
    }
    # The explicit associated operation changes only the association's displayName.
    # Enrollment does not alter that target. Pre-association keeps its original guard.
    if ($ExpectedAssociationState -eq 'associated') { return $true }
    if (-not (Test-WindowsDeviceLinkBackendRecordProperty -Record $Record -Name 'managedDeviceId')) { return $false }
    $managedId = $Record.managedDeviceId
    return ($null -eq $managedId -or (($managedId -is [string] -or $managedId -is [guid]) -and
        [string]$managedId -in @('',[guid]::Empty.ToString())))
}

function Get-WindowsDeviceLinkBackendNameTarget {
    param(
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][guid]$AssociationId,
        [Parameter(Mandatory)][string]$SerialNumber,
        [Parameter(Mandatory)][string]$AccessToken,
        [Parameter(Mandatory)][ValidateSet('preassociated','associated')][string]$ExpectedAssociationState
    )
    $uri = "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$AssociationId"
    $headers = @{ Authorization = "Bearer $AccessToken" }
    try {
        $record = Invoke-RestMethod -Method GET -Uri $uri -Headers $headers -ErrorAction Stop
        if (-not $record -or $record -is [array] -or
            [string]$record.id -ine $AssociationId.ToString() -or
            [string]::IsNullOrWhiteSpace([string]$record.serialNumber) -or
            [string]$record.serialNumber -ine $SerialNumber -or
            -not (Test-WindowsDeviceLinkBackendNameEligibility -Record $record -ExpectedAssociationState $ExpectedAssociationState)) {
            throw 'The target association identity or eligibility does not match the request.'
        }
        if ((Test-WindowsDeviceLinkBackendRecordProperty -Record $record -Name 'tenantId') -and
            -not [string]::IsNullOrWhiteSpace([string]$record.tenantId) -and
            [string]$record.tenantId -ine $TenantId.ToString()) {
            throw 'The target association tenant does not match the request.'
        }
        $record
    }
    finally { $headers.Clear() }
}

function Set-WindowsDeviceLinkBackendAssignedName {
    [CmdletBinding(DefaultParameterSetName='Set')]
    param(
        [Parameter(Mandatory)][guid]$TenantId,
        [Parameter(Mandatory)][guid]$AssociationId,
        [Parameter(Mandatory)][string]$SerialNumber,
        [Parameter(Mandatory,ParameterSetName='Set')][string]$DeviceName,
        [Parameter(Mandatory,ParameterSetName='Clear')][switch]$Clear,
        [Parameter(ParameterSetName='Clear')][ValidateNotNullOrEmpty()][string]$ExpectedAssignedDeviceName,
        [ValidateSet('preassociated','associated')][string]$ExpectedAssociationState='preassociated'
    )
    if ($Clear) {
        # The Function contract uses a distinct action. Only Graph receives the empty string.
        $DeviceName = ''
    }
    else { Assert-WindowsDeviceLinkBackendDeviceName -DeviceName $DeviceName }
    if ($TenantId -eq [guid]::Empty -or $AssociationId -eq [guid]::Empty -or [string]::IsNullOrWhiteSpace($SerialNumber)) {
        throw 'An explicit tenant, association and serial number are required for assigned naming.'
    }
    # Resolve authorization again for every call, including calls after registration/Move.
    $null = Get-WindowsDeviceLinkBackendTenant -TenantId $TenantId.ToString()
    $result = [ordered]@{
        success = $false
        changed = $false
        status = 'Blocked'
        retrySafe = $false
        tenantId = $TenantId.ToString()
        associationId = $AssociationId.ToString()
        associationState = $null
        canUpdateAssociatedName = $false
        serialNumber = $SerialNumber
        requestedDeviceName = $DeviceName
        previousAssignedDeviceName = $null
        assignedDeviceName = $null
        assignedDeviceNameKnown = $false
        message = $null
    }
    if ($Clear) { $result.nameAction='Clear' }
    $token = $null
    $headers = $null
    $read = $null
    $patchBody = $null
    try {
        try {
            $token = Get-WindowsDeviceLinkBackendGraphToken -TenantId $TenantId.ToString()
            if ([string]::IsNullOrWhiteSpace($token)) { throw 'No token was returned.' }
            $read = @{ TenantId=$TenantId; AssociationId=$AssociationId; SerialNumber=$SerialNumber; AccessToken=$token; ExpectedAssociationState=$ExpectedAssociationState }
        }
        catch {
            $result.message = 'The target association identity or eligibility could not be verified. No name PATCH was sent.'
            return [pscustomobject]$result
        }
        # Recheck the same identity, state and (for Clear) exact original name before writing.
        for ($readIndex = 0; $readIndex -lt 2; $readIndex++) {
            try { $before = Get-WindowsDeviceLinkBackendNameTarget @read }
            catch {
                $result.message = 'The target association changed or could not be verified. No name PATCH was sent.'
                return [pscustomobject]$result
            }
            $state = Get-WindowsDeviceLinkBackendAssignedNameState -Record $before
            $result.previousAssignedDeviceName = $state.Name
            $result.assignedDeviceName = $state.Name
            $result.assignedDeviceNameKnown = $state.Known
            # A present null and a present empty string both mean no individual assignment.
            if ($state.Known -and [string]::Equals([string]$state.Name,$DeviceName,[StringComparison]::Ordinal)) {
                $result.associationState=$before.associationState.ToLowerInvariant()
                $result.canUpdateAssociatedName=$result.associationState -eq 'associated'
                $result.success=$true; $result.status='Verified'; $result.retrySafe=$true
                $result.message = if ($Clear) { 'No individual name is assigned. No change was made.' } else { 'The requested assigned name already matches. No change was made.' }
                return [pscustomobject]$result
            }
            if ($Clear) {
                if (-not $state.Known -or [string]::IsNullOrWhiteSpace($state.Name) -or
                    ($ExpectedAssignedDeviceName -and -not [string]::Equals($state.Name,$ExpectedAssignedDeviceName,[StringComparison]::Ordinal))) {
                    $result.message='The current assigned name is unknown or has changed. Refresh cloud state before clearing it. No PATCH was sent.'
                    return [pscustomobject]$result
                }
                $ExpectedAssignedDeviceName=$state.Name
            }
        }
        $uri = "https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices/$AssociationId"
        $headers = @{ Authorization = "Bearer $token" }
        $patchBody = @{ displayName=$DeviceName } | ConvertTo-Json -Compress
        try {
            # Never repeat a PATCH after a transport or service error.
            Invoke-RestMethod -Method PATCH -Uri $uri -Headers $headers -ContentType 'application/json' -Body $patchBody -ErrorAction Stop | Out-Null
        }
        catch {
            $result.status='Unverified'; $result.assignedDeviceName=$null; $result.assignedDeviceNameKnown=$false
            $result.message='The assigned-name PATCH did not produce a verified outcome. Read the association before another mutation.'
            return [pscustomobject]$result
        }
        try { $after = Get-WindowsDeviceLinkBackendNameTarget @read }
        catch {
            $result.status='Unverified'; $result.assignedDeviceName=$null; $result.assignedDeviceNameKnown=$false
            $result.message='PATCH returned, but post-write association verification failed. Read the association before another mutation.'
            return [pscustomobject]$result
        }
        $state = Get-WindowsDeviceLinkBackendAssignedNameState -Record $after
        $result.assignedDeviceName=$state.Name; $result.assignedDeviceNameKnown=$state.Known
        if (-not $state.Known -or -not [string]::Equals([string]$state.Name,$DeviceName,[StringComparison]::Ordinal)) {
            $result.status='Unverified'
            $result.message='PATCH returned, but the exact requested name could not be verified. Do not blindly retry.'
            return [pscustomobject]$result
        }
        $result.associationState=$after.associationState.ToLowerInvariant()
        $result.canUpdateAssociatedName=$result.associationState -eq 'associated'
        $result.success=$true; $result.changed=$true; $result.status='Verified'; $result.retrySafe=$true
        $result.message = if ($Clear) {
            'The individual name was cleared and verified in Microsoft Graph. No device rename was requested.'
        } else {
            'Assigned device name was updated and verified in Microsoft Graph. OOBE behavior has not been verified by this operation.'
        }
        [pscustomobject]$result
    }
    finally {
        if ($headers) { $headers.Clear() }
        if ($read) { $read.AccessToken=$null }
        $token=$null; $patchBody=$null
    }
}

function Add-WindowsDeviceLinkBackendNameOutcome {
    param(
        [Parameter(Mandatory)][hashtable]$Response,
        [Parameter(Mandatory)][string]$TenantId,
        [Parameter(Mandatory)][string]$AssociationId,
        [Parameter(Mandatory)][string]$SerialNumber,
        [Parameter(Mandatory)][string]$DeviceName
    )
    try {
        $nameResult = Set-WindowsDeviceLinkBackendAssignedName -TenantId $TenantId -AssociationId $AssociationId -SerialNumber $SerialNumber -DeviceName $DeviceName
    }
    catch {
        # The verified lifecycle outcome is retained even if naming cannot start.
        $nameResult = [pscustomobject]@{
            success=$false; changed=$false; status='Unverified'; retrySafe=$false
            tenantId=$TenantId; associationId=$AssociationId; serialNumber=$SerialNumber
            requestedDeviceName=$DeviceName; previousAssignedDeviceName=$null
            assignedDeviceName=$null; assignedDeviceNameKnown=$false
            message='The association was verified, but the assigned name could not be verified. Read its state before another mutation.'
        }
    }
    $Response.associationSucceeded=$true
    $Response.nameUpdateSucceeded=[bool]$nameResult.success
    $Response.nameUpdateResult=$nameResult
    $Response.success=[bool]$nameResult.success
    $Response.requestedDeviceName=$DeviceName
    $Response.assignedDeviceName=$nameResult.assignedDeviceName
    $Response.assignedDeviceNameKnown=[bool]$nameResult.assignedDeviceNameKnown
    $Response.changed=([bool]$Response.changed -or [bool]$nameResult.changed)
    $Response.retrySafe=$false
    $Response.message=$nameResult.message
    $Response
}
