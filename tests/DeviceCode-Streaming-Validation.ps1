<#
Offline regression tests for the SDK sign-in prompt. The Graph mock checks the
host stream while it is still running, before it would wait for authentication.
#>
[CmdletBinding()]
param([string]$ModulePath)
$ErrorActionPreference = 'Stop'

if (-not $ModulePath) {
    $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1'
}
Remove-Module WindowsDeviceLink -Force -ErrorAction SilentlyContinue
$module = Import-Module (Resolve-Path -LiteralPath $ModulePath).Path -Force -PassThru

& $module {
    $promptText = 'To sign in, open https://example.invalid/devicelogin and enter code TEST-ONLY.'
    $probe = @{ ContextChecks = 0; Calls = 0 }

    function Initialize-WindowsDeviceLinkOnline {}
    function Get-MgContext {
        $probe.ContextChecks++
        [pscustomobject]@{ AuthType = 'Delegated'; TenantId = 'test-tenant' }
    }
    function Connect-MgGraph {
        [CmdletBinding()]
        param($Environment, $ClientTimeout, $Scopes, $ContextScope, [switch]$NoWelcome, [switch]$UseDeviceCode)
        $probe.Calls++
        if (-not $UseDeviceCode) { return 'Interactive result' }
        if (-not $NoWelcome) { throw 'FAIL: The SDK welcome message must be disabled.' }

        Write-Output $promptText
        if ($messages.Count -ne 1 -or $messages[0].Tags -notcontains 'PSHOST' -or
            [string]$messages[0] -ne $promptText) {
            throw 'FAIL: The prompt did not reach the host before the SDK started waiting.'
        }
        [pscustomobject]@{ AccessToken = 'synthetic-result' }
        if ($scenario -eq 'Failure') {
            Write-Error 'Synthetic SDK sign-in failure. Bearer synthetic-secret'
        }
    }

    foreach ($scenario in @('Capture', 'Discard')) {
        $messages = $null
        $probe.ContextChecks = $probe.Calls = 0
        if ($scenario -eq 'Capture') {
            $output = @(Connect-WindowsDeviceLink -UseDeviceCode -InformationVariable messages)
            if ($output.Count) { throw 'FAIL: DeviceCode leaked SDK output into the success stream.' }
        }
        else {
            Connect-WindowsDeviceLink -UseDeviceCode -InformationVariable messages | Out-Null
        }
        if ($messages.Count -ne 1 -or $probe.Calls -ne 1 -or $probe.ContextChecks -ne 1) {
            throw "FAIL: $scenario expected one prompt, one SDK call and one delegated context check."
        }
        Write-Host "PASS: $scenario displays the prompt immediately and only once"
    }

    # Override the test's Stop preference so an unhandled SDK Write-Error
    # would continue to the context check and incorrectly accept a stale session.
    $scenario = 'Failure'
    $messages = $null
    $probe.ContextChecks = $probe.Calls = 0
    $failure = $null
    try { Connect-WindowsDeviceLink -UseDeviceCode -InformationVariable messages -ErrorAction Continue }
    catch { $failure = $_.Exception.Message }
    if ($failure -notlike '*Synthetic SDK sign-in failure*' -or $failure -match 'synthetic-secret' -or
        $probe.ContextChecks -ne 0 -or $probe.Calls -ne 1) {
        throw 'FAIL: A failed SDK sign-in must preserve the safe diagnostic and skip context validation.'
    }
    Write-Host 'PASS: SDK errors stop sign-in and preserve the redacted cause'

    $probe.ContextChecks = $probe.Calls = 0
    $output = @(Connect-WindowsDeviceLink -WarningVariable warnings -WarningAction SilentlyContinue)
    if ($output.Count -ne 1 -or $output[0] -ne 'Interactive result' -or
        $warnings.Count -ne 1 -or [string]$warnings[0] -notlike '*No, this app only*' -or
        $probe.Calls -ne 1 -or $probe.ContextChecks -ne 1) {
        throw 'FAIL: Interactive output, warning or delegated context validation changed.'
    }
    Write-Host 'PASS: Interactive sign-in retains its result and registration warning'
}
