$script:Arm64RuntimeProbe = $null

function ConvertFrom-WindowsDeviceLinkProbeResult {
    param([int]$ExitCode, [string]$Output, [string]$ErrorText)

    if ($ExitCode -eq 0 -and $Output.Trim() -ceq 'READY ARM64 DirectDll IDeviceLinkUtilities' -and
        [string]::IsNullOrWhiteSpace($ErrorText)) {
        return [pscustomobject]@{ Success = $true; Message = 'ARM64 DeviceLink activation succeeded.' }
    }
    $detail = ($ErrorText -replace '\s+', ' ').Trim()
    if (-not $detail) { $detail = 'No valid activation result. Probe exit 0x{0:X8}.' -f $ExitCode }
    [pscustomobject]@{ Success = $false; Message = $detail.Substring(0, [Math]::Min(400, $detail.Length)) }
}

function Invoke-WindowsDeviceLinkArm64Worker {
    param([string]$Path, [string]$Hash)

    # Keep a native activation fault outside the dashboard. Use the same
    # PowerShell installation and execution policy as the calling session.
    $worker = Join-Path $PSScriptRoot 'WinPE\Test-Arm64Runtime.ps1'
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $PSHOME 'powershell.exe'
    $info.Arguments = '-NoLogo -NoProfile -NonInteractive -STA -File "' + $worker + '"'
    $info.WorkingDirectory = [Environment]::SystemDirectory
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.CreateNoWindow = $true
    $info.EnvironmentVariables['WDL_RUNTIME_PATH'] = $Path
    $info.EnvironmentVariables['WDL_RUNTIME_SHA256'] = $Hash

    $process = [Diagnostics.Process]::Start($info)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(45000)) {
            if (-not $process.HasExited) { $process.Kill() }
            throw 'The ARM64 runtime activation check timed out after 45 seconds.'
        }
        ConvertFrom-WindowsDeviceLinkProbeResult -ExitCode $process.ExitCode -Output $stdout.Result -ErrorText $stderr.Result
    }
    finally { $process.Dispose() }
}

function Invoke-WindowsDeviceLinkArm64Probe {
    param([Parameter(Mandatory)][string]$Path)

    try {
        # The GUI, status and identity calls can check the same file several
        # times per refresh. Reuse only a recent success for identical bytes.
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        try {
            $hash = (Get-FileHash -InputStream $stream -Algorithm SHA256 -ErrorAction Stop).Hash
            if ($hash -notmatch '^[0-9A-F]{64}$') { throw 'Unable to verify the ARM64 runtime contents.' }
            $cached = $script:Arm64RuntimeProbe
            if ($cached -and $cached.Path -ceq $Path -and $cached.Hash -eq $hash -and $cached.Timer.Elapsed.TotalSeconds -lt 15) {
                return $cached.Result
            }
            $script:Arm64RuntimeProbe = $null
            $result = Invoke-WindowsDeviceLinkArm64Worker -Path $Path -Hash $hash
            if ($result.Success) {
                $script:Arm64RuntimeProbe = @{ Path=$Path; Hash=$hash; Timer=[Diagnostics.Stopwatch]::StartNew(); Result=$result }
            }
            return $result
        }
        finally { $stream.Dispose() }
    }
    catch {
        return [pscustomobject]@{ Success = $false; Message = $_.Exception.GetBaseException().Message }
    }
}
