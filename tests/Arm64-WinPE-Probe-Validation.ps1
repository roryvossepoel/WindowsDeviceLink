# Exercise the staged ARM64 worker contract without running a native DLL.
[CmdletBinding()]
param([string]$ModulePath = $env:WDL_MODULE_PATH)
$ErrorActionPreference = 'Stop'
if (-not $ModulePath) { $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1' }
$moduleRoot = Split-Path -Parent (Resolve-Path -LiteralPath $ModulePath).Path
$worker = Join-Path $moduleRoot 'Private\WinPE\Test-Arm64Runtime.ps1'
$runner = Join-Path $moduleRoot 'Private\Invoke-WindowsDeviceLinkArm64Probe.ps1'
$errors = $null
[void][Management.Automation.Language.Parser]::ParseFile($worker,[ref]$null,[ref]$errors)
if ($errors.Count) { throw $errors[0] }
$workerSource = [IO.File]::ReadAllText($worker)
if ($workerSource -match 'GetDeviceLink\(|ExportCsv\(|ConfigureDeviceLinkAsync|Connect-MgGraph' -or
    [IO.File]::ReadAllText($runner) -match '-ExecutionPolicy') {
    throw 'The worker must honor the caller policy and only test activation.'
}

. $runner
$pass = 'READY ARM64 DirectDll IDeviceLinkUtilities'
foreach ($case in @(
    @{ Code=0; Text=$pass; Ready=$true },
    @{ Code=0; Text='' },
    @{ Code=0; Text="unexpected output`n$pass" },
    @{ Code=0; Text=$pass; Detail='A policy failure' },
    @{ Code=1; Text=$pass },
    @{ Code=-1073741819; Text=''; Match='0xC0000005' },
    @{ Code=1; Text=''; Detail='LoadLibraryEx failed (Win32 126)'; Match='Win32 126' }
)) {
    $probe = ConvertFrom-WindowsDeviceLinkProbeResult -ExitCode $case.Code -Output $case.Text -ErrorText $case.Detail
    if ($probe.Success -ne [bool]$case.Ready -or ($case.Match -and $probe.Message -notmatch $case.Match)) {
        throw "Unexpected worker result for exit $($case.Code). $($probe.Message)"
    }
}
Write-Host 'PASS: ARM64 worker rejects silent exits, extra output, crashes and script errors.'

$script:calls = 0
function Invoke-WindowsDeviceLinkArm64Worker {
    param([string]$Path, [string]$Hash)
    $script:calls++
    if ($Hash -ne (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash) { throw 'Wrong worker hash.' }
    if ($script:calls -eq 1) { throw 'First launch failed' }
    [pscustomobject]@{ Success=$true; Message='Verified fixture' }
}
$temp = [IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllText($temp,'first')
    $failure = Invoke-WindowsDeviceLinkArm64Probe -Path $temp
    if ($failure.Success -or $failure.Message -notmatch 'First launch failed') { throw "Expected a launch error. $($failure.Message)" }
    foreach ($attempt in 1,2) {
        $success = Invoke-WindowsDeviceLinkArm64Probe -Path $temp
        if (-not $success.Success -or $script:calls -ne 2) { throw "Probe reuse failed. $($success.Message)" }
    }
    [IO.File]::WriteAllText($temp,'other')
    $changed = Invoke-WindowsDeviceLinkArm64Probe -Path $temp
    if (-not $changed.Success -or $script:calls -ne 3) { throw 'Changed DLL must be checked again.' }
}
finally { [IO.File]::Delete($temp) }
Write-Host 'PASS: ARM64 worker rechecks changed content and never caches failures.'

# Even a fully ready WinPE runtime must stop before enrollment or tenant writes.
. (Join-Path $moduleRoot 'Public\Complete-WindowsDeviceLinkAssociation.ps1')
. (Join-Path $moduleRoot 'Public\Test-WindowsDeviceLinkDiscovery.ps1')
. (Join-Path $moduleRoot 'Private\Initialize-WindowsDeviceLinkCore.ps1')
. (Join-Path $moduleRoot 'Public\Initialize-WindowsDeviceLink.ps1')
function Test-WindowsDeviceLinkSupport {
    [pscustomobject]@{ Supported=$true; Environment='WindowsPE'; Architecture='ARM64'; ActivationMode='DirectDll' }
}
foreach ($operation in @(
    { Test-WindowsDeviceLinkDiscovery },
    { Complete-WindowsDeviceLinkAssociation -WhatIf },
    { Initialize-WindowsDeviceLink -Method DeviceCode -Associate -WhatIf },
    { Initialize-WindowsDeviceLink -BackendUri 'https://example.invalid' -BackendApiKey 'test' -TargetTenantId ([guid]::NewGuid()) -Associate -WhatIf }
)) {
    try { & $operation; throw 'Unexpected WinPE completion.' }
    catch { if ($_.Exception.Message -notmatch 'requires full Windows') { throw } }
}
Write-Host 'PASS: ARM64 WinPE refuses explicit completion in CLI, Direct and Backend initialization.'

# Supplying a previously read identity to Export must not bypass readiness.
. (Join-Path $moduleRoot 'Public\Export-WindowsDeviceLinkCsv.ps1')
function Get-WindowsDeviceLinkHostArchitecture {
    [pscustomobject]@{ ProcessArchitecture='ARM64'; OSArchitecture='ARM64'; Is64BitProcess=$true }
}
function Test-WindowsDeviceLinkSupport {
    param([string]$WindowsManagementServicePath)
    if ($WindowsManagementServicePath -ne $testIdentity.DllPath) { throw 'Unexpected export runtime.' }
    [pscustomobject]@{ Supported=$false; Environment='WindowsPE'; Reason='Rejected test DLL.' }
}
$testIdentity = [pscustomobject]@{
    PSTypeName='Windows.DeviceLink.Information'
    ActivationMode='DirectDll'
    DllPath='Missing-Windows.Management.Service.dll'
}
$destination = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
try {
    $testIdentity | Export-WindowsDeviceLinkCsv -DestinationPath $destination
    throw 'Unexpected native CSV export.'
}
catch { if ($_.Exception.Message -notmatch 'Rejected test DLL') { throw } }
finally { if ([IO.Directory]::Exists($destination)) { [IO.Directory]::Delete($destination,$true) } }
Write-Host 'PASS: ARM64 CSV export revalidates the runtime selected by a piped identity.'
