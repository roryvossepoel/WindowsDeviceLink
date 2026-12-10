function Assert-WindowsDeviceLinkBackendLookupResponse {
    [CmdletBinding()]
    param(
        [AllowNull()]$Response,
        [Parameter(Mandatory)][string]$SerialNumber,
        [AllowNull()]$Catalog
    )

    $incomplete = '[WDL-BACKEND-LOOKUP-INCOMPLETE] The Function lookup did not prove a complete, consistent read across the tenant catalog.'
    if ($null -eq $Response -or $Response.success -isnot [bool] -or $Response.success -ne $true) { throw $incomplete }
    foreach ($field in @('serialNumber','searchedTenantCount','successfulTenantCount','failedTenantCount','matchCount','tenants','matches','tenantErrors')) {
        if (-not (Test-WindowsDeviceLinkGraphRecordProperty -Record $Response -Name $field)) { throw $incomplete }
    }
    foreach ($field in @('searchedTenantCount','successfulTenantCount','failedTenantCount','matchCount')) {
        $value = $Response.$field
        if (($value -isnot [int] -and $value -isnot [long]) -or $value -lt 0) { throw $incomplete }
    }
    foreach ($field in @('tenants','matches','tenantErrors')) {
        if ($Response.$field -isnot [System.Collections.IList]) { throw $incomplete }
    }
    if ($Response.serialNumber -isnot [string] -or $Response.serialNumber.Trim() -ine $SerialNumber.Trim()) {
        throw '[WDL-BACKEND-LOOKUP-IDENTITY] The Function lookup returned a different serial number.'
    }

    $tenantRows = @($Response.tenants)
    $records = @($Response.matches)
    # Keep the complete-lookup criteria used by tenant assignment: every searched
    # tenant succeeded, no error rows remain, and all counts agree with the payload.
    if ($tenantRows.Count -eq 0 -or $Response.failedTenantCount -ne 0 -or
        $Response.successfulTenantCount -ne $tenantRows.Count -or
        $Response.searchedTenantCount -ne $tenantRows.Count -or
        @($Response.tenantErrors).Count -ne 0 -or $Response.matchCount -ne $records.Count) {
        throw $incomplete
    }
    if ($records.Count -gt 1) {
        throw '[WDL-BACKEND-ASSOCIATION-AMBIGUOUS] The Function lookup returned multiple associations.'
    }

    $tenantIds = @{}
    foreach ($row in $tenantRows) {
        $id = [guid]::Empty
        if ($null -eq $row -or $row.success -isnot [bool] -or $row.success -ne $true -or
            -not [guid]::TryParse([string]$row.tenantId,[ref]$id) -or $id -eq [guid]::Empty -or
            ($row.matchCount -isnot [int] -and $row.matchCount -isnot [long]) -or $row.matchCount -lt 0) {
            throw $incomplete
        }
        $key = $id.ToString().ToLowerInvariant()
        if ($tenantIds.ContainsKey($key)) { throw $incomplete }
        $tenantIds[$key] = $row.matchCount
    }
    if ($null -ne $Catalog) {
        $catalogIds = @($Catalog.tenants | ForEach-Object { ([guid][string]$_.tenantId).ToString().ToLowerInvariant() } | Sort-Object)
        $lookupIds = @($tenantIds.Keys | Sort-Object)
        if ($catalogIds.Count -ne $lookupIds.Count -or @(Compare-Object $catalogIds $lookupIds).Count -ne 0) {
            throw '[WDL-BACKEND-CATALOG-MISMATCH] The Function lookup tenant set differs from the authenticated tenant catalog.'
        }
    }

    $actualMatchCounts = @{}
    foreach ($record in $records) {
        $tenantId = [guid]::Empty
        $associationId = [guid]::Empty
        if ($null -eq $record -or
            -not [guid]::TryParse([string]$record.tenantId,[ref]$tenantId) -or
            -not $tenantIds.ContainsKey($tenantId.ToString().ToLowerInvariant()) -or
            -not [guid]::TryParse([string]$record.associationId,[ref]$associationId) -or $associationId -eq [guid]::Empty -or
            $record.serialNumber -isnot [string] -or $record.serialNumber.Trim() -ine $SerialNumber.Trim() -or
            [string]$record.associationState -notin @('preassociated','associated')) {
            throw '[WDL-BACKEND-LOOKUP-IDENTITY] The Function lookup returned an invalid association identity or state.'
        }
        $key = $tenantId.ToString().ToLowerInvariant()
        $actualMatchCounts[$key] = 1
    }
    foreach ($key in $tenantIds.Keys) {
        $count = if ($actualMatchCounts.ContainsKey($key)) { $actualMatchCounts[$key] } else { 0 }
        if ($tenantIds[$key] -ne $count) { throw $incomplete }
    }
}
