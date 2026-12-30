function Invoke-WindowsDeviceLinkGraphAssignedNamePatch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][AllowEmptyString()][ValidateNotNull()][object]$DeviceName,
        [switch]$ClearAssignment,
        [AllowNull()][string]$AccessToken,
        [switch]$SdkMode,
        [scriptblock]$RequestScript
    )
    Assert-WindowsDeviceLinkDeviceName -DeviceName $DeviceName -ClearAssignment:$ClearAssignment
    $body = @{ displayName = $DeviceName } | ConvertTo-Json -Compress
    try {
        # One logical mutation. Do not use the GET retry helper for writes.
        if ($RequestScript) {
            & $RequestScript $Uri $body ([bool]$SdkMode) $AccessToken | Out-Null
        }
        elseif ($SdkMode) {
            Invoke-MgGraphRequest -Method PATCH -Uri $Uri -Body $body -ContentType 'application/json' -ErrorAction Stop | Out-Null
        }
        else {
            if ([string]::IsNullOrWhiteSpace($AccessToken)) { throw 'A native Graph PATCH requires an access token.' }
            Invoke-RestMethod -Method PATCH -Uri $Uri -Headers @{Authorization="Bearer $AccessToken"} -Body $body -ContentType 'application/json' -ErrorAction Stop | Out-Null
        }
    }
    catch {
        $statusCode = $null
        try { if ($_.Exception.Response -and $_.Exception.Response.StatusCode) { $statusCode = [int]$_.Exception.Response.StatusCode } } catch {}
        if ($null -eq $statusCode -and $_.Exception.Message -match '(?<!\d)(400|401|403|404|409|429|500|502|503|504)(?!\d)') {
            $statusCode = [int]$Matches[1]
        }
        # Do not expose raw upstream error bodies, request headers or credentials.
        $detail = if ($statusCode) { "HTTP $statusCode" } else { 'no confirmed successful response' }
        throw "[WDL-NAME-PATCH-FAILED] Assigned device name PATCH failed ($detail). Read the current association before attempting another write. No automatic registration, removal or firmware reset was requested."
    }
}
