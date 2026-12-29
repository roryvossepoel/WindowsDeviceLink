# Exercise the packaged public functions against synthetic PE headers. Never load a
# native runtime, launch a worker, or touch a real DeviceLink identity in CI.
[CmdletBinding()]
param([string]$ModulePath = $env:WDL_MODULE_PATH)
$ErrorActionPreference = 'Stop'
if (-not $ModulePath) { $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1' }
$moduleRoot = Split-Path -Parent (Resolve-Path -LiteralPath $ModulePath).Path

class ArchitectureProbeDouble {
    static [string[]]$Calls = @()
    static [hashtable] Test([string]$path) {
        [ArchitectureProbeDouble]::Calls += 'DirectDll'
        return @{ Success = $true; Message = 'AMD64 test activation' }
    }
    static [hashtable] TestRegistered() {
        [ArchitectureProbeDouble]::Calls += 'RegisteredWinRT'
        return @{ Success = $true; Message = 'Registered test activation' }
    }
}

# Keep the real PE parser, path selection and diagnostics. Replace only the
# native type so even an accidental fall-through to an unsafe route is observable.
. (Join-Path $moduleRoot 'Private\Get-WindowsDeviceLinkRuntimeInfo.ps1')
$actualHost = Get-WindowsDeviceLinkHostArchitecture
if ($actualHost.Is64BitProcess -ne [Environment]::Is64BitProcess) { throw 'Incorrect PowerShell process bitness.' }
if ('System.Runtime.InteropServices.RuntimeInformation' -as [type]) {
    $expectedProcess = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString() -replace '^X64$', 'AMD64'
    $expectedOS = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString() -replace '^X64$', 'AMD64'
    if ($actualHost.ProcessArchitecture -ne $expectedProcess -or $actualHost.OSArchitecture -ne $expectedOS) {
        throw 'PowerShell process or OS architecture differs from RuntimeInformation.'
    }
}

function New-TestImage([string]$Folder, [int]$Machine, [string]$Name = 'Windows.Management.Service.dll') {
    $directory = [IO.Directory]::CreateDirectory((Join-Path $root $Folder))
    $path = Join-Path $directory.FullName $Name
    $bytes = New-Object byte[] 256
    [BitConverter]::GetBytes([uint16]0x5A4D).CopyTo($bytes, 0)
    [BitConverter]::GetBytes([int]0x80).CopyTo($bytes, 0x3C)
    [BitConverter]::GetBytes([int]0x4550).CopyTo($bytes, 0x80)
    [BitConverter]::GetBytes([uint16]$Machine).CopyTo($bytes, 0x84)
    [IO.File]::WriteAllBytes($path, $bytes)
    $path
}

function Assert-Route {
    param(
        [string]$Case, [string]$Path = $arm, [string]$Process = 'ARM64', [string]$OS = 'ARM64',
        [string]$Route = '', [string]$State, [string]$Signature = 'Valid',
        [string]$Signer = 'CN=Microsoft Windows, O=Microsoft Corporation, C=US',
        [switch]$FullWindows, [switch]$DefaultPath, [switch]$ProbeFailure, [switch]$Process32
    )
    foreach ($name in 'Test-WindowsDeviceLinkRuntime','Test-WindowsDeviceLinkSupport') {
        $source = [IO.File]::ReadAllText((Join-Path $moduleRoot "Public\$name.ps1"))
        . ([scriptblock]::Create($source.Replace('[WinPEDeviceLink.Native.DeviceLinkClient]', '[ArchitectureProbeDouble]')))
    }

    function Test-Path {
        param([string]$LiteralPath)
        if ($LiteralPath -eq 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') { return $routeFixture.WinPE }
        Microsoft.PowerShell.Management\Test-Path @PSBoundParameters
    }
    function Get-WindowsDeviceLinkHostArchitecture { [pscustomobject]$routeFixture.HostInfo }
    function Get-AuthenticodeSignature {
        [CmdletBinding()]param([string]$LiteralPath)
        if ($routeFixture.Signature -eq 'Unavailable') { throw 'Signature inspection unavailable in test image.' }
        [pscustomobject]@{
            Status = $routeFixture.Signature
            SignerCertificate = [pscustomobject]@{ Subject = $routeFixture.Signer }
        }
    }
    function Invoke-WindowsDeviceLinkArm64Probe {
        param([string]$Path)
        [ArchitectureProbeDouble]::Calls += 'Arm64Worker'
        if ($Path -ne $routeFixture.Path) { throw 'Unexpected ARM64 worker path.' }
        if ($routeFixture.ProbeFailure) { return @{ Success = $false; Message = 'LoadLibraryEx failed (Win32 126)' } }
        @{ Success = $true; Message = 'Isolated ARM64 test activation' }
    }

    $routeFixture = @{
        HostInfo = @{ ProcessArchitecture = $Process; OSArchitecture = $OS; Is64BitProcess = -not $Process32 }
        WinPE = -not $FullWindows
        Path = $Path
        Signature = $Signature
        Signer = $Signer
        ProbeFailure = $ProbeFailure
    }
    $expected = $Route -ne '' -and -not $ProbeFailure
    $source = if (-not $DefaultPath) { 'Explicit' } elseif ($FullWindows) { 'System' } else { 'Bundled' }
    $arguments = @{}
    if (-not $DefaultPath) { $arguments.WindowsManagementServicePath = $Path }
    [ArchitectureProbeDouble]::Calls = @()
    $runtime = Test-WindowsDeviceLinkRuntime -DllPath $Path
    if (($runtime.Ready -ne $expected) -or ($runtime.LoadActivationSucceeded -ne $expected) -or
        ($State -and $runtime.State -ne $State) -or ([ArchitectureProbeDouble]::Calls -join ',') -ne $Route) {
        throw "$Case runtime returned $($runtime.State), calls [$([ArchitectureProbeDouble]::Calls)], $($runtime.BlockingReason)"
    }
    [ArchitectureProbeDouble]::Calls = @()
    $support = Test-WindowsDeviceLinkSupport @arguments
    if ($support.Supported -ne $expected -or $support.DllSource -ne $source -or
        ($support.DllPath -ne $Path) -or ([ArchitectureProbeDouble]::Calls -join ',') -ne $Route) {
        throw "$Case support returned $($support.Supported), source $($support.DllSource), calls [$([ArchitectureProbeDouble]::Calls)], $($support.Reason)"
    }
    if ($Process -eq 'AMD64' -and $OS -eq 'ARM64' -and
        ($runtime.BlockingReason -notmatch 'emulat' -or $support.Reason -notmatch 'emulat')) {
        throw "$Case lacks emulation guidance."
    }
    if ($expected) {
        $mode = if ($FullWindows) { 'RegisteredWinRT' } else { 'DirectDll' }
        if ($runtime.State -ne 'Ready' -or $runtime.ActivationMode -ne $mode -or $support.ActivationMode -ne $mode) {
            throw "$Case returned an incorrect activation mode or readiness state."
        }
        if ($Signature -ne 'Valid' -and (-not $runtime.SignatureNote -or -not $support.Warning)) {
            throw "$Case lost its signature warning."
        }
    }
    elseif (-not $runtime.BlockingReason -or -not $support.Reason) { throw "$Case lacks failure diagnostics." }
    Write-Host "PASS: $Case"
}

$root = Join-Path ([IO.Path]::GetTempPath()) ('wdl-arch-' + [guid]::NewGuid().ToString('N'))
$originalRoot = $env:SystemRoot
try {
    $arm = New-TestImage 'ARM64 test' 0xAA64
    $amd = New-TestImage 'AMD64 test' 0x8664
    $script:BundledWindowsManagementServicePath = New-TestImage Runtime 0xAA64
    $wrongName = New-TestImage Other 0xAA64 'other.dll'
    $invalid = New-TestImage Invalid 0xAA64
    [IO.File]::WriteAllBytes($invalid, [byte[]]@(0,0))
    Assert-Route 'ARM64 explicit' -Route Arm64Worker
    Assert-Route 'ARM64 Runtime folder' -Route Arm64Worker -DefaultPath -Path $script:BundledWindowsManagementServicePath
    Assert-Route 'ARM64 missing runtime' -Path (Join-Path $root 'missing.dll') -State RuntimeMissing
    Assert-Route 'ARM64 malformed PE' -Path $invalid -State WrongArchitecture
    Assert-Route 'ARM64 with AMD64 DLL' -Path $amd -State WrongArchitecture
    Assert-Route 'ARM64 with renamed DLL' -Path $wrongName
    Assert-Route 'AMD64 emulation on ARM64' -Process AMD64 -Path $amd -State UnsupportedHostArchitecture
    Assert-Route '32-bit process' -Process32 -State UnsupportedHostArchitecture
    Assert-Route 'ARM64 process on mismatched OS' -OS AMD64 -State UnsupportedHostArchitecture
    Assert-Route 'ARM64 worker error' -ProbeFailure -Route Arm64Worker -State DependencyMissing
    Assert-Route 'ARM64 foreign signer' -Signer 'CN=Microsoft Windows, O=Example'
    foreach ($status in 'HashMismatch','NotTrusted') { Assert-Route "ARM64 rejects $status" -Signature $status }
    foreach ($status in 'NotSigned','Unavailable','UnknownError') { Assert-Route "ARM64 warns on $status" -Signature $status -Route Arm64Worker }
    Assert-Route 'AMD64 WinPE' -OS AMD64 -Process AMD64 -Path $amd -Route DirectDll

    $env:SystemRoot = $root
    $systemDll = New-TestImage System32 0xAA64
    Assert-Route 'ARM64 full Windows system runtime' -FullWindows -DefaultPath -Path $systemDll -Route RegisteredWinRT
    Assert-Route 'ARM64 full Windows explicit DLL' -FullWindows -State InspectionOnly
    Assert-Route 'AMD64 emulation on full ARM64 Windows' -FullWindows -Process AMD64 -Path $amd -State UnsupportedHostArchitecture
    $systemDll = New-TestImage System32 0x8664
    Assert-Route 'AMD64 full Windows system runtime' -OS AMD64 -Process AMD64 -FullWindows -DefaultPath -Path $systemDll -Route RegisteredWinRT
}
finally {
    $env:SystemRoot = $originalRoot
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root, $true) }
}

& (Join-Path $PSScriptRoot 'Arm64-WinPE-Probe-Validation.ps1') -ModulePath $ModulePath
