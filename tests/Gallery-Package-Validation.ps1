[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$builder = Join-Path $PSScriptRoot '..\tools\New-GalleryPackage.ps1'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('WindowsDeviceLink-GalleryPackage-' + [guid]::NewGuid().ToString('N'))

function New-TestModule([string]$Path) {
    New-Item -ItemType Directory -Path $Path -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $Path 'WindowsDeviceLink.psm1'), '# SYNTHETIC-PACKAGE-FIXTURE')
    [IO.File]::WriteAllText((Join-Path $Path 'WindowsDeviceLink.psd1'), "@{ RootModule = 'WindowsDeviceLink.psm1'; ModuleVersion = '0.0.1'; FunctionsToExport = @() }")
    [IO.File]::WriteAllText((Join-Path $Path 'source-marker.txt'), 'SYNTHETIC-SOURCE-PRESERVATION-FIXTURE')
}

try {
    $source = Join-Path $testRoot 'source\WindowsDeviceLink'
    New-TestModule -Path $source
    $sourceMarker = Join-Path $source 'source-marker.txt'
    $originalHash = (Get-FileHash -LiteralPath $sourceMarker -Algorithm SHA256).Hash

    $cases = @(
        @{ Name = 'same source and package'; OutputRoot = (Split-Path -Parent $source) },
        @{ Name = 'package nested in source'; OutputRoot = $source }
    )
    foreach ($case in $cases) {
        $rejected = $false
        try { & $builder -SourcePath $source -OutputRoot $case.OutputRoot | Out-Null }
        catch { $rejected = $_.Exception.Message -like '*must not overlap*' }
        if (-not $rejected) { throw "Overlapping package path was not rejected: $($case.Name)" }
        if (-not (Test-Path -LiteralPath $sourceMarker) -or (Get-FileHash -LiteralPath $sourceMarker -Algorithm SHA256).Hash -ne $originalHash) {
            throw "Source changed while rejecting the output path: $($case.Name)"
        }
    }

    $nestedSource = Join-Path $source 'nested'
    New-TestModule -Path $nestedSource
    $rejected = $false
    try { & $builder -SourcePath $nestedSource -OutputRoot (Split-Path -Parent $source) | Out-Null }
    catch { $rejected = $_.Exception.Message -like '*must not overlap*' }
    if (-not $rejected -or -not (Test-Path -LiteralPath (Join-Path $nestedSource 'source-marker.txt'))) {
        throw 'A package directory containing the module source must be rejected before deletion.'
    }

    $output = Join-Path $testRoot 'safe-output'
    & $builder -SourcePath $nestedSource -OutputRoot $output | Out-Null
    $package = Join-Path $output 'WindowsDeviceLink'
    $staleFile = Join-Path $package 'stale-file.txt'
    [IO.File]::WriteAllText($staleFile, 'SYNTHETIC-OLD-PACKAGE-FILE')
    & $builder -SourcePath $nestedSource -OutputRoot $output | Out-Null
    if (Test-Path -LiteralPath $staleFile) { throw 'Safe repeat builds must still replace an old package.' }
    foreach ($name in @('WindowsDeviceLink.psd1', 'WindowsDeviceLink.psm1', 'source-marker.txt')) {
        $expected = (Get-FileHash -LiteralPath (Join-Path $nestedSource $name) -Algorithm SHA256).Hash
        $actual = (Get-FileHash -LiteralPath (Join-Path $package $name) -Algorithm SHA256).Hash
        if ($expected -ne $actual) { throw "Safe package content differs from source: $name" }
    }
    Write-Host 'PASS: Gallery packaging rejects overlapping source/output trees before deletion and preserves safe repeat builds.'
}
finally {
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}
