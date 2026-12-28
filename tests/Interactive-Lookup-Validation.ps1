# Exercise the packaged public commands with synthetic Graph, BIOS and firmware.
# No Graph SDK, tenant connection or local device mutation is required.
[CmdletBinding()]
param([string]$ModulePath)
$ErrorActionPreference = 'Stop'
if (-not $ModulePath) { $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1' }
Remove-Module WindowsDeviceLink -Force -ErrorAction SilentlyContinue
$module = Import-Module (Resolve-Path -LiteralPath $ModulePath).Path -Force -PassThru

& $module {
    function Initialize-WindowsDeviceLinkOnline {}
    function Test-WindowsDeviceLinkSupport { [pscustomobject]@{ Supported=$false } }
    function Get-WindowsDeviceLinkFirmwareState {}
    function Get-CimInstance { [pscustomobject]@{ SerialNumber='TEST-SERIAL' } }
    function Get-WindowsDeviceLinkDeviceCodeToken { throw 'FAIL: Unexpected device code login.' }
    function Get-MgContext { $probe.Context }
    function Connect-MgGraph {
        [CmdletBinding()]
        param($TenantId,$ClientId,$Scopes,$Environment,$ClientTimeout,$ContextScope,[switch]$NoWelcome,[switch]$UseDeviceCode)
        $probe.Connect++
        if ($UseDeviceCode -or $Environment -ne 'Global' -or $ClientId -ne 'test-client' -or
            $ClientTimeout -ne 39 -or $ContextScope -ne 'Process' -or
            ($probe.Connect -eq 2 -and ($TenantId -ne 'test-tenant' -or $probe.Context))) {
            throw 'FAIL: Changed connection parameters or missing disconnect.'
        }
        if ($probe.Connect -eq 2 -and $case -eq 'cancel') { throw 'Cancelled. Bearer mock-secret' }
        $probe.Context = [pscustomobject]@{
            TenantId='test-tenant'; Account='first@example.invalid'; ClientId=$ClientId
            AuthType='Delegated'; TokenCredentialType='InteractiveBrowser'
            ContextScope=$ContextScope; Environment=$Environment; HomeAccountId='home'
        }
        if ($case -eq 'CurrentUser') { $probe.Context.ContextScope = 'CurrentUser' }
        if ($probe.Connect -eq 2 -and $case -in @('Account','TenantId','ClientId','Environment','HomeAccountId','TokenCredentialType')) {
            $probe.Context.$case = 'changed'
        }
    }
    function Disconnect-MgGraph {
        [CmdletBinding()]
        param()
        $probe.Disconnect++
        if ($case -eq 'disconnect fails') { throw 'Cannot disconnect' }
        $probe.Context = $null
    }
    function Invoke-MgGraphRequest {
        [CmdletBinding()]
        param($Method,$Uri)
        $probe.Requests.Add($Uri)
        if ($Method -ne 'GET') { throw 'FAIL: Unexpected write.' }
        $n = $probe.Requests.Count
        if ($case -eq 'forbidden') { throw 'HTTP 403 Forbidden' }
        if ($case -eq 'changed before disconnect') { $probe.Context.Account = 'other@example.invalid' }
        if ($case -eq 'second page' -and $n -eq 1) { return @{value=@(); '@odata.nextLink'=$nextPage} }
        if ($case -eq 'later failure' -and $n -eq 2) { return @{value=@(); '@odata.nextLink'=$nextPage} }
        if ($n -eq 1 -or $case -in @('twice','later failure') -or ($case -eq 'second page' -and $n -eq 2)) {
            throw 'HTTP/1.1 401 Unauthorized. Bearer mock-secret'
        }
        if ($case -eq 'empty') { return @{value=@()} }
        $item = @{id=$recordId; serialNumber='TEST-SERIAL'; associationState='associated'}
        if ($case -eq 'by id') { return $item }
        return @{value=@($item)}
    }

    $recordId = '11111111-1111-1111-1111-111111111111'
    $nextPage = 'https://graph.microsoft.com/beta/deviceManagement/tenantAssociatedDevices?skiptoken=second'
    $params = @{Method='Interactive'; ClientId='test-client'; ClientTimeout=39; WarningAction='SilentlyContinue'}
    foreach ($case in @('serial','by id','empty','second page','twice','later failure','forbidden',
        'Account','TenantId','ClientId','Environment','HomeAccountId','TokenCredentialType',
        'CurrentUser','changed before disconnect','cancel','disconnect fails')) {
        $probe = @{Connect=0; Disconnect=0; Context=$null; Requests=(New-Object 'System.Collections.Generic.List[string]')}
        $result = $null
        if ($case -eq 'by id') {
            $result = Get-WindowsDeviceLinkAssociation @params -AssociationId $recordId -TenantId 'test-tenant'
        } elseif ($case -in @('serial','second page')) {
            $result = Get-WindowsDeviceLinkAssociation @params -SerialNumber 'TEST-SERIAL'
        } else {
            $result = Get-WindowsDeviceLinkStatus @params -Online
        }
        $calls = $probe.Requests.Count
        $failure = [string]$result.AssociationError
        if ($failure -match 'mock-secret|FAIL:') { throw "FAIL: $case unsafe or unexpected diagnostic." }
        if ($case -in @('by id','serial','empty','second page')) {
            $expected = if ($case -eq 'second page') { 3 } else { 2 }
            if ($calls -ne $expected -or $probe.Connect -ne 2 -or $probe.Disconnect -ne 1 -or
                $probe.Requests[$calls-1] -ne $probe.Requests[$calls-2] -or
                ($case -eq 'second page' -and $probe.Requests[2] -ne $nextPage) -or
                ($case -eq 'empty' -and ($result.AssociationState -ne 'NotAssociated' -or $result.AssociationPresent -ne $false -or $failure)) -or
                ($case -ne 'empty' -and $result.Id -ne $recordId)) {
                throw "FAIL: $case failed to retry the same GET once."
            }
        } else {
            if ($result.AssociationState -ne 'Unknown' -or $null -ne $result.AssociationPresent -or -not $failure) {
                throw "FAIL: $case lost the unknown state."
            }
            if ($case -in @('twice','later failure')) {
                $expected = if ($case -eq 'twice') { 2 } else { 3 }
                if ($calls -ne $expected -or $probe.Connect -ne 2 -or $probe.Disconnect -ne 1 -or
                    $failure -notlike '*401*PIM*DeviceCode*') { throw "FAIL: $case exceeded the per-lookup limit or lost guidance." }
            } elseif ($case -in @('forbidden','changed before disconnect','CurrentUser')) {
                if ($calls -ne 1 -or $probe.Connect -ne 1 -or $probe.Disconnect -ne 0 -or
                    ($case -eq 'forbidden' -and $failure -notlike '*403*permissions*')) { throw "FAIL: $case disturbed the session." }
            } elseif ($case -in @('cancel','disconnect fails')) {
                if ($calls -ne 1 -or $probe.Disconnect -ne 1 -or $failure -notlike '*401*reconnection failed*') {
                    throw "FAIL: $case did not stop safely."
                }
            } elseif ($calls -ne 1 -or $probe.Connect -ne 2 -or $probe.Context -or $failure -notlike '*changed*') {
                throw "FAIL: $case change did not stop the retry or clear the untrusted process session."
            }
        }
        Write-Host "PASS: Interactive lookup / $case"
    }

    foreach ($verb in @('PATCH','DELETE','POST')) {
        $trace = @{Calls=0}
        $send = { $trace.Calls++; throw 'HTTP 401 Unauthorized' }.GetNewClosure()
        $caught = $false
        try {
            switch ($verb) {
                PATCH { Invoke-WindowsDeviceLinkGraphAssignedNamePatch -Uri $nextPage -SdkMode -DeviceName 'TEST-PC' -RequestScript $send }
                DELETE { Invoke-WindowsDeviceLinkGraphDelete -Uri $nextPage -SdkMode -RequestScript $send }
                POST {
                    $device = [pscustomobject]@{PSTypeName='Windows.DeviceLink.Information'; DeviceLink='synthetic'; SerialNumber='TEST-SERIAL'}
                    Invoke-WindowsDeviceLinkGraphRegistration -InputObject $device -AccessToken 'synthetic' -TenantId 'test-tenant' -RequestScript $send
                }
            }
        } catch { $caught = $_.Exception.Message -like '*401*' }
        if (-not $caught -or $trace.Calls -ne 1) { throw "FAIL: $verb must stop at the first unauthorized response." }
        Write-Host "PASS: HTTP 401 never replays $verb"
    }
}
