# The MSAL doubles share real SDK type names. Load them in a fresh child process
# only and remove the temporary reference assembly after that process exits.
[CmdletBinding()]
param([string]$ModulePath, [Parameter(DontShow)][string]$MockAssembly)
$ErrorActionPreference = 'Stop'
if (-not $ModulePath) { $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1' }
$ModulePath = (Resolve-Path -LiteralPath $ModulePath).Path
if (-not $MockAssembly) {
    $hostName = if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell.exe' } elseif ($IsWindows) { 'pwsh.exe' } else { 'pwsh' }
    $dll = Join-Path ([IO.Path]::GetTempPath()) ("wdl-test-{0}.dll" -f [guid]::NewGuid())
    try {
        & (Join-Path $PSHOME $hostName) -NoProfile -NonInteractive -File $PSCommandPath -ModulePath $ModulePath -MockAssembly $dll
        if ($LASTEXITCODE -ne 0) { throw 'WAM refresh validation failed in child process.' }
    } finally { Remove-Item -LiteralPath $dll -Force -ErrorAction SilentlyContinue }
    return
}

if (('Microsoft.Identity.Client.IAccount' -as [type]) -or ('Microsoft.Graph.PowerShell.Authentication.GraphSession' -as [type])) {
    throw 'Unexpected real Graph or MSAL types in the validation process.'
}
Add-Type -Path (Join-Path $PSScriptRoot 'fixtures/WamRefresh.cs') -OutputAssembly $MockAssembly
Add-Type -Path $MockAssembly
$module = Import-Module $ModulePath -Force -PassThru
& $module {
    $builder = [Microsoft.Identity.Client.PublicClientApplicationBuilder]
    $calls = $builder::Calls
    $sdk = [Microsoft.Graph.PowerShell.Authentication.GraphSession]::Instance.Environment
    $scope = 'DeviceManagementServiceConfig.ReadWrite.All'
    $account = 'test@example.invalid'
    $tenant = $builder::Tenant
    $oid = $builder::UserId
    $id = '11111111-1111-1111-1111-111111111111'

    function Initialize-WindowsDeviceLinkOnline {}
    function Test-WindowsDeviceLinkSupport { [pscustomobject]@{ Supported=$false } }
    function Get-WindowsDeviceLinkFirmwareState {}
    function Get-CimInstance { [pscustomobject]@{ SerialNumber='TEST-SERIAL' } }
    function Get-MgContext {
        if ($case -eq 'changed-session' -and $calls.Contains('refresh')) { $probe.Context.Account = 'other@example.invalid' }
        $probe.Context
    }
    function Connect-MgGraph {
        [CmdletBinding()]
        param($TenantId,$ClientId,$Scopes,$Environment,$ClientTimeout,$ContextScope,[switch]$NoWelcome)
        if ($probe.Context) {
            $calls.Add('reuse')
            if ($case -eq 'reconnect-fails') { throw 'Cannot reconnect. Bearer do_not_expose' }
        } else {
            $calls.Add('connect')
        }
        if ($ContextScope -ne 'Process' -or $Environment -ne 'Global' -or ($Scopes -join ',') -ne $scope -or
            ($calls.Count -gt 1 -and $TenantId -ne $tenant)) { throw 'Unexpected connection parameters.' }
        $probe.Context = [pscustomobject]@{
            TenantId=$tenant; Account=$account; ClientId=$builder::Client; HomeAccountId="$oid.$tenant"
            AuthType='Delegated'; TokenCredentialType='InteractiveBrowser'; ContextScope=$ContextScope
            Environment=$Environment; WamEnabled=$true; Scopes=@($scope,'User.Read')
        }
        switch ($case) {
            'no-user-read' { $probe.Context.Scopes = @($scope) }
            'no-wam' { $probe.Context.WamEnabled = $false }
            'custom-client' { $probe.Context.ClientId = 'custom-client' }
            'guest' { $probe.Context.HomeAccountId = "$oid.$id" }
            'changed-login' { if ($calls.Count -gt 1) { $probe.Context.Account = 'other@example.invalid' } }
            'lost-wam' { if ($calls.Count -gt 1) { $probe.Context.WamEnabled = $false } }
        }
    }
    function Disconnect-MgGraph {
        [CmdletBinding()]
        param()
        $calls.Add('disconnect')
        $probe.Context = $null
    }
    function Invoke-MgGraphRequest {
        [CmdletBinding()]
        param($Method,$Uri,$OutputType)
        if ($Method -ne 'GET') { $calls.Add('unexpected-write'); throw 'Unexpected method.' }
        if ($Uri -ceq 'v1.0/me?$select=id,userPrincipalName') {
            $calls.Add('me')
            $me = [pscustomobject]@{id=$oid;userPrincipalName=$account}
            if ($case -eq 'wrong-oid') { $me.id = $id }
            if ($case -eq 'wrong-upn') { $me.userPrincipalName = 'other@example.invalid' }
            return $me
        }
        if ($Uri -notmatch 'deviceManagement/tenantAssociatedDevices\?' -or ($probe.Uri -and $probe.Uri -cne $Uri)) {
            $calls.Add('unexpected-uri')
            throw 'Unexpected lookup.'
        }
        $calls.Add('get')
        if ($case -eq 'forbidden') { throw 'HTTP 403 Forbidden' }
        if ((-not $probe.Uri -and $case -ne 'healthy') -or $case -eq 'still-401') {
            $probe.Uri = $Uri
            throw 'HTTP/1.1 401 Unauthorized. Bearer do_not_expose'
        }
        @{value=@(@{id=$id; serialNumber='TEST-SERIAL'; associationState='preassociated'; displayName=''})}
    }

    $read = 'connect get'
    $renew = "$read me build refresh"
    $retry = 'disconnect connect get'
    $reuse = "$renew reuse get"
    $cases = [ordered]@{
        'healthy'       = $read
        'temporary-sdk' = $reuse
        'global-sdk'    = $reuse
        'no-user-read'  = "$read $retry"
        'no-wam'        = "$read $retry"
        'custom-client' = "$read $retry"
        'guest'         = "$read $retry"
        'ui-required'   = "$renew $retry"
        'non-broker'    = "$renew $retry"
        'forbidden'     = $read
        'bad-graph'     = $read
        'bad-authority' = $read
        'wrong-oid'     = "$read me"
        'wrong-upn'     = "$read me"
        'other-home'    = $renew
        'other-tenant'  = $renew
        'changed-session' = $renew
        'still-401'     = $reuse
        'reconnect-fails' = "$renew reuse"
        'changed-login' = "$renew reuse disconnect"
        'lost-wam'      = "$renew reuse disconnect"
    }
    foreach ($case in $cases.Keys) {
        $calls.Clear()
        $builder::Scenario = $case
        $probe = @{Context=$null; Uri=$null}
        $sdk.Name = 'MSGraphInvokeGraphRequest'
        $sdk.AzureADEndpoint = $null
        $sdk.GraphEndpoint = 'https://graph.microsoft.com'
        if ($case -eq 'global-sdk') { $sdk.Name = 'Global'; $sdk.AzureADEndpoint = 'https://login.microsoftonline.com' }
        if ($case -eq 'bad-graph') { $sdk.GraphEndpoint = 'https://graph.microsoft.com.example.invalid' }
        if ($case -eq 'bad-authority') { $sdk.AzureADEndpoint = 'https://example.invalid' }

        $output = @(Get-WindowsDeviceLinkStatus -Method Interactive -Online -WarningAction SilentlyContinue 6>&1)
        $result = @($output | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] })
        if ($result.Count -ne 1 -or ($output | Out-String) -match 'do_not_expose|example.invalid') {
            throw "FAIL: $case exposed a private value or returned unexpected output."
        }
        if (($calls -join ' ') -ne $cases[$case]) {
            throw "FAIL: $case saw '$($calls -join ' ')' instead of '$($cases[$case])'."
        }
        $refreshReported = [bool]($output | Where-Object { $_ -is [System.Management.Automation.InformationRecord] -and
            $_.Tags -contains 'WindowsDeviceLinkWamRefreshed' -and $_.MessageData -like 'WAM session refreshed*' })
        if ($case -ne 'changed-session' -and $refreshReported -ne ($case -in @('temporary-sdk','global-sdk','still-401','changed-login','lost-wam','reconnect-fails'))) {
            throw "FAIL: $case reported the wrong refresh outcome."
        }
        if ($case -in @('healthy','temporary-sdk','global-sdk') -or $cases[$case] -like "*$retry") {
            if ($result[0].AssociationId -ne $id -or $result[0].AssociationState -ne 'preassociated' -or
                $result[0].AssociationError -or -not $result[0].AssignedDeviceNameKnown) {
                throw "FAIL: $case lost the existing association or its cleared name."
            }
        } elseif ($result[0].AssociationState -ne 'Unknown' -or $null -ne $result[0].AssociationPresent -or -not $result[0].AssociationError) {
            throw "FAIL: $case treated an unverified association as known."
        }
        Write-Host "PASS: WAM refresh / $case"
    }
}
