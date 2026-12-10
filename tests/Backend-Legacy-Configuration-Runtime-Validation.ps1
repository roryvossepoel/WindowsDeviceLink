[CmdletBinding()]
param([string]$FunctionRoot = (Join-Path $PSScriptRoot '../function-app'))

$ErrorActionPreference = 'Stop'
Import-Module Microsoft.PowerShell.Utility

# Execute the real Function handlers and certificate code with the historical
# setting names. Only the Functions output binding and outbound HTTP are mocked.
class HttpResponseContext {
    [int]$StatusCode
    [hashtable]$Headers
    [object]$Body
}

function Assert-LegacyRuntime([bool]$Condition,[string]$Message) {
    if (-not $Condition) { throw "FAIL: $Message" }
}

$global:wdlLegacyTest_TenantA='11111111-1111-1111-1111-111111111111'
$global:wdlLegacyTest_TenantB='22222222-2222-2222-2222-222222222222'
$global:wdlLegacyTest_OutsideTenant='33333333-3333-3333-3333-333333333333'
$global:wdlLegacyTest_ClientId='44444444-4444-4444-4444-444444444444'
$global:wdlLegacyTest_AssociationId='55555555-5555-5555-5555-555555555555'
$global:wdlLegacyTest_Serial='SYNTHETIC-LEGACY-SERIAL'
$global:wdlLegacyTest_ApiKey='synthetic-legacy-api-key'
$global:wdlLegacyTest_Secret='synthetic-legacy-client-secret'
$global:wdlLegacyTest_Password='synthetic-legacy-pfx-password'
$global:wdlLegacyTest_CredentialMode='Certificate'
$global:wdlLegacyTest_Response=$null
$global:wdlLegacyTest_HttpCalls=[System.Collections.Generic.List[object]]::new()
$global:wdlLegacyTest_GraphRecords=@{}
$global:wdlLegacyTest_Certificate=$null
$global:wdlLegacyTest_ExpectedName='DEVICE-LEGACY-NEW'

function Push-OutputBinding {
    param([string]$Name,[object]$Value)
    Assert-LegacyRuntime ($Name -eq 'Response') 'An unexpected Function output binding was used.'
    $global:wdlLegacyTest_Response=$Value
}

function ConvertFrom-LegacyTestBase64Url([string]$Value) {
    $value=$Value.Replace('-','+').Replace('_','/')
    while (($value.Length % 4) -ne 0) { $value+='=' }
    return ,([Convert]::FromBase64String($value))
}

function New-LegacyTestRecord([string]$TenantId,[string]$DeviceName='DEVICE-LEGACY-OLD') {
    [pscustomobject]@{
        id=$global:wdlLegacyTest_AssociationId
        tenantId=$TenantId
        serialNumber=$global:wdlLegacyTest_Serial
        associationState='preassociated'
        managedDeviceId=$null
        displayName=$DeviceName
        managedDeviceName='ENROLLED-NAME'
    }
}

