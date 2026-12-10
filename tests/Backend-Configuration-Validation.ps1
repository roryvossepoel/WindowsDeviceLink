[CmdletBinding()]
param([string]$FunctionRoot = (Join-Path $PSScriptRoot '../function-app'))

$ErrorActionPreference = 'Stop'
function Assert-True([bool]$Condition,[string]$Message) { if (-not $Condition) { throw "FAIL: $Message" } }

. (Join-Path $FunctionRoot 'shared/BackendAuth.ps1')
$setting = 'WINDOWSDEVICELINK_CONFIGURATION_JSON'
$legacySettings = @(
    'WINDOWSDEVICELINK_ALLOWED_TENANTS','WINDOWSDEVICELINK_CLIENT_ID',
    'WINDOWSDEVICELINK_TENANT_NAMES_JSON','WINDOWSDEVICELINK_DEFAULT_TENANT_ID',
    'WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64','WINDOWSDEVICELINK_CERTIFICATE_PASSWORD',
    'WINDOWSDEVICELINK_CLIENT_SECRET','WINDOWSDEVICELINK_API_KEY'
)
$saved = @{}
$savedPresence = @{}
foreach ($name in @($setting) + $legacySettings) {
    $savedPresence[$name] = [Environment]::GetEnvironmentVariables().Contains($name)
    $saved[$name] = [Environment]::GetEnvironmentVariable($name)
}
$tenantA = '11111111-1111-1111-1111-111111111111'
$tenantB = '22222222-2222-2222-2222-222222222222'
$clientA = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
$clientB = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'

function Set-TestConfiguration([hashtable]$Value) {
    [Environment]::SetEnvironmentVariable($setting,($Value | ConvertTo-Json -Depth 10 -Compress))
}
function Assert-Rejected([hashtable]$Value,[string]$Message) {
    Set-TestConfiguration $Value
    $rejected=$false
    try { $null=Get-WindowsDeviceLinkBackendConfiguration } catch { $rejected=$true }
    Assert-True $rejected $Message
}
function New-ValidConfiguration {
    @{
        schemaVersion=1; mode='Backend'; defaultTenantId=$tenantA
        authenticationProfiles=@{
            shared=@{method='Certificate';clientId=$clientA;credentialSetting='WINDOWSDEVICELINK_GRAPH_SHARED_CERT';certificatePasswordSetting='WINDOWSDEVICELINK_GRAPH_SHARED_PASSWORD'}
            isolated=@{method='ClientSecret';clientId=$clientB;credentialSetting='WINDOWSDEVICELINK_GRAPH_ISOLATED_SECRET'}
        }
        tenants=@(
            @{name='Tenant Alpha';tenantId=$tenantA;authenticationProfile='shared'},
            @{name='Tenant Beta';tenantId=$tenantB;authenticationProfile='isolated'}
        )
    }
}

function Set-TestLegacyConfiguration {
    foreach ($name in @($setting) + $legacySettings) { Remove-Item -LiteralPath ('Env:'+$name) -ErrorAction SilentlyContinue }
    Assert-True (-not [Environment]::GetEnvironmentVariables().Contains($setting)) 'Legacy fixture must remove the JSON setting rather than leave an explicitly empty value.'
    # Duplicates and mixed delimiters are accepted by the historical set reader.
    $env:WINDOWSDEVICELINK_ALLOWED_TENANTS = "$tenantA; $tenantB,$tenantA"
    $env:WINDOWSDEVICELINK_CLIENT_ID = $clientA.ToUpperInvariant()
    $env:WINDOWSDEVICELINK_TENANT_NAMES_JSON = @{
        $tenantA='Tenant Alpha'; $tenantB='Tenant Beta'; 'cccccccc-cccc-cccc-cccc-cccccccccccc'='Outside the allow list'
    } | ConvertTo-Json -Compress
    $env:WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64 = 'legacy-certificate-value-not-returned'
    $env:WINDOWSDEVICELINK_CERTIFICATE_PASSWORD = 'legacy-password-not-returned'
    $env:WINDOWSDEVICELINK_API_KEY = 'legacy-api-key-not-returned'
}

