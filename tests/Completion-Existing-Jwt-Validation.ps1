<#
Exercise the production completion function for an existing 4/4 firmware state.
Only device/prerequisite boundaries are mocked. No native device or cloud operation runs.
#>
[CmdletBinding()]
param([string]$ModulePath)

$ErrorActionPreference = 'Stop'
if (-not $ModulePath) { $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1' }
$moduleRoot = Split-Path -Parent (Resolve-Path -LiteralPath $ModulePath).Path
$sourcePath = Join-Path $moduleRoot 'Public\Complete-WindowsDeviceLinkAssociation.ps1'
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw "FAIL: Completion source could not be parsed: $($parseErrors.Message -join '; ')" }
$definition = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Complete-WindowsDeviceLinkAssociation'
}, $true)
if (-not $definition) { throw 'FAIL: Completion function was not found.' }

# Redirect only the native boundary to a counting stub. All production decisions remain intact.
$nativeType = '[WinPEDeviceLink.Native.DeviceLinkManagerClient]'
if (-not $definition.Extent.Text.Contains($nativeType)) { throw 'FAIL: Native completion boundary was not found.' }
$production = [scriptblock]::Create($definition.Extent.Text.Replace($nativeType, '[WindowsDeviceLink.Tests.CompletionNativeBoundary]'))
if (-not ('WindowsDeviceLink.Tests.CompletionNativeBoundary' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
namespace WindowsDeviceLink.Tests {
    public static class CompletionNativeBoundary {
        public static int ConfigureCalls;
        public static object ConfigureRegistered(string deviceLink, int timeout, Action<string> progress) {
            ConfigureCalls++;
            throw new InvalidOperationException("Unexpected native Configure in an existing-association test.");
        }
    }
}
'@
}

$cases = @(
    @{Name='Valid existing association';State='Valid';Present=$true;IdentityMatch=$true;Success=$true},
    @{Name='Existing optional identity-correlation policy';State='Valid';Present=$true;IdentityMatch=$null;Success=$true},
    @{Name='Expired existing JWT';State='Expired';Present=$true;IdentityMatch=$true},
    @{Name='Malformed existing JWT';State='Malformed';Present=$true;IdentityMatch=$null},
    @{Name='Existing JWT identity mismatch';State='Valid';Present=$true;IdentityMatch=$false},
    @{Name='Missing existing JWT';State='NotPresent';Present=$false;IdentityMatch=$null},
    @{Name='Valid state without present JWT';State='Valid';Present=$false;IdentityMatch=$true},
    @{Name='Missing JWT validation result';NoResult=$true}
)
foreach ($case in $cases) {
    & {
        param($case, $production)
        . $production
        $trace = New-Object System.Collections.Generic.List[string]
        [WindowsDeviceLink.Tests.CompletionNativeBoundary]::ConfigureCalls = 0
        function Test-WindowsDeviceLinkSupport {
            $trace.Add('Support')
            [pscustomobject]@{Supported=$true;Environment='Windows';ActivationMode='RegisteredWinRT'}
        }
        function Test-WindowsDeviceLinkPreflight {
            $trace.Add('Preflight')
            [pscustomobject]@{BlockingCount=0;WarningCount=0;Checks=@()}
        }
        function Get-WindowsDeviceLinkFirmwareState {
            $trace.Add('Firmware')
            foreach ($name in @('DeviceLinkId','DeviceLinkJwtCompressed','DeviceLinkJwtLastWrite','DeviceLinkCreationTimeUtc')) {
                [pscustomobject]@{Name=$name;Present=$true}
            }
        }
        function Test-WindowsDeviceLinkAssociationJwt {
            $trace.Add('Jwt')
            if (-not $case.NoResult) {
                [pscustomobject]@{
                    State=$case.State;Present=$case.Present;IdentityMatch=$case.IdentityMatch
                    SignatureValidation='NotPerformed'
                }
            }
        }
        function Get-WindowsDeviceLink {
            param($TimeoutSeconds)
            $trace.Add('Identity')
            [pscustomobject]@{LinkId='11111111-1111-1111-1111-111111111111';DeviceLink='synthetic-device-link'}
        }
        function Reset-WindowsDeviceLinkFirmwareState {
            [CmdletBinding(SupportsShouldProcess=$true)]param()
            $trace.Add('Reset')
            throw 'Unexpected firmware reset.'
        }
        function Remove-WindowsDeviceLinkAssociation {
            [CmdletBinding(SupportsShouldProcess=$true)]param()
            $trace.Add('Delete')
            throw 'Unexpected cloud deletion.'
        }
        function Remove-WindowsDeviceLinkAssociationCore {
            [CmdletBinding(SupportsShouldProcess=$true)]param()
            $trace.Add('Delete')
            throw 'Unexpected cloud deletion.'
        }
        function Restart-Computer {
            [CmdletBinding(SupportsShouldProcess=$true)]param()
            $trace.Add('Reboot')
            throw 'Unexpected reboot.'
        }

        $result = $null
        $failure = $null
        $completionInformation = @()
        try {
            $result = Complete-WindowsDeviceLinkAssociation -Confirm:$false -InformationVariable completionInformation 6>$null
        }
        catch { $failure = $_ }
        if ([WindowsDeviceLink.Tests.CompletionNativeBoundary]::ConfigureCalls -ne 0 -or
            ($trace -join ',') -ne 'Support,Preflight,Firmware,Jwt') {
            throw "FAIL: $($case.Name) performed work beyond read-only JWT verification: $($trace -join ',')."
        }
        if ($case.Success) {
            if ($failure -or -not $result -or $result.Result -ne 'AlreadyComplete' -or
                $result.AlreadyComplete -ne $true -or $result.Changed -ne $false -or
                $result.JwtState -ne 'Valid' -or $result.FirmwareVariablesPresent -ne '4/4' -or
                $result.RetryCount -ne 0 -or $result.CleanupInvoked -ne $false -or $result.RebootInvoked -ne $false) {
                throw "FAIL: $($case.Name) did not return the unchanged valid association: $failure"
            }
        }
        else {
            if (-not $failure -or $result -or $failure.Exception.Message -notmatch 'existing association JWT could not be verified') {
                throw "FAIL: $($case.Name) must report failed existing-JWT verification, without an AlreadyComplete result."
            }
            if (($completionInformation | ForEach-Object { [string]$_.MessageData }) -match 'Existing DeviceLink association is complete') {
                throw "FAIL: $($case.Name) logged successful completion for an invalid JWT."
            }
        }
        Write-Host "PASS: $($case.Name); no Configure, reset, deletion, retry or reboot."
    } $case $production
}