function Invoke-RestMethod {
    [CmdletBinding()]
    param([string]$Method,[string]$Uri,[object]$Headers,[object]$Body,[string]$ContentType)
    $global:wdlLegacyTest_HttpCalls.Add([pscustomobject]@{Method=$Method;Uri=$Uri})
    if ($Uri -like 'https://login.microsoftonline.com/*/oauth2/v2.0/token') {
        $tenant=([uri]$Uri).Segments[1].TrimEnd('/')
        Assert-LegacyRuntime ($tenant -in @($global:wdlLegacyTest_TenantA,$global:wdlLegacyTest_TenantB)) 'Authentication escaped the existing allow list.'
        Assert-LegacyRuntime ($Method -eq 'POST' -and $Body.client_id -eq $global:wdlLegacyTest_ClientId) 'The legacy application ID was not reused.'
        Assert-LegacyRuntime ($Body.scope -eq 'https://graph.microsoft.com/.default' -and $Body.grant_type -eq 'client_credentials') 'Unexpected legacy token request.'
        if ($global:wdlLegacyTest_CredentialMode -eq 'Certificate') {
            Assert-LegacyRuntime ([string]::IsNullOrWhiteSpace($Body.client_secret) -and -not [string]::IsNullOrWhiteSpace($Body.client_assertion)) 'A configured legacy certificate did not remain authoritative.'
            $parts=([string]$Body.client_assertion).Split('.')
            Assert-LegacyRuntime ($parts.Count -eq 3) 'Legacy certificate authentication did not create an assertion.'
            $claims=[Text.Encoding]::UTF8.GetString((ConvertFrom-LegacyTestBase64Url $parts[1])) | ConvertFrom-Json
            Assert-LegacyRuntime ($claims.aud -eq $Uri -and $claims.iss -eq $global:wdlLegacyTest_ClientId -and $claims.sub -eq $global:wdlLegacyTest_ClientId) 'Legacy assertion targeted the wrong tenant/application.'
            $publicKey=[System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPublicKey($global:wdlLegacyTest_Certificate)
            try {
                $signature=ConvertFrom-LegacyTestBase64Url $parts[2]
                $data=[Text.Encoding]::UTF8.GetBytes($parts[0]+'.'+$parts[1])
                Assert-LegacyRuntime ($publicKey.VerifyData($data,$signature,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)) 'The legacy PFX did not sign the assertion.'
            }
            finally { $publicKey.Dispose() }
        }
        else {
            Assert-LegacyRuntime ($Body.client_secret -eq $global:wdlLegacyTest_Secret -and [string]::IsNullOrWhiteSpace($Body.client_assertion)) 'The existing legacy client secret was not reused.'
        }
        return @{access_token="legacy-test-token-$tenant"}
    }

    Assert-LegacyRuntime ($Uri -like 'https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices*') 'Unexpected outbound endpoint.'
    $tenant=([string]$Headers.Authorization).Replace('Bearer legacy-test-token-','')
    Assert-LegacyRuntime ($tenant -in @($global:wdlLegacyTest_TenantA,$global:wdlLegacyTest_TenantB)) 'Graph used an unexpected tenant token.'
    if ($Method -eq 'GET' -and $Uri.Contains('?')) {
        $expectedFilter="serialNumber eq '$($global:wdlLegacyTest_Serial)'"
        Assert-LegacyRuntime ([uri]::UnescapeDataString($Uri).Contains('$filter='+$expectedFilter)) 'Legacy lookup lost its exact serial filter.'
        $records=if ($global:wdlLegacyTest_GraphRecords[$tenant]) {@($global:wdlLegacyTest_GraphRecords[$tenant])} else {@()}
        return @{value=@($records)}
    }
    if ($Method -eq 'POST') {
        Assert-LegacyRuntime ($Uri.EndsWith('/importTenantAssociatedDevice')) 'Legacy registration changed endpoint.'
        $payload=$Body | ConvertFrom-Json
        Assert-LegacyRuntime (@($payload.PSObject.Properties).Count -eq 1 -and $payload.deviceLink -eq 'synthetic-legacy-device-link') 'Legacy registration changed the import payload.'
        $global:wdlLegacyTest_GraphRecords[$tenant]=New-LegacyTestRecord $tenant
        return @{id=$global:wdlLegacyTest_AssociationId;associationState='preassociated'}
    }
    Assert-LegacyRuntime ($Uri.EndsWith('/'+$global:wdlLegacyTest_AssociationId)) 'Assigned name targeted a different association.'
    if ($Method -eq 'PATCH') {
        $payload=$Body | ConvertFrom-Json
        Assert-LegacyRuntime (@($payload.PSObject.Properties).Count -eq 1 -and $payload.displayName -ceq $global:wdlLegacyTest_ExpectedName) 'Legacy name PATCH lost the exact requested name.'
        $global:wdlLegacyTest_GraphRecords[$tenant].displayName=$payload.displayName
        return $null
    }
    Assert-LegacyRuntime ($Method -eq 'GET') 'Unexpected Graph mutation in legacy regression.'
    return $global:wdlLegacyTest_GraphRecords[$tenant]
}

function Invoke-LegacyTestHandler([string]$FunctionName,[object]$Request) {
    $global:wdlLegacyTest_HttpCalls.Clear()
    $global:wdlLegacyTest_Response=$null
    $path=Join-Path $FunctionRoot "$FunctionName/run.ps1"
    $logs=& $path -Request $Request -TriggerMetadata @{} *>&1
    Assert-LegacyRuntime ($null -ne $global:wdlLegacyTest_Response) "$FunctionName returned no HTTP response."
    $body=$global:wdlLegacyTest_Response.Body | ConvertFrom-Json
    $captured=($logs | Out-String)+[string]$global:wdlLegacyTest_Response.Body
    foreach ($sensitive in @($global:wdlLegacyTest_ApiKey,$global:wdlLegacyTest_Secret,$global:wdlLegacyTest_Password,'legacy-test-token-','synthetic-legacy-device-link')) {
        Assert-LegacyRuntime (-not $captured.Contains($sensitive)) "$FunctionName leaked credential or device-link material."
    }
    [pscustomobject]@{
        StatusCode=$global:wdlLegacyTest_Response.StatusCode
        Body=$body
        Calls=@($global:wdlLegacyTest_HttpCalls.ToArray())
    }
}

function New-LegacyNameRequest([string]$TenantId=$global:wdlLegacyTest_TenantA) {
    $requestId=[guid]::NewGuid().ToString()
    [pscustomobject]@{
        Headers=@{'X-WindowsDeviceLink-Key'=$global:wdlLegacyTest_ApiKey;'X-WindowsDeviceLink-Schema'='1';'X-WindowsDeviceLink-RequestId'=$requestId}
        Body=@{
            schemaVersion=1;requestType='DeviceLinkAssignedName';requestId=$requestId
            targetTenantId=$TenantId;associationId=$global:wdlLegacyTest_AssociationId
            serialNumber=$global:wdlLegacyTest_Serial;deviceName=$global:wdlLegacyTest_ExpectedName
        }
    }
}

$settings=@(
    'WINDOWSDEVICELINK_CONFIGURATION_JSON','WINDOWSDEVICELINK_ALLOWED_TENANTS','WINDOWSDEVICELINK_API_KEY',
    'WINDOWSDEVICELINK_CLIENT_ID','WINDOWSDEVICELINK_TENANT_NAMES_JSON','WINDOWSDEVICELINK_DEFAULT_TENANT_ID',
    'WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64','WINDOWSDEVICELINK_CERTIFICATE_PASSWORD','WINDOWSDEVICELINK_CLIENT_SECRET'
)
$saved=@{}
$savedPresence=@{}
foreach ($name in $settings) {
    $savedPresence[$name]=[Environment]::GetEnvironmentVariables().Contains($name)
    $saved[$name]=[Environment]::GetEnvironmentVariable($name)
}
$rsa=$null
try {
    foreach ($name in $settings) { Remove-Item -LiteralPath ('Env:'+$name) -ErrorAction SilentlyContinue }
    Assert-LegacyRuntime (-not [Environment]::GetEnvironmentVariables().Contains('WINDOWSDEVICELINK_CONFIGURATION_JSON')) 'Legacy runtime fixture must remove the JSON setting rather than leave an explicitly empty value.'
    $rsa=[Security.Cryptography.RSA]::Create(2048)
    $certificateRequest=[Security.Cryptography.X509Certificates.CertificateRequest]::new(
        'CN=WindowsDeviceLink-Legacy-Offline-Test',$rsa,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1
    )
    $global:wdlLegacyTest_Certificate=$certificateRequest.CreateSelfSigned([DateTimeOffset]::UtcNow.AddMinutes(-5),[DateTimeOffset]::UtcNow.AddHours(1))
    $env:WINDOWSDEVICELINK_ALLOWED_TENANTS="$($global:wdlLegacyTest_TenantA),$($global:wdlLegacyTest_TenantB)"
    $env:WINDOWSDEVICELINK_API_KEY=$global:wdlLegacyTest_ApiKey
    $env:WINDOWSDEVICELINK_CLIENT_ID=$global:wdlLegacyTest_ClientId
    $env:WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64=[Convert]::ToBase64String($global:wdlLegacyTest_Certificate.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx))
    $env:WINDOWSDEVICELINK_TENANT_NAMES_JSON=@{
        $global:wdlLegacyTest_TenantA='Tenant Alpha';$global:wdlLegacyTest_TenantB='Tenant Beta';$global:wdlLegacyTest_OutsideTenant='Decorative out-of-scope name'
    } | ConvertTo-Json -Compress

    $before=@{}
    foreach ($name in $settings) { $before[$name]=[Environment]::GetEnvironmentVariable($name) }
    $catalogRequest=[pscustomobject]@{Headers=@{'X-WindowsDeviceLink-Key'=$global:wdlLegacyTest_ApiKey}}
    $catalog=Invoke-LegacyTestHandler 'Get-WindowsDeviceLinkTenants' $catalogRequest
    Assert-LegacyRuntime ($catalog.StatusCode -eq 200 -and $catalog.Body.success -eq $true -and $catalog.Body.tenantCount -eq 2) 'The existing five-setting configuration cannot load its tenant catalog.'
    Assert-LegacyRuntime ($catalog.Calls.Count -eq 0) 'Tenant discovery unexpectedly accessed Graph.'
    Assert-LegacyRuntime ('AssignedDeviceName' -in @($catalog.Body.capabilities)) 'New naming capability was not available with the existing configuration.'
    Assert-LegacyRuntime (-not $catalog.Body.PSObject.Properties['defaultTenantId']) 'Legacy catalog invented a default tenant.'

    $global:wdlLegacyTest_GraphRecords[$global:wdlLegacyTest_TenantA]=New-LegacyTestRecord $global:wdlLegacyTest_TenantA
    $global:wdlLegacyTest_GraphRecords[$global:wdlLegacyTest_TenantB]=$null
    $lookupRequest=[pscustomobject]@{Headers=@{'X-WindowsDeviceLink-Key'=$global:wdlLegacyTest_ApiKey};Query=@{serialNumber=$global:wdlLegacyTest_Serial}}
    $lookup=Invoke-LegacyTestHandler 'Lookup-WindowsDeviceLink' $lookupRequest
    Assert-LegacyRuntime ($lookup.StatusCode -eq 200 -and $lookup.Body.success -eq $true -and $lookup.Body.successfulTenantCount -eq 2 -and $lookup.Body.matchCount -eq 1) 'Certificate lookup failed with unchanged legacy settings.'
    Assert-LegacyRuntime ($lookup.Calls.Count -eq 4) 'Legacy lookup must use exactly one token/filter request per allowed tenant.'

    $name=Invoke-LegacyTestHandler 'Set-WindowsDeviceLinkDeviceName' (New-LegacyNameRequest)
    Assert-LegacyRuntime ($name.StatusCode -eq 200 -and $name.Body.success -eq $true -and $name.Body.status -eq 'Verified' -and $name.Body.assignedDeviceName -ceq $global:wdlLegacyTest_ExpectedName) 'Assigned name was not verified using the existing legacy certificate.'
    Assert-LegacyRuntime (@($name.Calls | Where-Object Method -eq PATCH).Count -eq 1) 'Legacy name operation repeated its PATCH.'
    foreach ($settingName in $settings) {
        Assert-LegacyRuntime ([Environment]::GetEnvironmentVariable($settingName) -ceq $before[$settingName]) 'Backward compatibility mutated a stored application setting.'
    }
    Write-Host 'PASS: existing five-setting backend catalog, certificate lookup and verified assigned-name PATCH without configuration migration'

    $outside=Invoke-LegacyTestHandler 'Set-WindowsDeviceLinkDeviceName' (New-LegacyNameRequest $global:wdlLegacyTest_OutsideTenant)
    Assert-LegacyRuntime ($outside.StatusCode -eq 403 -and $outside.Calls.Count -eq 0) 'A tenant-name map entry granted unintended Graph access.'
    $env:WINDOWSDEVICELINK_CONFIGURATION_JSON=' '
    $invalid=Invoke-LegacyTestHandler 'Set-WindowsDeviceLinkDeviceName' (New-LegacyNameRequest)
    Assert-LegacyRuntime ($invalid.StatusCode -eq 500 -and $invalid.Calls.Count -eq 0) 'Invalid explicit JSON silently fell back to the legacy allow list.'
    Remove-Item -LiteralPath 'Env:WINDOWSDEVICELINK_CONFIGURATION_JSON' -ErrorAction SilentlyContinue
    Assert-LegacyRuntime (-not [Environment]::GetEnvironmentVariables().Contains('WINDOWSDEVICELINK_CONFIGURATION_JSON')) 'Legacy runtime fixture did not restore the absence of the JSON setting.'
    Write-Host 'PASS: legacy allow-list isolation and explicit-JSON failure before authentication or mutation'

    $env:WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64=[Convert]::ToBase64String($global:wdlLegacyTest_Certificate.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx,$global:wdlLegacyTest_Password))
    $env:WINDOWSDEVICELINK_CERTIFICATE_PASSWORD=$global:wdlLegacyTest_Password
    $env:WINDOWSDEVICELINK_CLIENT_SECRET=$global:wdlLegacyTest_Secret
    $lookup=Invoke-LegacyTestHandler 'Lookup-WindowsDeviceLink' $lookupRequest
    Assert-LegacyRuntime ($lookup.StatusCode -eq 200 -and $lookup.Body.success -eq $true) 'Legacy PFX password or certificate precedence was lost.'

    . (Join-Path $FunctionRoot 'shared/BackendAuth.ps1')
    $env:WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64='malformed-legacy-certificate'
    $global:wdlLegacyTest_HttpCalls.Clear()
    $failed=$false
    try { $null=Get-WindowsDeviceLinkBackendGraphToken -TenantId $global:wdlLegacyTest_TenantA } catch { $failed=$true }
    Assert-LegacyRuntime ($failed -and $global:wdlLegacyTest_HttpCalls.Count -eq 0) 'A malformed configured legacy certificate downgraded to client-secret authentication.'
    Remove-Item -LiteralPath 'Env:WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64' -ErrorAction SilentlyContinue
    $global:wdlLegacyTest_CredentialMode='ClientSecret'
    $lookup=Invoke-LegacyTestHandler 'Lookup-WindowsDeviceLink' $lookupRequest
    Assert-LegacyRuntime ($lookup.StatusCode -eq 200 -and $lookup.Body.success -eq $true) 'Legacy client-secret fallback failed when the certificate was absent.'
    Write-Host 'PASS: legacy PFX password, certificate precedence, malformed-certificate stop and client-secret fallback'

    $requestId=[guid]::NewGuid().ToString()
    $registerRequest=[pscustomobject]@{
        Headers=@{'X-WindowsDeviceLink-Key'=$global:wdlLegacyTest_ApiKey;'X-WindowsDeviceLink-Schema'='1';'X-WindowsDeviceLink-RequestId'=$requestId}
        Body=@{schemaVersion=1;requestType='DeviceLinkPreassociation';requestId=$requestId;device=@{serialNumber=$global:wdlLegacyTest_Serial;deviceLink='synthetic-legacy-device-link'};deviceName=$global:wdlLegacyTest_ExpectedName}
    }
    $missingDefault=Invoke-LegacyTestHandler 'Register-WindowsDeviceLink' $registerRequest
    Assert-LegacyRuntime ($missingDefault.StatusCode -eq 400 -and $missingDefault.Body.error -eq 'TenantRequired' -and $missingDefault.Calls.Count -eq 0) 'Unnamed/default Webhook selected an implicit legacy tenant.'
    $env:WINDOWSDEVICELINK_DEFAULT_TENANT_ID=$global:wdlLegacyTest_TenantB
    $catalog=Invoke-LegacyTestHandler 'Get-WindowsDeviceLinkTenants' $catalogRequest
    Assert-LegacyRuntime ($catalog.StatusCode -eq 200 -and $catalog.Body.defaultTenantId -eq $global:wdlLegacyTest_TenantB) 'An explicitly configured legacy default was not advertised.'
    $registered=Invoke-LegacyTestHandler 'Register-WindowsDeviceLink' $registerRequest
    Assert-LegacyRuntime ($registered.StatusCode -eq 200 -and $registered.Body.success -eq $true -and $registered.Body.tenantId -eq $global:wdlLegacyTest_TenantB -and $registered.Body.assignedDeviceName -ceq $global:wdlLegacyTest_ExpectedName) 'Named Webhook registration did not preserve the explicit legacy default.'
    Assert-LegacyRuntime (@($registered.Calls | Where-Object Method -eq PATCH).Count -eq 1) 'Default-tenant registration repeated its name mutation.'
    Write-Host 'PASS: no implicit legacy default and named Webhook registration using the existing explicit default'
}
finally {
    if ($global:wdlLegacyTest_Certificate) { $global:wdlLegacyTest_Certificate.Dispose() }
    if ($rsa) { $rsa.Dispose() }
    foreach ($name in $saved.Keys) {
        if ($savedPresence[$name]) { [Environment]::SetEnvironmentVariable($name,$saved[$name]) }
        else { Remove-Item -LiteralPath ('Env:'+$name) -ErrorAction SilentlyContinue }
    }
}