function Assert-CurrentConfigurationRejected([string]$Message) {
    $rejected=$false
    try { $null=Get-WindowsDeviceLinkBackendConfiguration } catch { $rejected=$true }
    Assert-True $rejected $Message
}

try {
    foreach ($name in $legacySettings) { Remove-Item -LiteralPath ('Env:'+$name) -ErrorAction SilentlyContinue }
    Set-TestConfiguration (New-ValidConfiguration)
    $configuration=Get-WindowsDeviceLinkBackendConfiguration
    Assert-True ($configuration.Tenants.Count -eq 2) 'Both configured tenants were not loaded.'
    Assert-True ($configuration.Tenants[$tenantA].AuthenticationProfile.ClientId -eq $clientA) 'Tenant A did not resolve its shared profile.'
    Assert-True ($configuration.Tenants[$tenantB].AuthenticationProfile.Method -eq 'ClientSecret') 'Tenant B did not resolve its isolated profile.'
    Assert-True ($configuration.DefaultTenantId -eq $tenantA) 'Default tenant was not normalized.'

    $shared=New-ValidConfiguration
    $shared.tenants[1].authenticationProfile='shared'
    Set-TestConfiguration $shared
    $configuration=Get-WindowsDeviceLinkBackendConfiguration
    Assert-True ($configuration.Tenants[$tenantA].AuthenticationProfile -eq $configuration.Tenants[$tenantB].AuthenticationProfile) 'Multiple tenants cannot share one multitenant application profile.'

    foreach ($mutation in @(
        {param($c)$c.schemaVersion='1'},
        {param($c)$c.mode='Direct'},
        {param($c)$c.unknown='value'},
        {param($c)$c.defaultTenantId='99999999-9999-9999-9999-999999999999'},
        {param($c)$c.authenticationProfiles.shared.method='ManagedIdentity'},
        {param($c)$c.authenticationProfiles.shared.clientId='invalid'},
        {param($c)$c.authenticationProfiles.shared.credentialSetting='unsafe-setting'},
        {param($c)$c.authenticationProfiles.shared.credentialSetting='WINDOWSDEVICELINK_API_KEY'},
        {param($c)$c.authenticationProfiles.shared.credentialSetting='WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64'},
        {param($c)$c.authenticationProfiles.shared.clientSecret='do-not-accept-secrets'},
        {param($c)$c.tenants[0].authenticationProfile='missing'},
        {param($c)$c.tenants[1].tenantId=$c.tenants[0].tenantId},
        {param($c)$c.tenants[1].name='tenant alpha'},
        {param($c)$c.tenants[0].clientId=$clientA}
    )) {
        $candidate=New-ValidConfiguration
        & $mutation $candidate
        Assert-Rejected $candidate 'Invalid backend configuration was accepted.'
    }

    [Environment]::SetEnvironmentVariable($setting,'{bad json')
    $rejected=$false
    try { $null=Get-WindowsDeviceLinkBackendConfiguration } catch { $rejected=$true }
    Assert-True $rejected 'Malformed backend JSON was accepted.'

    Write-Host 'PASS: backend tenant/profile schema, shared and isolated profiles, unknown fields and fail-closed validation'

    Set-TestLegacyConfiguration
    $configuration=Get-WindowsDeviceLinkBackendConfiguration
    Assert-True ($configuration.Tenants.Count -eq 2) 'The legacy allow list was broadened or failed to de-duplicate.'
    Assert-True (-not $configuration.Tenants.ContainsKey('cccccccc-cccc-cccc-cccc-cccccccccccc')) 'A decorative name-map entry granted access to an unlisted tenant.'
    Assert-True ($configuration.Tenants[$tenantA].Name -eq 'Tenant Alpha' -and $configuration.Tenants[$tenantB].Name -eq 'Tenant Beta') 'Legacy friendly names were lost.'
    $legacyProfile=$configuration.Tenants[$tenantA].AuthenticationProfile
    Assert-True ($legacyProfile -eq $configuration.Tenants[$tenantB].AuthenticationProfile) 'Legacy tenants no longer share their existing app profile.'
    Assert-True ($legacyProfile.ClientId -eq $clientA -and $legacyProfile.Method -eq 'Certificate') 'Legacy application identity was changed.'
    Assert-True ($legacyProfile.CredentialSetting -eq 'WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64' -and $legacyProfile.CertificatePasswordSetting -eq 'WINDOWSDEVICELINK_CERTIFICATE_PASSWORD') 'Existing legacy credential references require an unintended settings migration.'
    Assert-True ([string]::IsNullOrWhiteSpace($configuration.DefaultTenantId)) 'A default tenant was invented from the legacy allow list.'
    $serialized=$configuration | ConvertTo-Json -Depth 10 -Compress
    foreach ($secret in @('legacy-certificate-value-not-returned','legacy-password-not-returned','legacy-api-key-not-returned')) {
        Assert-True (-not $serialized.Contains($secret)) 'Normalized legacy configuration exposed a credential value.'
    }
    $env:WINDOWSDEVICELINK_TENANT_NAMES_JSON=" `t`r`n"+$env:WINDOWSDEVICELINK_TENANT_NAMES_JSON
    $configuration=Get-WindowsDeviceLinkBackendConfiguration
    Assert-True ($configuration.Tenants[$tenantA].Name -eq 'Tenant Alpha' -and $configuration.Tenants[$tenantB].Name -eq 'Tenant Beta') 'Leading JSON whitespace prevented a valid legacy name object from loading.'

    Remove-Item -LiteralPath 'Env:WINDOWSDEVICELINK_TENANT_NAMES_JSON' -ErrorAction SilentlyContinue
    $configuration=Get-WindowsDeviceLinkBackendConfiguration
    Assert-True ($configuration.Tenants[$tenantA].Name -eq $tenantA) 'Missing legacy friendly names must retain the tenant-ID display fallback.'
    $env:WINDOWSDEVICELINK_TENANT_NAMES_JSON='{}'
    $configuration=Get-WindowsDeviceLinkBackendConfiguration
    Assert-True ($configuration.Tenants[$tenantA].Name -eq $tenantA -and $configuration.Tenants[$tenantB].Name -eq $tenantB) 'An empty legacy name object must retain the tenant-ID display fallback.'
    $env:WINDOWSDEVICELINK_DEFAULT_TENANT_ID=$tenantB
    Assert-True ((Get-WindowsDeviceLinkBackendConfiguration).DefaultTenantId -eq $tenantB) 'An explicitly configured allowed legacy default was not preserved.'

    $env:WINDOWSDEVICELINK_CLIENT_SECRET='legacy-secret-not-returned'
    Assert-True ((Get-WindowsDeviceLinkBackendConfiguration).Tenants[$tenantA].AuthenticationProfile.Method -eq 'Certificate') 'A client secret displaced a configured legacy certificate.'
    Remove-Item -LiteralPath 'Env:WINDOWSDEVICELINK_CERTIFICATE_PFX_BASE64' -ErrorAction SilentlyContinue
    $configuration=Get-WindowsDeviceLinkBackendConfiguration
    Assert-True ($configuration.Tenants[$tenantA].AuthenticationProfile.Method -eq 'ClientSecret' -and $configuration.Tenants[$tenantA].AuthenticationProfile.CredentialSetting -eq 'WINDOWSDEVICELINK_CLIENT_SECRET') 'The legacy client-secret fallback was not preserved.'

    foreach ($case in @(
        @{Name='missing allow list';Setting='WINDOWSDEVICELINK_ALLOWED_TENANTS';Value=$null},
        @{Name='blank allow list';Setting='WINDOWSDEVICELINK_ALLOWED_TENANTS';Value=' '},
        @{Name='invalid tenant GUID';Setting='WINDOWSDEVICELINK_ALLOWED_TENANTS';Value='not-a-tenant'},
        @{Name='empty tenant GUID';Setting='WINDOWSDEVICELINK_ALLOWED_TENANTS';Value=([guid]::Empty).ToString()},
        @{Name='invalid client GUID';Setting='WINDOWSDEVICELINK_CLIENT_ID';Value='not-an-application'},
        @{Name='malformed name map';Setting='WINDOWSDEVICELINK_TENANT_NAMES_JSON';Value='{bad json'},
        @{Name='array instead of name object';Setting='WINDOWSDEVICELINK_TENANT_NAMES_JSON';Value='[]'},
        @{Name='singleton array instead of name object';Setting='WINDOWSDEVICELINK_TENANT_NAMES_JSON';Value=('[{"'+$tenantA+'":"Tenant Alpha"}]')},
        @{Name='null instead of name object';Setting='WINDOWSDEVICELINK_TENANT_NAMES_JSON';Value='null'},
        @{Name='scalar instead of name object';Setting='WINDOWSDEVICELINK_TENANT_NAMES_JSON';Value='42'},
        @{Name='string instead of name object';Setting='WINDOWSDEVICELINK_TENANT_NAMES_JSON';Value='"Tenant Alpha"'},
        @{Name='duplicate case-insensitive friendly names';Setting='WINDOWSDEVICELINK_TENANT_NAMES_JSON';Value=(@{ $tenantA='Duplicate';$tenantB='duplicate' } | ConvertTo-Json -Compress)},
        @{Name='non-string tenant name';Setting='WINDOWSDEVICELINK_TENANT_NAMES_JSON';Value=(@{ $tenantA=@{name='Not a string'} } | ConvertTo-Json -Depth 4 -Compress)},
        @{Name='default outside allow list';Setting='WINDOWSDEVICELINK_DEFAULT_TENANT_ID';Value='cccccccc-cccc-cccc-cccc-cccccccccccc'}
    )) {
        Set-TestLegacyConfiguration
        if ($null -eq $case.Value) {
            Remove-Item -LiteralPath ('Env:'+$case.Setting) -ErrorAction SilentlyContinue
            Assert-True (-not [Environment]::GetEnvironmentVariables().Contains($case.Setting)) "Invalid-case fixture did not remove the setting: $($case.Name)."
        }
        else {
            [Environment]::SetEnvironmentVariable($case.Setting,[string]$case.Value)
            Assert-True ([Environment]::GetEnvironmentVariable($case.Setting) -ceq [string]$case.Value) "Invalid-case fixture did not apply its value: $($case.Name)."
        }
        Assert-CurrentConfigurationRejected "Invalid legacy settings must fail before Graph access: $($case.Name)."
    }
    Write-Host 'PASS: legacy fixed setting names, exact allow list, friendly names, certificate-first auth, explicit default and fail-closed validation'

    Set-TestLegacyConfiguration
    foreach ($invalid in @('{bad json',' ','null','{}')) {
        [Environment]::SetEnvironmentVariable($setting,$invalid)
        Assert-CurrentConfigurationRejected 'An explicitly configured invalid JSON setting fell back to legacy settings.'
    }
    [Environment]::SetEnvironmentVariable($setting,'')
    if ([Environment]::GetEnvironmentVariables().Contains($setting)) {
        Assert-CurrentConfigurationRejected 'An explicitly present empty JSON setting fell back to legacy settings.'
    }

    $modern=New-ValidConfiguration
    $modern.tenants=@($modern.tenants[1])
    $modern.defaultTenantId=$tenantB
    Set-TestConfiguration $modern
    $configuration=Get-WindowsDeviceLinkBackendConfiguration
    Assert-True ($configuration.Tenants.Count -eq 1 -and $configuration.Tenants.ContainsKey($tenantB) -and -not $configuration.Tenants.ContainsKey($tenantA)) 'Explicit JSON configuration was merged with or replaced by the legacy allow list.'
    Assert-True ($configuration.Tenants[$tenantB].AuthenticationProfile.ClientId -eq $clientB) 'Explicit JSON authentication was replaced by the legacy shared application.'
    Write-Host 'PASS: explicit JSON is authoritative; malformed, blank and invalid JSON never fall back to legacy configuration'
}
finally {
    foreach ($name in $saved.Keys) {
        if ($savedPresence[$name]) { [Environment]::SetEnvironmentVariable($name,$saved[$name]) }
        else { Remove-Item -LiteralPath ('Env:'+$name) -ErrorAction SilentlyContinue }
    }
}

