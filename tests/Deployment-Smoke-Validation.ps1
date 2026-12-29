#requires -Version 7.0
# Run the actual anonymous and authenticated handlers with local substitutes
# for HTTP, Graph and the Azure Functions output binding.
[CmdletBinding()]
param([string]$FunctionRoot = (Join-Path $PSScriptRoot '../function-app'))

$ErrorActionPreference = 'Stop'
$probe = Join-Path $PSScriptRoot '../infrastructure/function-app/Test-Deployment.ps1'
$base = 'https://wdl-example-abcdef.westeurope-01.azurewebsites.net/api/devicelink'
$marker = 'synthetic-key-do-not-print'
$key = ConvertTo-SecureString $marker -AsPlainText -Force
$configuration = Get-Content (Join-Path $PSScriptRoot '../examples/backend-configuration-shared-app.example.json') -Raw | ConvertFrom-Json -AsHashtable
$profile = $configuration.authenticationProfiles['shared-multitenant-app']
$profile.method = 'ClientSecret'
$profile.credentialSetting = 'WINDOWSDEVICELINK_GRAPH_TEST_SECRET'
$profile.Remove('certificatePasswordSetting')
$first = $configuration.tenants[0].tenantId

class HttpResponseContext {
    [int]$StatusCode
    [hashtable]$Headers
    [object]$Body
}

function Push-OutputBinding {
    param($Name, $Value)
    $state.Response = $Value
}

function Invoke-RestMethod {
    [CmdletBinding()]
    param($Method, $Uri, $Headers, $ContentType, $Body)
    if ($Method -eq 'POST' -and $Uri -like 'https://login.microsoftonline.com/*/oauth2/v2.0/token') {
        if ($scenario -eq 'partial' -and $Uri.Contains($first)) { throw $marker }
        return @{ access_token = 'mock-token' }
    }
    if ($Method -eq 'GET' -and $Uri -like 'https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices?*') {
        $state.Reads++
        return @{ value = @() }
    }
    throw 'Unexpected upstream request.'
}

function Invoke-WebRequest {
    [CmdletBinding()]
    param([uri]$Uri, $Method, $Headers, [switch]$SkipHttpErrorCheck, $MaximumRedirection, $TimeoutSec)
    $state.Requests++
    if ($Method -ne 'GET' -or $MaximumRedirection -ne 0 -or -not $SkipHttpErrorCheck -or
        $Uri.AbsoluteUri.Contains($marker)) { throw 'Unsafe request.' }
    $route = $Uri.Segments[-1]
    $request = @{ Headers = @{}; Query = @{} }
    if ($Headers) { $request.Headers = $Headers }
    if ($route -eq 'tenants') {
        $handler = 'Get-WindowsDeviceLinkTenants/run.ps1'
    }
    elseif ($route -eq 'lookup' -and $Uri.Query -match '^\?serialNumber=(WDL-CHECK-[a-f0-9]{32})$') {
        $handler = 'Lookup-WindowsDeviceLink/run.ps1'
        $request.Query.serialNumber = $Matches[1]
    }
    else { throw 'Unexpected endpoint.' }

    $state.Response = $null
    $null = & (Join-Path $FunctionRoot $handler) -Request $request -TriggerMetadata @{} *>&1
    $status = $state.Response.StatusCode
    $body = $state.Response.Body | ConvertFrom-Json -AsHashtable

    if ($status -eq 401 -and $scenario -eq 'unprotected') { $status = 200 }
    if ($status -eq 200 -and $route -eq 'tenants' -and $scenario -eq 'duplicate') {
        $body.tenants[1].tenantId = $first
    }
    if ($status -eq 200 -and $route -eq 'lookup') {
        switch ($scenario) {
            'mismatch' { $body.tenants[1].tenantId = [guid]::NewGuid().ToString() }
            'wrongSerial' { $body.serialNumber = $marker }
            'malformed' { $body.Remove('matches') }
            'invalidCount' { $body.failedTenantCount = '0' }
            'redirect' { $status = 302 }
            'transport' { throw $marker }
        }
    }
    @{ StatusCode = $status; Content = ($body | ConvertTo-Json -Depth 10) }
}

$oldSettings = @{}
foreach ($name in 'WINDOWSDEVICELINK_API_KEY','WINDOWSDEVICELINK_GRAPH_TEST_SECRET','WINDOWSDEVICELINK_CONFIGURATION_JSON') {
    $oldSettings[$name] = [Environment]::GetEnvironmentVariable($name)
}
try {
    $env:WINDOWSDEVICELINK_API_KEY = $marker
    $env:WINDOWSDEVICELINK_GRAPH_TEST_SECRET = 'synthetic-client-secret'
    $env:WINDOWSDEVICELINK_CONFIGURATION_JSON = $configuration | ConvertTo-Json -Depth 10
    $state = @{ Requests = 0; Reads = 0 }
    $scenario = 'success'
    $result = & $probe -BackendUri "$base/" -ApiKey $key -ExpectedTenantId $first
    if ($state.Requests -ne 4 -or $state.Reads -ne 2 -or $result.Success -ne $true -or
        $result.TenantCount -ne 2 -or $result.MatchCount -ne 0 -or
        ($result | ConvertTo-Json) -match "$marker|$first|Tenant Alpha|WDL-CHECK") { throw 'Unexpected success result.' }

    foreach ($scenario in 'unprotected','duplicate','missing','partial','mismatch','wrongSerial','malformed','invalidCount','redirect','transport','invalidKey') {
        $arguments = @{ BackendUri = $base; ApiKey = $key }
        if ($scenario -eq 'missing') { $arguments.ExpectedTenantId = [guid]::NewGuid() }
        if ($scenario -eq 'invalidKey') { $arguments.ApiKey = ConvertTo-SecureString 'wrong' -AsPlainText -Force }
        $failure = $null
        try { $null = & $probe @arguments }
        catch { $failure = $_.Exception.Message }
        if (-not $failure -or $failure -match "$marker|$first|Tenant Alpha|WDL-CHECK") {
            throw "Probe did not fail safely for $scenario."
        }
    }
    $state.Requests = 0
    foreach ($invalid in $base.Replace('https:', 'http:'), $base.Replace('.net/', '.net.example/'), "$base#fragment", "$base/foo", "${base}?key=test") {
        try { $null = & $probe -BackendUri $invalid -ApiKey $key }
        catch { continue }
        throw 'Invalid URL accepted.'
    }
    if ($state.Requests) { throw 'A request was made to an invalid URL.' }
    Write-Host 'PASS: deployment smoke probe verified both handlers and rejected unsafe or incomplete results.'
}
finally {
    foreach ($name in $oldSettings.Keys) { [Environment]::SetEnvironmentVariable($name, $oldSettings[$name]) }
    $key.Dispose()
}
