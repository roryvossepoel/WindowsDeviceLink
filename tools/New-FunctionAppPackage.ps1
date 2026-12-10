[CmdletBinding()]
param(
    [string]$SourcePath = (Join-Path $PSScriptRoot '..\function-app'),
    [string]$ManifestPath = (Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1'),
    [string]$OutputRoot = (Join-Path $PSScriptRoot '..\out\function-app')
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression

$source = (Resolve-Path -LiteralPath $SourcePath).Path
$manifest = Import-PowerShellDataFile -LiteralPath $ManifestPath
$baseVersion = ([version]$manifest.ModuleVersion).ToString()
$prerelease = [string]$manifest.PrivateData.PSData.Prerelease
if ($prerelease -and $prerelease -notmatch '^[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*$') {
    throw 'The module prerelease value is not a valid package version suffix.'
}
$releaseVersion = if ([string]::IsNullOrWhiteSpace($prerelease)) { $baseVersion } else { "$baseVersion-$prerelease" }
$outputRootFull = [IO.Path]::GetFullPath($OutputRoot)
$sourcePrefix = $source.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
if ($outputRootFull.Equals($source, [StringComparison]::OrdinalIgnoreCase) -or $outputRootFull.StartsWith($sourcePrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The package output directory must be outside the Function App source directory.'
}

# Only the reviewed deployment files are packaged. Local settings, credentials,
# certificates, native DLLs, logs and other working files are never collected.
$functionNames = @(
    'Get-WindowsDeviceLinkTenants',
    'Lookup-WindowsDeviceLink',
    'Offboard-WindowsDeviceLink',
    'Reconcile-WindowsDeviceLink',
    'Register-WindowsDeviceLink',
    'Set-WindowsDeviceLinkDeviceName'
)
[string[]]$entryPaths = @('host.json', 'profile.ps1', 'requirements.psd1', 'shared/BackendAuth.ps1', 'shared/AssociationOperations.ps1')
foreach ($functionName in $functionNames) {
    $entryPaths += "$functionName/function.json", "$functionName/run.ps1"
}
[Array]::Sort($entryPaths, [StringComparer]::Ordinal)

$contents = @{}
foreach ($relativePath in $entryPaths) {
    $filePath = Join-Path $source $relativePath
    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        throw "Required Function App file is missing: $relativePath"
    }
    $currentPath = $source
    foreach ($segment in $relativePath.Split('/')) {
        $currentPath = Join-Path $currentPath $segment
        if (((Get-Item -LiteralPath $currentPath -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Function App package inputs must not be symbolic links: $relativePath"
        }
    }
    $contents[$relativePath] = [IO.File]::ReadAllBytes($filePath)
}

New-Item -ItemType Directory -Path $outputRootFull -Force | Out-Null
$fileName = "WindowsDeviceLink-FunctionApp-$releaseVersion.zip"
$packagePath = Join-Path $outputRootFull $fileName
$checksumPath = "$packagePath.sha256"
$temporaryPath = Join-Path $outputRootFull ('.package-' + [guid]::NewGuid().ToString('N') + '.zip')
$fixedTimestamp = [DateTimeOffset]::new(2000, 1, 1, 0, 0, 0, [TimeSpan]::Zero)

try {
    $stream = [IO.File]::Open($temporaryPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $true)
        try {
            foreach ($relativePath in $entryPaths) {
                # Stable order, timestamps and attributes make repeat builds comparable.
                # Stored entries avoid compression-version differences between runners.
                $entry = $archive.CreateEntry($relativePath, [IO.Compression.CompressionLevel]::NoCompression)
                $entry.LastWriteTime = $fixedTimestamp
                $entry.ExternalAttributes = 0
                $entryStream = $entry.Open()
                try {
                    [byte[]]$bytes = $contents[$relativePath]
                    $entryStream.Write($bytes, 0, $bytes.Length)
                }
                finally { $entryStream.Dispose() }
            }
        }
        finally { $archive.Dispose() }
    }
    finally { $stream.Dispose() }

    # Validate the actual archive, including its root and every deployed byte.
    $stream = [IO.File]::OpenRead($temporaryPath)
    try {
        $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Read, $true)
        try {
            if ($archive.Entries.Count -ne $entryPaths.Count -or $null -eq $archive.GetEntry('host.json')) {
                throw 'The Function App ZIP does not contain the expected deployment root and file count.'
            }
            foreach ($relativePath in $entryPaths) {
                $entry = $archive.GetEntry($relativePath)
                if ($null -eq $entry) { throw "The Function App ZIP is missing $relativePath." }
                $entryStream = $entry.Open()
                $hashAlgorithm = [Security.Cryptography.SHA256]::Create()
                try {
                    $actualHash = [BitConverter]::ToString($hashAlgorithm.ComputeHash($entryStream))
                    $expectedHash = [BitConverter]::ToString($hashAlgorithm.ComputeHash([byte[]]$contents[$relativePath]))
                    if ($actualHash -ne $expectedHash) { throw "The Function App ZIP content differs from source: $relativePath" }
                }
                finally {
                    $hashAlgorithm.Dispose()
                    $entryStream.Dispose()
                }
            }
        }
        finally { $archive.Dispose() }
    }
    finally { $stream.Dispose() }

    $sha256 = (Get-FileHash -LiteralPath $temporaryPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $checksumText = "$sha256  $fileName`n"
    if ((Test-Path -LiteralPath $packagePath) -and (Get-FileHash -LiteralPath $packagePath -Algorithm SHA256).Hash -ine $sha256) {
        throw 'A different Function App package already exists at the requested versioned path. Choose an empty output directory.'
    }
    if ((Test-Path -LiteralPath $checksumPath) -and [IO.File]::ReadAllText($checksumPath) -cne $checksumText) {
        throw 'A different checksum file already exists at the requested versioned path. Choose an empty output directory.'
    }
    if (-not (Test-Path -LiteralPath $packagePath)) {
        Move-Item -LiteralPath $temporaryPath -Destination $packagePath
    }
    if (-not (Test-Path -LiteralPath $checksumPath)) {
        [IO.File]::WriteAllText($checksumPath, $checksumText, [Text.UTF8Encoding]::new($false))
    }

    Write-Host "Validated Function App package: $fileName ($($entryPaths.Count) deployment files)"
    [pscustomobject]@{
        Version = $releaseVersion
        PackagePath = $packagePath
        ChecksumPath = $checksumPath
        Sha256 = $sha256
        EntryCount = $entryPaths.Count
    }
}
finally {
    if (Test-Path -LiteralPath $temporaryPath) { Remove-Item -LiteralPath $temporaryPath -Force }
}
