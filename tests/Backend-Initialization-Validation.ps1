<#
Validates the Function-backed Initialize-WindowsDeviceLink contract without hardware or network access.
#>
[CmdletBinding()]
param([string]$ModulePath)

$ErrorActionPreference = 'Stop'
function Assert-True { param([bool]$Condition,[string]$Message) if(-not $Condition){ throw "FAIL: $Message" } }

if (-not $ModulePath) {
    $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1'
}

Remove-Module WindowsDeviceLink -Force -ErrorAction SilentlyContinue
Import-Module (Resolve-Path -LiteralPath $ModulePath).Path -Force -ErrorAction Stop
$command = Get-Command Initialize-WindowsDeviceLink -Module WindowsDeviceLink -ErrorAction Stop
$source = & (Get-Module WindowsDeviceLink) { (Get-Command Initialize-WindowsDeviceLinkCore).ScriptBlock.ToString() }

foreach ($name in @('BackendUri','BackendApiKey','TargetTenantId','Associate')) {
    Assert-True ($command.Parameters.ContainsKey($name)) "Initialize-WindowsDeviceLink is missing -$name."
}

Assert-True ($command.Parameters['BackendUri'].ParameterType -eq [uri]) '-BackendUri must remain a URI.'
Assert-True ($command.Parameters['TargetTenantId'].ParameterType -eq [guid]) '-TargetTenantId must remain a GUID.'

$methodSets = @($command.Parameters['Method'].ParameterSets.Keys)
$backendUriSets = @($command.Parameters['BackendUri'].ParameterSets.Keys)
Assert-True ('Direct' -in $methodSets) '-Method must belong to the Direct parameter set.'
Assert-True ('Backend' -notin $methodSets) '-Method must not be accepted in the Backend parameter set.'
Assert-True ('Backend' -in $backendUriSets) '-BackendUri must belong to the Backend parameter set.'

foreach ($required in @(
    'Get-WindowsDeviceLinkBackendStatus',
    'Resolve-WindowsDeviceLinkBackendEndpoint',
    'Invoke-WindowsDeviceLinkWebhook',
    'AssociationInDifferentTenant',
    'explicit tenant-move workflow',
    'Complete-WindowsDeviceLinkAssociation',
    'Function-backed cloud state was verified as Associated'
)) {
    Assert-True ($source -match [regex]::Escape($required)) "Function-backed initializer contract is missing '$required'."
}

Assert-True ($source -notmatch "(?s)AssociationInDifferentTenant.*Remove-WindowsDeviceLinkAssociation") 'Initializer must not remove an existing association when the target tenant differs.'

$module = Get-Module WindowsDeviceLink -ErrorAction Stop
$resolved = & $module { Resolve-WindowsDeviceLinkBackendEndpoint -BackendUri 'https://wdl.example.com/api/devicelink' -Route lookup }
Assert-True ([string]$resolved -eq 'https://wdl.example.com/api/devicelink/lookup') 'Backend endpoint resolver returned an unexpected lookup URI.'

$invalidHttpBlocked = $false
try {
    & $module { Resolve-WindowsDeviceLinkBackendEndpoint -BackendUri 'http://wdl.example.com/api/devicelink' -Route lookup } | Out-Null
} catch { $invalidHttpBlocked = $true }
Assert-True $invalidHttpBlocked 'Backend endpoint resolver must reject non-HTTPS URIs.'

$invalidBaseBlocked = $false
try {
    & $module { Resolve-WindowsDeviceLinkBackendEndpoint -BackendUri 'https://wdl.example.com/api' -Route lookup } | Out-Null
} catch { $invalidBaseBlocked = $true }
Assert-True $invalidBaseBlocked "Backend endpoint resolver must require the '/api/devicelink' base path."

Write-Host 'PASS: Function-backed initializer parameter sets, safety boundary and endpoint resolution are valid.'

