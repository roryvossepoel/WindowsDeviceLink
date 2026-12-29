# The module and its isolated WinPE probe must agree on machine types.
function Get-WindowsDeviceLinkHostArchitecture {
    $processArchitecture = $env:PROCESSOR_ARCHITECTURE
    $osArchitecture = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $processArchitecture }
    try {
        $processArchitecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToUpperInvariant()
        $osArchitecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToUpperInvariant()
    }
    catch {
        # Older WinPE .NET images expose only the environment variables.
    }
    if ($processArchitecture -eq 'X64') { $processArchitecture = 'AMD64' }
    if ($osArchitecture -eq 'X64') { $osArchitecture = 'AMD64' }
    [pscustomobject]@{
        ProcessArchitecture = $processArchitecture
        OSArchitecture = $osArchitecture
        Is64BitProcess = [Environment]::Is64BitProcess
    }
}

function Test-WindowsDeviceLinkLocalRuntimeFile {
    param([Parameter(Mandatory)]$File)

    if ($File -isnot [IO.FileInfo] -or $File.Name -ine 'Windows.Management.Service.dll' -or
        $File.FullName.StartsWith('\\') -or ($File.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        return $false
    }
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($File.FullName))
    return $drive.DriveType -ne [IO.DriveType]::Network
}

function Get-WindowsDeviceLinkPeMachine {
    param([Parameter(Mandatory)][string]$Path)

    $stream = $null
    $reader = $null
    try {
        $stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        $reader = New-Object IO.BinaryReader($stream)

        if ($reader.ReadUInt16() -ne 0x5A4D) {
            return [pscustomobject]@{ Machine=$null; Architecture='Unknown'; Error='Missing MZ header.' }
        }

        $stream.Position = 0x3C
        $peOffset = $reader.ReadInt32()
        if ($peOffset -lt 0x40 -or $peOffset -gt ($stream.Length - 6)) {
            return [pscustomobject]@{ Machine=$null; Architecture='Unknown'; Error='Invalid PE header offset.' }
        }

        $stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550) {
            return [pscustomobject]@{ Machine=$null; Architecture='Unknown'; Error='Missing PE signature.' }
        }

        $machine = $reader.ReadUInt16()
        $architecture = switch ($machine) {
            0x8664 { 'AMD64' }
            0xAA64 { 'ARM64' }
            0x014C { 'X86' }
            default { 'Unknown' }
        }

        [pscustomobject]@{
            Machine      = ('0x{0:X4}' -f $machine)
            Architecture = $architecture
            Error        = $null
        }
    }
    catch {
        [pscustomobject]@{ Machine=$null; Architecture='Unknown'; Error=$_.Exception.Message }
    }
    finally {
        if ($reader) { $reader.Dispose() }
        elseif ($stream) { $stream.Dispose() }
    }
}
