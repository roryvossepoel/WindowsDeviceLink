#requires -Version 7.0
<#
.SYNOPSIS
Checks a WindowsDeviceLink Function App without writing device or association data.
.DESCRIPTION
Use the HTTPS /api/devicelink base URL from your deployment. Verify the hostname
belongs to your app before supplying its API key. Both routes must reject anonymous
requests. The lookup uses a new synthetic serial and checks every configured tenant.
ExpectedTenantId requires a catalog entry and does not limit the search.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BackendUri,
    [Parameter(Mandatory)][securestring]$ApiKey,
    [guid]$ExpectedTenantId
)

$ErrorActionPreference = 'Stop'
if ($BackendUri -notmatch '\Ahttps://[a-z0-9-]+(?:\.[a-z0-9-]+-\d{2})?\.azurewebsites\.net/api/devicelink/?\z') {
    throw 'Supply the Azure Function App HTTPS base URL ending in /api/devicelink.'
}
if ($ApiKey.Length -eq 0) { throw 'Supply the Function API key.' }

function Get-ProbeResponse {
    param([string]$Route, [string]$Query = '')

    $request = @{
        Uri = "$($BackendUri.TrimEnd('/'))/$Route$Query"
        Method = 'GET'
        MaximumRedirection = 0
        SkipHttpErrorCheck = $true
        TimeoutSec = 120
        Verbose = $false
        Debug = $false
    }

    # Never include response bodies, endpoint details or credentials in diagnostics.
    foreach ($status in 401, 200) {
        try {
            if ($status -eq 200) {
                $request.Headers = @{ 'X-WindowsDeviceLink-Key' = [Net.NetworkCredential]::new('', $ApiKey).Password }
            }
            $response = Invoke-WebRequest @request
            $body = ConvertFrom-Json -InputObject $response.Content -AsHashtable -NoEnumerate
        }
        catch { throw "GET /$Route failed or returned invalid JSON. Verify the deployment and network access." }
        finally { $request.Remove('Headers') }

        if ($response.StatusCode -ne $status) {
            throw "GET /$Route expected HTTP $status and received HTTP $([int]$response.StatusCode)."
        }
        if ($body -isnot [hashtable] -or $body.success -isnot [bool] -or
            $body.success -ne ($status -eq 200) -or ($status -eq 401 -and $body.error -cne 'Unauthorized')) {
            throw "GET /$Route returned an unexpected response."
        }
    }
    $body
}

function Test-Count {
    param($Value, [long]$Expected)
    ($Value -is [int] -or $Value -is [long]) -and $Value -eq $Expected
}

$catalog = Get-ProbeResponse -Route tenants
if ($catalog.apiVersion -isnot [string] -or $catalog.apiVersion -cne '1.0' -or
    $catalog.tenants -isnot [array] -or $catalog.tenants.Count -lt 1 -or
    -not (Test-Count $catalog.tenantCount $catalog.tenants.Count) -or
    $catalog.capabilities -isnot [array] -or 'MultitenantLookup' -notin $catalog.capabilities) {
    throw 'The tenant catalog is missing, incompatible or inconsistent.'
}

$tenantIds = [Collections.Generic.HashSet[guid]]::new()
foreach ($tenant in $catalog.tenants) {
    $id = [guid]::Empty
    if ($tenant.tenantId -isnot [string] -or $tenant.name -isnot [string] -or
        -not [guid]::TryParse($tenant.tenantId, [ref]$id) -or $id -eq [guid]::Empty -or
        [string]::IsNullOrWhiteSpace($tenant.name) -or -not $tenantIds.Add($id)) {
        throw 'The tenant catalog contains a duplicate or invalid tenant.'
    }
}
if ($PSBoundParameters.ContainsKey('ExpectedTenantId') -and -not $tenantIds.Contains($ExpectedTenantId)) {
    throw 'The expected tenant is missing from the catalog.'
}

# The lookup handler can return HTTP 200 even when one or more Graph calls failed.
$serial = 'WDL-CHECK-' + [guid]::NewGuid().ToString('N')
$lookup = Get-ProbeResponse -Route lookup -Query "?serialNumber=$serial"
if ($lookup.serialNumber -isnot [string] -or $lookup.serialNumber -cne $serial -or
    $lookup.tenants -isnot [array] -or $lookup.tenants.Count -ne $catalog.tenantCount -or
    -not (Test-Count $lookup.searchedTenantCount $catalog.tenantCount) -or
    -not (Test-Count $lookup.successfulTenantCount $catalog.tenantCount) -or
    -not (Test-Count $lookup.failedTenantCount 0) -or -not (Test-Count $lookup.matchCount 0) -or
    $lookup.tenantErrors -isnot [array] -or $lookup.tenantErrors.Count -ne 0 -or
    $lookup.matches -isnot [array] -or $lookup.matches.Count -ne 0) {
    throw 'The synthetic lookup was incomplete or unexpected. Check Graph access for every configured tenant.'
}
foreach ($row in $lookup.tenants) {
    $id = [guid]::Empty
    if ($row.success -isnot [bool] -or -not $row.success -or -not (Test-Count $row.matchCount 0) -or
        $row.tenantId -isnot [string] -or
        -not [guid]::TryParse($row.tenantId, [ref]$id) -or -not $tenantIds.Remove($id)) {
        throw 'The lookup did not confirm one successful read per configured tenant.'
    }
}

[pscustomobject]@{ Success = $true; TenantCount = $catalog.tenantCount; MatchCount = 0 }