# Exercise actual catalog, lookup, status, health and initialization code. Only
# external HTTP and local native/identity boundaries are replaced.
& $module {
    function script:Test-WindowsDeviceLinkSupport {
        param($WindowsManagementServicePath)
        if ($PSBoundParameters.ContainsKey('WindowsManagementServicePath')) { throw 'Completion runtime probe must not use the identity DLL override.' }
        switch ($script:LookupFixture.Runtime) {
            'WinPE' { [pscustomobject]@{Supported=$true;Environment='WindowsPE';ActivationMode='DirectDll'} }
            'UnsupportedWindows' { [pscustomobject]@{Supported=$false;Environment='Windows';ActivationMode='RegisteredWinRT'} }
            'UnregisteredWindows' { [pscustomobject]@{Supported=$true;Environment='Windows';ActivationMode='DirectDll'} }
            default { [pscustomobject]@{Supported=$true;Environment='Windows';ActivationMode='RegisteredWinRT'} }
        }
    }
    function script:Get-WindowsDeviceLinkStatusCore {
        param($TimeoutSeconds,$WindowsManagementServicePath,[switch]$Online,$Method,$Environment,$ClientTimeout,$TenantId,$AccessToken)
        $script:LookupFixture.StatusPath=$WindowsManagementServicePath
        [pscustomobject]@{
            PSTypeName='Windows.DeviceLink.Status';Supported=$true;DeviceLinkPresent=$true
            FirmwareChecked=$true;FirmwareVariablesPresent=$script:LookupFixture.Firmware
            CloudChecked=[bool]$Online;AssociationPresent=if($Online){$script:LookupFixture.Present}else{$null}
            AssociationState=if(-not $Online){'NotChecked'}elseif($script:LookupFixture.Present){$script:LookupFixture.CloudState}else{'NotAssociated'}
            AssociationId=if($Online -and $script:LookupFixture.Present){'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'}else{$null}
            TenantId=if($Online){'11111111-1111-1111-1111-111111111111'}else{$null}
            SerialNumber='EXAMPLE-SERIAL';LinkId='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
            Environment=if($script:LookupFixture.Runtime -eq 'WinPE'){'WindowsPE'}else{'Windows'}
            Architecture='AMD64';ActivationMode='RegisteredWinRT'
        }
    }
    function script:Get-WindowsDeviceLink {
        param($TimeoutSeconds,$WindowsManagementServicePath)
        $script:LookupFixture.IdentityPath=$WindowsManagementServicePath
        [pscustomobject]@{PSTypeName='Windows.DeviceLink.Information';SerialNumber='EXAMPLE-SERIAL';DeviceLink='EXAMPLE-PAYLOAD';LinkId='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'}
    }
    function script:Get-WindowsDeviceLinkDeviceCodeToken {
        param($TenantId,$ClientId)
        [pscustomobject]@{TenantId='11111111-1111-1111-1111-111111111111';AccessToken='EXAMPLE-OPAQUE-TOKEN'}
    }
    function script:Invoke-WindowsDeviceLinkGraphRegistration {
        param($InputObject,$AccessToken,$TenantId)
        $script:LookupFixture.Posts++
        $script:LookupFixture.Present=$true
        [pscustomobject]@{Id='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';TenantId=$TenantId;SerialNumber='EXAMPLE-SERIAL';AssociationState='preassociated'}
    }
    function script:Complete-WindowsDeviceLinkAssociation {
        [CmdletBinding(SupportsShouldProcess)]param($TimeoutSeconds)
        $script:LookupFixture.Completions++
        $script:LookupFixture.CompletionTimeout=$TimeoutSeconds
        $script:LookupFixture.Firmware='4/4'
        $script:LookupFixture.CloudState='associated'
        [pscustomobject]@{Changed=$true;Result='AssociatedLocally'}
    }
    function script:Invoke-RestMethod {
        [CmdletBinding()]param($Method,[uri]$Uri,$Headers,$ContentType,$Body,$TimeoutSec)
        if ($Headers['X-WindowsDeviceLink-Key'] -ne 'EXAMPLE-KEY') { throw 'Unexpected fixture API key.' }
        switch ($Uri.AbsolutePath) {
            '/api/devicelink/tenants' {
                if ($Method -ine 'GET') { throw 'Unexpected catalog method.' }
                return [pscustomobject]@{
                    success=$true;apiVersion='1.0';minimumModuleVersion='0.10.0'
                    capabilities=@('TenantCatalog','MultitenantLookup','Reconcile','Offboarding')
                    tenantCount=2;tenants=@(
                        [pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';name='Tenant Alpha'},
                        [pscustomobject]@{tenantId='22222222-2222-2222-2222-222222222222';name='Tenant Beta'}
                    )
                }
            }
            '/api/devicelink/lookup' {
                if ($Method -ine 'GET') { throw 'Unexpected lookup method.' }
                $records=@()
                if ($script:LookupFixture.Present) {
                    $records=@([pscustomobject]@{
                        tenantId='11111111-1111-1111-1111-111111111111';associationId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
                        serialNumber='EXAMPLE-SERIAL';associationState=$script:LookupFixture.CloudState;managedDeviceId=''
                    })
                }
                $response=[pscustomobject]@{
                    success=$true;serialNumber='EXAMPLE-SERIAL';searchedTenantCount=2;successfulTenantCount=2
                    failedTenantCount=0;matchCount=$records.Count;matches=$records;tenantErrors=@();tenants=@(
                        [pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';success=$true;matchCount=$records.Count},
                        [pscustomobject]@{tenantId='22222222-2222-2222-2222-222222222222';success=$true;matchCount=0}
                    )
                }
                switch ($script:LookupFixture.Case) {
                    'SuccessMatchesOnly' { return [pscustomobject]@{success=$true;matches=@()} }
                    'MissingSuccess' { $response.PSObject.Properties.Remove('success') }
                    'StringSuccess' { $response.success='false' }
                    'MissingErrors' { $response.PSObject.Properties.Remove('tenantErrors') }
                    'WrongSearchCount' { $response.searchedTenantCount=1 }
                    'WrongSuccessCount' { $response.successfulTenantCount=1 }
                    'ErrorRows' { $response.tenantErrors=@([pscustomobject]@{tenantId='22222222-2222-2222-2222-222222222222';error='EXAMPLE-ERROR'}) }
                    'FailedTenant' { $response.failedTenantCount=1;$response.successfulTenantCount=1;$response.tenants[1].success=$false }
                    'WrongMatchCount' { $response.matchCount=1 }
                    'WrongRowMatchCount' { $response.tenants[0].matchCount=1 }
                    'DuplicateTenant' { $response.tenants[1].tenantId=$response.tenants[0].tenantId }
                    'MissingCatalogTenant' { $response.tenants=@($response.tenants[0]);$response.searchedTenantCount=1;$response.successfulTenantCount=1 }
                    'WrongSerial' { $response.serialNumber='EXAMPLE-OTHER-SERIAL' }
                    'RecordWrongSerial' { $response.matches[0].serialNumber='EXAMPLE-OTHER-SERIAL' }
                    'RecordEmptyId' { $response.matches[0].associationId=[guid]::Empty.ToString() }
                    'RecordOtherTenant' { $response.matches[0].tenantId='33333333-3333-3333-3333-333333333333' }
                }
                return $response
            }
            '/api/devicelink/preassociate' {
                if ($Method -ine 'POST') { throw 'Unexpected registration method.' }
                $script:LookupFixture.Posts++
                $script:LookupFixture.Present=$true
                return [pscustomobject]@{success=$true;tenantId='11111111-1111-1111-1111-111111111111';associationId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';serialNumber='EXAMPLE-SERIAL';associationState='preassociated'}
            }
            default { throw 'Unexpected transport route; real HTTP is forbidden in this fixture.' }
        }
    }
}
$backendUri=[uri]'https://backend.example.com/api/devicelink'
$secureKey=ConvertTo-SecureString 'EXAMPLE-KEY' -AsPlainText -Force
foreach ($case in @('SuccessMatchesOnly','MissingSuccess','StringSuccess','MissingErrors','WrongSearchCount','WrongSuccessCount','ErrorRows','FailedTenant','WrongMatchCount','WrongRowMatchCount','DuplicateTenant','MissingCatalogTenant','WrongSerial','RecordWrongSerial','RecordEmptyId','RecordOtherTenant')) {
    & $module {
        param($Case)
        $script:LookupFixture=@{Case=$Case;Runtime='Registered';Present=$Case.StartsWith('Record');CloudState='preassociated';Firmware='2/4';Posts=0;Completions=0}
    } $case
    $status=Get-WindowsDeviceLinkStatus -BackendUri $backendUri -BackendApiKey $secureKey
    Assert-True ($status.AssociationState -eq 'Unknown' -and $null -eq $status.AssociationPresent -and $status.AssociationError) "$case must remain indeterminate, not confirmed absent or present."
    $result=Initialize-WindowsDeviceLink -BackendUri $backendUri -BackendApiKey 'EXAMPLE-KEY' -TargetTenantId '11111111-1111-1111-1111-111111111111' -Associate -Confirm:$false
    $counts=& $module { @($script:LookupFixture.Posts,$script:LookupFixture.Completions) }
    Assert-True ($result.Action -eq 'Blocked' -and -not $result.Changed -and $counts[0] -eq 0 -and $counts[1] -eq 0) "$case must block registration and completion before any mutation."
    Write-Host "PASS: malformed Backend lookup / $case remains Unknown and blocks initialization"
}

foreach ($case in @('ValidAbsent','ValidPresent','ValidPresentComplete')) {
    & $module {
        param($Case)
        $script:LookupFixture=@{Case=$Case;Runtime='Registered';Present=($Case -ne 'ValidAbsent');CloudState='preassociated';Firmware='2/4';Posts=0;Completions=0}
    } $case
    $status=Get-WindowsDeviceLinkStatus -BackendUri $backendUri -BackendApiKey $secureKey
    Assert-True (-not $status.AssociationError -and -not $status.AssignedDeviceNameKnown) "$case must accept the old API 1.0 contract without name fields."
    Assert-True ($status.AssociationPresent -eq ($case -ne 'ValidAbsent')) "$case must preserve the correct presence result."
    $parameters=@{BackendUri=$backendUri;BackendApiKey='EXAMPLE-KEY';TargetTenantId=[guid]'11111111-1111-1111-1111-111111111111';Confirm=$false}
    if ($case -eq 'ValidPresentComplete') { $parameters.Associate=$true }
    $result=Initialize-WindowsDeviceLink @parameters
    $counts=& $module { @($script:LookupFixture.Posts,$script:LookupFixture.Completions) }
    Assert-True ($counts[0] -eq [int]($case -eq 'ValidAbsent') -and $counts[1] -eq [int]($case -eq 'ValidPresentComplete')) "$case must preserve the requested legacy registration/completion behavior."
    Assert-True ($result.AfterState -eq $(if($case -eq 'ValidPresentComplete'){'Associated'}else{'Preassociated'})) "$case must report the verified final state."
    Write-Host "PASS: valid legacy Backend lookup / $case preserves existing initialization behavior"
}

foreach ($mode in @('Direct','Backend')) {
    foreach ($case in @('Registered','WinPE','UnsupportedWindows','UnregisteredWindows','WithoutAssociate','WhatIf')) {
        & $module {
            param($Case)
            $runtime=if($Case -in @('WithoutAssociate')){'WinPE'}elseif($Case -eq 'WhatIf'){'Registered'}else{$Case}
            $script:LookupFixture=@{Case='ValidAbsent';Runtime=$runtime;Present=$false;CloudState='preassociated';Firmware='2/4';Posts=0;Completions=0}
        } $case
        $parameters=@{WindowsManagementServicePath='C:\EXAMPLE\Windows.Management.Service.dll';TimeoutSeconds=37;Confirm=$false}
        if ($mode -eq 'Direct') {$parameters.Method='DeviceCode';$parameters.TenantId='11111111-1111-1111-1111-111111111111'}
        else {$parameters.BackendUri=$backendUri;$parameters.BackendApiKey='EXAMPLE-KEY';$parameters.TargetTenantId=[guid]'11111111-1111-1111-1111-111111111111'}
        if ($case -ne 'WithoutAssociate') {$parameters.Associate=$true}
        if ($case -eq 'WhatIf') {$parameters.WhatIf=$true}
        $failure=$null
        $result=$null
        try {$result=Initialize-WindowsDeviceLink @parameters} catch {$failure=$_.Exception.Message}
        $fixture=& $module {$script:LookupFixture.Clone()}
        if ($case -in @('WinPE','UnsupportedWindows','UnregisteredWindows')) {
            Assert-True ($failure -like '*completion requires full Windows*' -and $fixture.Posts -eq 0 -and $fixture.Completions -eq 0) "$mode/$case must reject unsupported completion before cloud mutation."
        }
        elseif ($case -eq 'WhatIf') {
            Assert-True (-not $failure -and -not $result.Changed -and $fixture.Posts -eq 0 -and $fixture.Completions -eq 0) "$mode/WhatIf must not register or complete."
        }
        else {
            Assert-True (-not $failure -and $fixture.Posts -eq 1) "$mode/$case must retain registration with an explicit identity DLL: $failure"
            Assert-True ($fixture.StatusPath -eq $parameters.WindowsManagementServicePath -and $fixture.IdentityPath -eq $parameters.WindowsManagementServicePath) "$mode/$case must preserve the identity/lookup DLL override."
            Assert-True ($fixture.Completions -eq [int]($case -eq 'Registered')) "$mode/$case must use only requested completion."
            if ($case -eq 'Registered') {Assert-True ($fixture.CompletionTimeout -eq 37 -and $result.AfterState -eq 'Associated') "$mode must pass only supported completion arguments and verify the resulting association."}
        }
        Write-Host "PASS: completion runtime and DLL override / $mode / $case"
    }
}
