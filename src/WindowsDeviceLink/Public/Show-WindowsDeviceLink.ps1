function Show-WindowsDeviceLink {
    <#
    .SYNOPSIS
    Opens the WindowsDeviceLink operator dashboard.

    .DESCRIPTION
    Opens a compact Windows 11 Settings-inspired WinForms dashboard on Windows 11 and supported Windows PE environments.

    The GUI focuses on inspecting Device Association state, onboarding, and offboarding.
    Lifecycle actions share the same implementations as the WindowsDeviceLink CLI.

    To remove an individual Autopilot assignment, erase the verified name, choose
    Clear name and confirm. This keeps the current Windows and Intune device names.

    Run from an elevated Windows PowerShell session. In Direct Interactive or DeviceCode mode,
    Reset local is available without sign-in or a cloud check after explicit
    confirmation. It changes local DeviceLink firmware only, not cloud registration.

    Interactive authentication is the default on full Windows. Windows PE defaults to DeviceCode because Interactive browser authentication is unavailable there. Use -Method and the corresponding authentication parameters to select another supported authentication flow.

    Use -Configuration with a JSON file, trusted HTTPS URL, or inline JSON.
    One configured tenant is shown as a fixed name; multiple tenants use a selector.
    Tenant clientId overrides the shared clientId; omitted client IDs use the standard client.
    Configuration cannot be combined with Backend mode, TenantId or ClientId parameters.

    Backend mode retrieves its authoritative tenant catalog from the Function App.
    The dashboard presents device, local-association, and cloud-association state in
    one view. Pre-associate performs the complete guarded assignment workflow; diagnostic,
    export, recovery, and offboarding actions remain available below it.

    .PARAMETER ScalePercent
    Optional dashboard scale on Windows 11 (100-300). The default follows the
    window DPI. The layout may reduce this scale to fit a narrow work area.
    This parameter has no effect on WinPE or the Windows display settings.

    .EXAMPLE
    Show-WindowsDeviceLink

    .EXAMPLE
    Show-WindowsDeviceLink -Method DeviceCode

    .EXAMPLE
    Show-WindowsDeviceLink -Configuration 'E:\Config\devicelink.json'

    .EXAMPLE
    Show-WindowsDeviceLink -Configuration 'https://config.example.com/devicelink.json'
    #>
    [CmdletBinding()]
    param(
        [ValidateSet(
            'DeviceCode','Interactive'
        )]
        [string]$Method,
        [ValidateNotNullOrEmpty()]
        [string]$TenantId,
        [ValidateNotNullOrEmpty()]
        [string]$Configuration,
        [ValidateNotNullOrEmpty()]
        [string]$ClientId,
        [ValidateNotNullOrEmpty()]
        [string]$Environment = 'Global',
        [ValidateRange(1,600)]
        [double]$ClientTimeout = 100,
        [ValidateNotNullOrEmpty()]
        [string]$WindowsManagementServicePath,
        [ValidateNotNull()]
        [uri]$BackendUri,
        [ValidateNotNull()]
        [securestring]$BackendApiKey,
        [ValidateSet('Simple','Advanced')]
        [string]$ViewMode = 'Simple',
        [ValidateRange(5,600)]
        [int]$TimeoutSeconds = 120,
        [ValidateRange(100,300)]
        [int]$ScalePercent
    )

    # Stop before configuration retrieval, firmware access, or dashboard startup.
    if (-not (Test-WindowsDeviceLinkElevation)) {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        [void][System.Windows.Forms.MessageBox]::Show(
            "WindowsDeviceLink requires administrator rights to read and manage local DeviceLink state.`n`nClose this session, open Windows PowerShell using 'Run as administrator', and run Show-WindowsDeviceLink again.",
            'WindowsDeviceLink - Administrator rights required',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        return
    }

    $outerBoundParameters = @{}
    foreach ($key in $PSBoundParameters.Keys) {
        $outerBoundParameters[$key] = $PSBoundParameters[$key]
    }

    $isWinPE = Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
    $backendMode = $outerBoundParameters.ContainsKey('BackendUri') -or $outerBoundParameters.ContainsKey('BackendApiKey')
    if ($backendMode -and (-not $outerBoundParameters.ContainsKey('BackendUri') -or -not $outerBoundParameters.ContainsKey('BackendApiKey'))) {
        throw '-BackendUri and -BackendApiKey must be supplied together.'
    }
    if ($outerBoundParameters.ContainsKey('Configuration') -and
        ($backendMode -or $outerBoundParameters.ContainsKey('TenantId') -or $outerBoundParameters.ContainsKey('ClientId'))) {
        throw '-Configuration cannot be combined with Backend mode, -TenantId or -ClientId. Put Direct tenant/client choices in the configuration.'
    }
    # Validate before creating a window or making any authentication request.
    # Capture the complete conditional output as an array. An array inside the if
    # branch is enumerated again, leaving one tenant as a scalar on PowerShell 5.1.
    $configuredTenants = @(
        if ($outerBoundParameters.ContainsKey('Configuration')) {
            Read-WindowsDeviceLinkConfiguration -Configuration $Configuration
        }
    )

    if ($backendMode -and $outerBoundParameters.ContainsKey('Method')) {
        throw 'Backend mode performs Graph operations through the Function App; do not combine it with -Method.'
    }
    if (-not $backendMode -and -not $outerBoundParameters.ContainsKey('Method')) {
        $Method = if ($isWinPE) { 'DeviceCode' } else { 'Interactive' }
    }

    if ($isWinPE -and $Method -eq 'Interactive') {
        throw 'Interactive authentication is not available in Windows PE. Use -Method DeviceCode or Backend mode.'
    }
    $usesInteractiveUserAuthentication = -not $backendMode -and $Method -in @('Interactive','DeviceCode')

    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    Add-Type -AssemblyName System.Drawing -ErrorAction Stop
    [System.Windows.Forms.Application]::EnableVisualStyles()

    # Multiple copies can be loaded. Identify the one that owns this command.
    $loadedModule = $MyInvocation.MyCommand.Module
    $baseVersion = if ($loadedModule) { $loadedModule.Version.ToString() } else { 'unknown' }
    $prerelease = $null
    if ($loadedModule -and $loadedModule.PrivateData -and $loadedModule.PrivateData.PSData) {
        $prerelease = [string]$loadedModule.PrivateData.PSData.Prerelease
    }
    $displayVersion = if ([string]::IsNullOrWhiteSpace($prerelease)) { $baseVersion } else { "$baseVersion-$prerelease" }

    function Get-GuiWinPeScale {
        param([double]$Dpi, [int]$Width, [int]$Height)

        # Leave enough room for both cards, the action rows and the activity log.
        # On small displays keep the 96 DPI design legible and allow vertical scrolling.
        $fit = [Math]::Min(($Width - 24) / 1024.0, ($Height - 12) / 800.0)
        [Math]::Max(1.0, [Math]::Min($Dpi / 96.0, $fit))
    }

    function Get-GuiDesktopSizing {
        param([double]$Dpi, [int]$Width, [int]$Height)

        # Both dimensions and DPI must be in the coordinate space exposed to
        # this PowerShell host. A DPI-virtualized process already reports 96.
        # Fit the minimum window width. Short screens can scroll vertically.
        $factor = [Math]::Max(1.0, [Math]::Min($Dpi / 96.0, ($Width - 32) / 820.0))
        [pscustomobject]@{
            Scale = $factor
            Width = [Math]::Min([int](1080 * $factor), $Width - 32)
            Height = [Math]::Min([int](820 * $factor), $Height - 40)
        }
    }

    function Get-GuiWindowDpi {
        param([IntPtr]$WindowHandle)
        # Isolate this type from the existing native DeviceLink types. An older
        # module may already have loaded those in the same PowerShell session.
        $windowDpi = 0
        $systemDpi = 0
        try {
            if (-not ('WindowsDeviceLink.Display.NativeDpi' -as [type])) {
                Add-Type -Namespace WindowsDeviceLink.Display -Name NativeDpi -ErrorAction Stop -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll", ExactSpelling = true)]
public static extern uint GetDpiForWindow(System.IntPtr hwnd);
[System.Runtime.InteropServices.DllImport("user32.dll", ExactSpelling = true)]
public static extern uint GetDpiForSystem();
'@
            }
            $windowDpi = [int][WindowsDeviceLink.Display.NativeDpi]::GetDpiForWindow($WindowHandle)
            if ($windowDpi -le 0) {
                $systemDpi = [int][WindowsDeviceLink.Display.NativeDpi]::GetDpiForSystem()
            }
        }
        catch {
            # Dynamic compilation or the Windows API may be unavailable.
            Write-Verbose ('Window DPI unavailable. ' + $_.Exception.Message)
        }
        [pscustomobject]@{ Window=$windowDpi; System=$systemDpi }
    }

    function Resolve-GuiDpi {
        param([int]$WindowDpi, [int]$SystemDpi, [double]$GraphicsDpi, [int]$ScalePercent)
        # A valid 96 from GetDpiForWindow can mean DPI virtualization. Never
        # take the maximum of unrelated sources or apply a second multiplier.
        if ($WindowDpi -gt 0) { $dpi = $WindowDpi; $source = 'GetDpiForWindow' }
        elseif ($SystemDpi -gt 0) { $dpi = $SystemDpi; $source = 'GetDpiForSystem' }
        elseif ($GraphicsDpi -gt 0) { $dpi = $GraphicsDpi; $source = 'Graphics' }
        else { $dpi = 96; $source = 'Default' }
        $effectiveDpi = if ($ScalePercent) { 96.0 * $ScalePercent / 100.0 } else { $dpi }
        [pscustomobject]@{ Detected=$dpi; Source=$source; Effective=$effectiveDpi }
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = if ([string]::IsNullOrWhiteSpace($prerelease)) { "WindowsDeviceLink $displayVersion" } else { "WindowsDeviceLink $displayVersion (Preview)" }
    # Keep sizing local to this form. Never change the PowerShell host DPI mode.
    $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $graphics = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    try { $graphicsDpi = [double]$graphics.DpiX }
    finally { $graphics.Dispose() }
    if ($isWinPE) {
        $workingArea = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $form.StartPosition = 'CenterScreen'
        $displayDpi = $graphicsDpi
        $layoutScale = Get-GuiWinPeScale -Dpi $displayDpi -Width $workingArea.Width -Height $workingArea.Height
        $targetWidth = [Math]::Min([int](1080 * $layoutScale),$workingArea.Width - 24)
        $targetHeight = [Math]::Min([int](800 * $layoutScale),$workingArea.Height - 12)
    } else {
        $workingArea = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position).WorkingArea
        $form.StartPosition = 'Manual'
        # Create the handle on the intended monitor before reading its DPI.
        $centerX = $workingArea.Left + [int]($workingArea.Width / 2)
        $centerY = $workingArea.Top + [int]($workingArea.Height / 2)
        $form.Location = [System.Drawing.Point]::new(($centerX - [int]($form.Width / 2)),($centerY - [int]($form.Height / 2)))
        $nativeDpi = Get-GuiWindowDpi -WindowHandle $form.Handle
        $dpiInfo = Resolve-GuiDpi -WindowDpi $nativeDpi.Window -SystemDpi $nativeDpi.System -GraphicsDpi $graphicsDpi -ScalePercent $ScalePercent
        $displayDpi = $dpiInfo.Effective
        $sizing = Get-GuiDesktopSizing -Dpi $displayDpi -Width $workingArea.Width -Height $workingArea.Height
        $layoutScale = $sizing.Scale
        $targetWidth = $sizing.Width
        $targetHeight = $sizing.Height
        $form.Location = [System.Drawing.Point]::new(($centerX - [int]($targetWidth / 2)),($centerY - [int]($targetHeight / 2)))
    }
    $form.Size = [System.Drawing.Size]::new($targetWidth,$targetHeight)
    $form.MinimumSize = [System.Drawing.Size]::new(
        [Math]::Min($targetWidth,[int](820 * $layoutScale)),
        [Math]::Min($targetHeight,[int](620 * $layoutScale))
    )
    $form.BackColor = [System.Drawing.Color]::FromArgb(243,243,243)

    $formIcon = $null
    if ($loadedModule -and -not [string]::IsNullOrWhiteSpace([string]$loadedModule.ModuleBase)) {
        $iconPath = Join-Path ([string]$loadedModule.ModuleBase) 'Assets\WindowsDeviceLink.ico'
        if (Test-Path -LiteralPath $iconPath) {
            try {
                $formIcon = [System.Drawing.Icon]::new($iconPath)
                $form.Icon = $formIcon
            }
            catch {
                # An icon is cosmetic and must never block the operator workflow.
                $formIcon = $null
            }
        }
    }

    $content = New-Object System.Windows.Forms.Panel
    $content.Dock = [System.Windows.Forms.DockStyle]::Fill
    $content.AutoScroll = $false
    $content.BackColor = $form.BackColor
    $form.Controls.Add($content)

    $toolTip = New-Object System.Windows.Forms.ToolTip
    $toolTip.AutoPopDelay = 10000
    $toolTip.InitialDelay = 400
    $toolTip.ReshowDelay = 200
    $toolTip.ShowAlways = $true

    $colorCardAccent = [System.Drawing.Color]::FromArgb(86,94,102)
    $colorCardTint = [System.Drawing.Color]::FromArgb(248,249,250)

    function New-GuiFont {
        param(
            [string]$Family,
            [float]$Size = 9,
            [System.Drawing.FontStyle]$Style = [System.Drawing.FontStyle]::Regular
        )

        $resolvedFamily = if (-not [string]::IsNullOrWhiteSpace($Family)) {
            $Family
        }
        elseif ($Style -eq [System.Drawing.FontStyle]::Regular) {
            'Tahoma'
        }
        else {
            'Segoe UI'
        }

        $pixelSize = [single]($Size * (96.0 / 72.0) * $layoutScale)
        return [System.Drawing.Font]::new($resolvedFamily,$pixelSize,$Style,[System.Drawing.GraphicsUnit]::Pixel)
    }

    function New-Card {
        param(
            [string]$Title,
            [int]$X,
            [int]$Y,
            [int]$Width,
            [int]$Height
        )

        $panel = New-Object System.Windows.Forms.Panel
        $panel.Location = [System.Drawing.Point]::new($X,$Y)
        $panel.Size = [System.Drawing.Size]::new($Width,$Height)
        $panel.BackColor = [System.Drawing.Color]::White
        $panel.BorderStyle = [System.Windows.Forms.BorderStyle]::None
        $content.Controls.Add($panel)

        if ($Title) {
            $label = New-Object System.Windows.Forms.Label
            $label.Text = $Title
            $label.Font = New-GuiFont -Size 10 -Style Bold
            $label.Location = [System.Drawing.Point]::new(14,9)
            # A fixed single-line band leaves a gap before the first value.
            $label.Size = [System.Drawing.Size]::new(280,23)
            $panel.Controls.Add($label)
        }

        $panel
    }

    function New-ValuePair {
        param(
            [System.Windows.Forms.Control]$Parent,
            [string]$Caption,
            [int]$Y,
            [int]$CaptionWidth = 112,
            [int]$X = 14,
            [int]$ValueWidth = 350
        )

        $captionLabel = New-Object System.Windows.Forms.Label
        $captionLabel.Text = $Caption
        $captionLabel.Font = New-GuiFont -Size 8.5 -Style Regular
        $captionLabel.ForeColor = [System.Drawing.Color]::FromArgb(102,102,102)
        $captionLabel.Location = [System.Drawing.Point]::new($X,$Y)
        $captionLabel.Size = [System.Drawing.Size]::new($CaptionWidth,20)
        $captionLabel.Tag = "Caption:$Caption"
        $Parent.Controls.Add($captionLabel)

        $valueLabel = New-Object System.Windows.Forms.Label
        $valueLabel.Text = '-'
        $valueLabel.Font = New-GuiFont -Size 9 -Style Bold
        $valueLabel.Location = [System.Drawing.Point]::new(($X + $CaptionWidth + 6),($Y - 1))
        $valueLabel.Size = [System.Drawing.Size]::new($ValueWidth,20)
        $valueLabel.AutoEllipsis = $true
        $valueLabel.Tag = "Value:$Caption"
        $Parent.Controls.Add($valueLabel)

        $valueLabel
    }

    function New-ActionRow {
        param(
            [System.Windows.Forms.Control]$Parent,
            [string]$Title,
            [string]$Description,
            [int]$Y,
            [string[]]$Buttons
        )

        $row = New-Object System.Windows.Forms.Panel
        $row.Location = [System.Drawing.Point]::new(0,$Y)
        $row.Size = [System.Drawing.Size]::new(900,46)
        $row.BackColor = [System.Drawing.Color]::White
        $Parent.Controls.Add($row)

        $titleLabel = New-Object System.Windows.Forms.Label
        $titleLabel.Text = $Title
        $titleLabel.Font = New-GuiFont -Size 8.3 -Style Bold
        $titleLabel.Location = [System.Drawing.Point]::new(14,5)
        $titleLabel.Size = [System.Drawing.Size]::new(300,17)
        $row.Controls.Add($titleLabel)

        $descriptionLabel = New-Object System.Windows.Forms.Label
        $descriptionLabel.Text = $Description
        $descriptionLabel.Font = New-GuiFont -Size 8.2 -Style Regular
        $descriptionLabel.ForeColor = [System.Drawing.Color]::FromArgb(108,108,108)
        $descriptionLabel.Location = [System.Drawing.Point]::new(14,23)
        $descriptionLabel.Height = 20
        $descriptionLabel.AutoEllipsis = $true
        $row.Controls.Add($descriptionLabel)

        $buttonList = New-Object System.Collections.Generic.List[object]
        $count = $Buttons.Count
        $buttonWidth = if ($count -eq 1) { 118 } elseif ($count -eq 2) { 112 } else { 88 }
        $gap = 7
        $right = 884

        for ($i = $count - 1; $i -ge 0; $i--) {
            $button = New-Object System.Windows.Forms.Button
            $button.Text = $Buttons[$i]
            $button.Font = New-GuiFont -Size 8.6 -Style Regular
            $button.Size = [System.Drawing.Size]::new($buttonWidth,28)
            $right -= $buttonWidth
            $button.Location = [System.Drawing.Point]::new($right,9)
            $button.FlatStyle = [System.Windows.Forms.FlatStyle]::Standard
            $button.UseVisualStyleBackColor = $true
            $row.Controls.Add($button)
            $buttonList.Insert(0,$button)
            $right -= $gap
        }

        $separator = New-Object System.Windows.Forms.Panel
        $separator.BackColor = [System.Drawing.Color]::FromArgb(232,232,232)
        $separator.Location = [System.Drawing.Point]::new(14,45)
        $separator.Size = [System.Drawing.Size]::new(860,1)
        $row.Controls.Add($separator)

        [pscustomobject]@{
            Panel = $row
            Buttons = $buttonList.ToArray()
            Title = $titleLabel
            Description = $descriptionLabel
            Separator = $separator
        }
    }

    $effectiveTenants = @{}
    $tenantClientIds = @{}
    $fixedConfigurationTenantId = $null
    $backendCapabilities = @()

    if ($backendMode) {
        $backendTenants = @(Get-WindowsDeviceLinkBackendTenant -BackendUri $BackendUri -BackendApiKey $BackendApiKey)
        if ($backendTenants.Count -eq 0) { throw 'The Function backend returned no allowed tenants.' }
        $backendCapabilities = @($backendTenants[0].Capabilities)
        foreach ($tenant in $backendTenants) {
            $effectiveTenants[[string]$tenant.Name] = [string]$tenant.TenantId
        }
    }

    foreach ($tenant in $configuredTenants) {
        $effectiveTenants[[string]$tenant.Name] = [string]$tenant.TenantId
        $tenantClientIds[[string]$tenant.TenantId] = $tenant.ClientId
    }
    if ($configuredTenants.Count -eq 1) {
        $fixedConfigurationTenantId = [string]$configuredTenants[0].TenantId
    }

    $tenantChoiceLookup = @{}
    $tenantChoices = New-Object System.Collections.Generic.List[string]
    $hasDirectTenantCatalog = -not $backendMode -and $effectiveTenants.Count -gt 0
    $autoLabel = if ($backendMode -or $hasDirectTenantCatalog) { 'Select target tenant...' } elseif ($outerBoundParameters.ContainsKey('TenantId')) { 'Explicit tenant parameter' } else { 'Tenant determined by sign-in' }
    $tenantChoiceLookup[$autoLabel] = $null
    $tenantChoices.Add($autoLabel)

    if ($effectiveTenants.Count -gt 0) {
        foreach ($name in @($effectiveTenants.Keys | Sort-Object)) {
            $id = [string]$effectiveTenants[$name]
            $label = [string]$name
            if ($tenantChoiceLookup.ContainsKey($label)) {
                $label = "$label ($id)"
            }
            $tenantChoiceLookup[$label] = $id
            $tenantChoices.Add($label)
        }
    }

    # A true Direct single-tenant workflow has no choice to present. The
    # authenticated sign-in context (or explicit TenantId) remains authoritative.
    $showTenantSelector = $backendMode -or $effectiveTenants.Count -gt 1

    function Get-SelectedTenantId {
        if ($fixedConfigurationTenantId) { return $fixedConfigurationTenantId }
        if ($tenantSelector.SelectedItem) {
            $selected = [string]$tenantSelector.SelectedItem
            if ($tenantChoiceLookup.ContainsKey($selected) -and $tenantChoiceLookup[$selected]) {
                return [string]$tenantChoiceLookup[$selected]
            }
        }

        if ($outerBoundParameters.ContainsKey('TenantId')) {
            return [string]$TenantId
        }

        $null
    }

    function Get-SelectedClientId {
        $selectedTenant = Get-SelectedTenantId
        if ($selectedTenant -and $tenantClientIds.ContainsKey($selectedTenant)) {
            return $tenantClientIds[$selectedTenant]
        }
        if ($outerBoundParameters.ContainsKey('ClientId')) { return $ClientId }
        $null
    }

    function Get-TenantDisplayName {
        param([string]$TenantId)

        if ([string]::IsNullOrWhiteSpace($TenantId)) { return 'Unavailable' }
        foreach ($name in $effectiveTenants.Keys) {
            if ([string]$effectiveTenants[$name] -ieq $TenantId) {
                return [string]$name
            }
        }

        return $TenantId
    }

    function Get-GuiAuthParameters {
        $selectedTenant = Get-SelectedTenantId
        $selectedClientId = Get-SelectedClientId

        if ($hasDirectTenantCatalog -and [string]::IsNullOrWhiteSpace($selectedTenant)) {
            throw 'Select a target tenant before signing in or performing a cloud action.'
        }

        if (-not $backendMode -and $Method -eq 'DeviceCode') {
            $cacheTenantMatches = -not $selectedTenant -or
                ([string]$script:WdlGuiSessionTenantId -ieq [string]$selectedTenant)
            $cacheValid = $script:WdlGuiSessionAccessToken -and
                $script:WdlGuiSessionExpiresUtc -and
                ([DateTime]::UtcNow -lt $script:WdlGuiSessionExpiresUtc) -and
                $cacheTenantMatches

            if (-not $cacheValid) {
                Clear-GuiSessionAuthentication
                Set-GuiSigningInState
                Write-GuiConsole -Message 'Authenticating once for this Direct-mode UI session.'

                $tokenParameters = @{}
                if ($selectedTenant) { $tokenParameters.TenantId = $selectedTenant }
                if ($selectedClientId) { $tokenParameters.ClientId = $selectedClientId }
                $tokenResults = @(Invoke-GuiInformationCommand -ScriptBlock {
                    Get-WindowsDeviceLinkDeviceCodeToken @tokenParameters
                })
                $token = $tokenResults | Select-Object -Last 1
                if (-not $token -or [string]::IsNullOrWhiteSpace([string]$token.AccessToken)) {
                    throw 'Device code authentication did not return an access token.'
                }

                $script:WdlGuiSessionAccessToken = ConvertTo-SecureString ([string]$token.AccessToken) -AsPlainText -Force
                $script:WdlGuiSessionTenantId = [string]$token.TenantId
                $script:WdlGuiSessionAccountName = [string]$token.AccountName
                if ($selectedTenant -and (
                    [string]::IsNullOrWhiteSpace([string]$script:WdlGuiSessionTenantId) -or
                    [string]$script:WdlGuiSessionTenantId -ine [string]$selectedTenant)) {
                    throw 'The authenticated tenant does not match the selected target tenant.'
                }
                $expiresIn = if ($token.ExpiresIn) { [int]$token.ExpiresIn } else { 3600 }
                $script:WdlGuiSessionExpiresUtc = [DateTime]::UtcNow.AddSeconds([Math]::Max(60,$expiresIn - 120))
                $script:WdlGuiSessionAuthenticated = $true
                $token = $null
                $ui.Authentication.Text = "$Method - Signed in"
                if ($btnSignIn) { $btnSignIn.Text = 'Sign out' }
                Update-GuiTargetTenantDisplay
                Write-GuiConsole -Message 'Direct-mode session authenticated; the in-memory token will be reused for cloud actions.'
            }

            return @{
                Method = 'AccessToken'
                AccessToken = $script:WdlGuiSessionAccessToken
                TenantId = $script:WdlGuiSessionTenantId
                Environment = $Environment
                ClientTimeout = $ClientTimeout
            }
        }

        $parameters = @{
            Method = $Method
            Environment = $Environment
            ClientTimeout = $ClientTimeout
        }

        if ($selectedClientId) { $parameters.ClientId = $selectedClientId }

        if ($selectedTenant) {
            $parameters.TenantId = $selectedTenant
        }

        $parameters
    }

    function Clear-GuiSessionAuthentication {
        param([switch]$ForceGraphDisconnect, [switch]$LocalOnly)

        $disconnectGraphSession = $Method -eq 'Interactive' -and (
            $script:WdlGuiSessionAuthenticated -or $ForceGraphDisconnect
        )
        if (-not $LocalOnly -and $disconnectGraphSession -and (Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue)) {
            try {
                $current = Get-MgContext -ErrorAction Stop
                $expectedTenant = if ($script:WdlGuiSessionTenantId) { $script:WdlGuiSessionTenantId } else { Get-SelectedTenantId }
                if ($current -and $current.ContextScope -eq 'Process' -and $current.AuthType -eq 'Delegated' -and
                    $current.TokenCredentialType -eq 'InteractiveBrowser' -and
                    (-not $expectedTenant -or $current.TenantId -eq $expectedTenant) -and
                    (-not $script:WdlGuiSessionAccountName -or $current.Account -eq $script:WdlGuiSessionAccountName)) {
                    Disconnect-MgGraph -ErrorAction Stop | Out-Null
                }
            } catch {}
        }
        if ($script:WdlGuiSessionAccessToken -is [System.IDisposable]) {
            try { $script:WdlGuiSessionAccessToken.Dispose() } catch {}
        }
        $script:WdlGuiSessionAccessToken = $null
        $script:WdlGuiSessionTenantId = $null
        $script:WdlGuiSessionAccountName = $null
        $script:WdlGuiSessionExpiresUtc = $null
        $script:WdlGuiSessionAuthenticated = $false
        if ($ui -and $ui.Authentication -and -not $backendMode) {
            $ui.Authentication.Text = if ($usesInteractiveUserAuthentication) { "$Method - Signed out" } else { "$Method - Non-interactive" }
            $ui.Endpoint.Text = if ($usesInteractiveUserAuthentication) { 'Not signed in' } else { 'Not applicable' }
            $toolTip.SetToolTip($ui.Endpoint,$ui.Endpoint.Text)
            $signedOutTenantId = Get-SelectedTenantId
            $ui.TenantScope.Text = if ($signedOutTenantId) { Get-TenantDisplayName -TenantId $signedOutTenantId } elseif ($usesInteractiveUserAuthentication) { 'Determined by sign-in' } else { 'Authentication context' }
            $toolTip.SetToolTip($ui.TenantScope,$(if ($signedOutTenantId) { $signedOutTenantId } else { $ui.TenantScope.Text }))
        }
        if ($btnSignIn) { $btnSignIn.Text = 'Sign in' }
        Update-GuiTargetTenantDisplay
    }

    function Get-GuiBackendParameters {
        if (-not $backendMode) { throw 'This action requires -BackendUri and -BackendApiKey.' }
        @{ BackendUri=$BackendUri; BackendApiKey=$BackendApiKey; TimeoutSeconds=$TimeoutSeconds }
    }

    function Get-GuiRuntimeParameters {
        $parameters = @{}
        if ($outerBoundParameters.ContainsKey('WindowsManagementServicePath')) {
            $parameters.WindowsManagementServicePath = $WindowsManagementServicePath
        }
        $parameters
    }

    function Get-GuiOperationParameters {
        $parameters = Get-GuiRuntimeParameters
        $parameters.TimeoutSeconds = $TimeoutSeconds
        $parameters
    }

    $ui = @{}
    $script:WdlGuiBusy = $false
    $script:WdlGuiLocalAssociation = $null
    $script:WdlGuiCloudStatus = $null
    $script:WdlGuiSupport = $null
    $script:WdlGuiSessionAccessToken = $null
    $script:WdlGuiSessionTenantId = $null
    $script:WdlGuiSessionAccountName = $null
    $script:WdlGuiSessionExpiresUtc = $null
    $script:WdlGuiSessionAuthenticated = $false

    $deviceCard = New-Card -Title 'Device' -X 14 -Y 12 -Width 508 -Height 122
    $connectionCard = New-Card -Title 'Connection' -X 536 -Y 12 -Width 508 -Height 122
    $associationCard = New-Card -Title 'Local association' -X 14 -Y 142 -Width 508 -Height 122
    $cloudCard = New-Card -Title 'Cloud association' -X 536 -Y 142 -Width 508 -Height 122
    $deviceCard.BackColor = $colorCardTint
    $connectionCard.BackColor = $colorCardTint
    $associationCard.BackColor = $colorCardTint
    $cloudCard.BackColor = $colorCardTint

    $deviceAccent = New-Object System.Windows.Forms.Panel
    $deviceAccent.BackColor = $colorCardAccent
    $deviceAccent.Location = [System.Drawing.Point]::new(0,0)
    $deviceAccent.Size = [System.Drawing.Size]::new(4,122)
    $deviceCard.Controls.Add($deviceAccent)

    $connectionAccent = New-Object System.Windows.Forms.Panel
    $connectionAccent.BackColor = $colorCardAccent
    $connectionAccent.Location = [System.Drawing.Point]::new(0,0)
    $connectionAccent.Size = [System.Drawing.Size]::new(4,122)
    $connectionCard.Controls.Add($connectionAccent)

    $localAccent = New-Object System.Windows.Forms.Panel
    $localAccent.BackColor = $colorCardAccent
    $localAccent.Location = [System.Drawing.Point]::new(0,0)
    $localAccent.Size = [System.Drawing.Size]::new(4,122)
    $associationCard.Controls.Add($localAccent)

    $ui.CloudAccent = New-Object System.Windows.Forms.Panel
    $ui.CloudAccent.BackColor = $colorCardAccent
    $ui.CloudAccent.Location = [System.Drawing.Point]::new(0,0)
    $ui.CloudAccent.Size = [System.Drawing.Size]::new(4,122)
    $cloudCard.Controls.Add($ui.CloudAccent)

    $ui.Manufacturer = New-ValuePair -Parent $deviceCard -Caption 'Manufacturer' -Y 34 -CaptionWidth 105 -ValueWidth 335
    $ui.Model        = New-ValuePair -Parent $deviceCard -Caption 'Model' -Y 56 -CaptionWidth 105 -ValueWidth 335
    $ui.Serial       = New-ValuePair -Parent $deviceCard -Caption 'Serial number' -Y 78 -CaptionWidth 105 -ValueWidth 335
    $ui.OperatingSystem = New-ValuePair -Parent $deviceCard -Caption 'Operating system' -Y 100 -CaptionWidth 105 -ValueWidth 335

    $ui.ConnectionMode = New-ValuePair -Parent $connectionCard -Caption 'Mode' -Y 34 -CaptionWidth 105 -ValueWidth 335
    $ui.Authentication = New-ValuePair -Parent $connectionCard -Caption 'Authentication' -Y 56 -CaptionWidth 105 -ValueWidth 335
    $ui.Endpoint       = New-ValuePair -Parent $connectionCard -Caption 'Endpoint' -Y 78 -CaptionWidth 105 -ValueWidth 335
    $ui.EndpointCaption = $connectionCard.Controls | Where-Object { [string]$_.Tag -eq 'Caption:Endpoint' } | Select-Object -First 1
    $ui.TenantScope    = New-ValuePair -Parent $connectionCard -Caption 'Tenant scope' -Y 100 -CaptionWidth 105 -ValueWidth 335

    $ui.LocalState = New-ValuePair -Parent $associationCard -Caption 'State' -Y 34 -CaptionWidth 105 -ValueWidth 335
    $ui.LocalState.Text = 'Not checked'
    $ui.Firmware   = New-ValuePair -Parent $associationCard -Caption 'Firmware' -Y 56 -CaptionWidth 105 -ValueWidth 335
    $ui.Firmware.Text = 'Not checked'
    $ui.LinkId     = New-ValuePair -Parent $associationCard -Caption 'Link ID' -Y 78 -CaptionWidth 105 -ValueWidth 335
    $ui.LinkId.Text = 'Not checked'
    $ui.LocalCreated = New-ValuePair -Parent $associationCard -Caption 'Created' -Y 100 -CaptionWidth 105 -ValueWidth 335
    $ui.LocalCreated.Text = 'Not checked'

    $ui.CloudState  = New-ValuePair -Parent $cloudCard -Caption 'State' -Y 34 -CaptionWidth 105 -ValueWidth 335
    $ui.CloudState.Text = 'Not checked'
    $ui.CloudTenant = New-ValuePair -Parent $cloudCard -Caption 'Tenant' -Y 56 -CaptionWidth 105 -ValueWidth 335
    $ui.CloudTenant.Text = 'Not checked'
    $ui.CloudId = New-ValuePair -Parent $cloudCard -Caption 'Association ID' -Y 78 -CaptionWidth 105 -ValueWidth 335
    $ui.CloudId.Text = 'Not checked'
    $ui.CloudChecked = New-ValuePair -Parent $cloudCard -Caption 'Last checked' -Y 100 -CaptionWidth 105 -ValueWidth 335
    $ui.CloudChecked.Text = 'Not checked'

    $assignmentSectionTitle = New-Object System.Windows.Forms.Label
    $assignmentSectionTitle.Text = 'Assignment'
    $assignmentSectionTitle.Font = New-GuiFont -Size 11.5 -Style Bold
    $assignmentSectionTitle.Location = [System.Drawing.Point]::new(16,268)
    $assignmentSectionTitle.AutoSize = $true
    $content.Controls.Add($assignmentSectionTitle)

    $assignmentPanel = New-Card -Title '' -X 14 -Y 294 -Width 1030 -Height 46

    $targetTenantRow = New-Object System.Windows.Forms.Panel
    $targetTenantRow.Location = [System.Drawing.Point]::new(0,0)
    $targetTenantRow.Size = [System.Drawing.Size]::new(1030,46)
    $targetTenantRow.BackColor = [System.Drawing.Color]::White
    $assignmentPanel.Controls.Add($targetTenantRow)

    $targetTenantTitle = New-Object System.Windows.Forms.Label
    $targetTenantTitle.Text = 'Target tenant'
    $targetTenantTitle.Font = New-GuiFont -Size 8.5 -Style Bold
    $targetTenantTitle.Location = [System.Drawing.Point]::new(14,5)
    $targetTenantTitle.Size = [System.Drawing.Size]::new(300,17)
    $targetTenantRow.Controls.Add($targetTenantTitle)

    $targetTenantDescription = New-Object System.Windows.Forms.Label
    $targetTenantDescription.Text = if ($backendMode) {
        'Select the destination tenant.'
    }
    elseif ($showTenantSelector) {
        'Select the destination tenant, then sign in.'
    }
    elseif ($fixedConfigurationTenantId) {
        'Sign in to the configured destination tenant.'
    }
    elseif ($outerBoundParameters.ContainsKey('TenantId')) {
        'The destination tenant is fixed by the supplied tenant ID.'
    }
    elseif ($usesInteractiveUserAuthentication) {
        'Sign in to select the destination tenant.'
    }
    else {
        'The destination tenant is determined by the authentication context.'
    }
    $targetTenantDescription.Font = New-GuiFont -Size 8.2 -Style Regular
    $targetTenantDescription.ForeColor = [System.Drawing.Color]::FromArgb(108,108,108)
    $targetTenantDescription.Location = [System.Drawing.Point]::new(14,23)
    $targetTenantDescription.Height = 20
    $targetTenantDescription.AutoEllipsis = $true
    $targetTenantRow.Controls.Add($targetTenantDescription)

    $tenantSelector = New-Object System.Windows.Forms.ComboBox
    $tenantSelector.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $tenantSelector.Font = New-GuiFont -Size 8.5 -Style Regular
    $tenantSelector.Location = [System.Drawing.Point]::new(660,9)
    $tenantSelector.ItemHeight = [int](22 * $layoutScale)
    $tenantSelector.Size = [System.Drawing.Size]::new(220,28)
    foreach ($choice in $tenantChoices) {
        [void]$tenantSelector.Items.Add($choice)
    }
    $tenantSelector.SelectedIndex = 0
    $tenantSelector.Visible = $showTenantSelector
    $targetTenantRow.Controls.Add($tenantSelector)

    $targetTenantValue = New-Object System.Windows.Forms.Label
    $targetTenantValue.Font = New-GuiFont -Size 9 -Style Bold
    $targetTenantValue.Location = [System.Drawing.Point]::new(660,13)
    $targetTenantValue.Size = [System.Drawing.Size]::new(220,20)
    $targetTenantValue.AutoEllipsis = $true
    $targetTenantValue.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $targetTenantValue.Visible = -not $showTenantSelector
    $targetTenantRow.Controls.Add($targetTenantValue)

    $btnSignIn = New-Object System.Windows.Forms.Button
    $btnSignIn.Text = 'Sign in'
    $btnSignIn.Font = New-GuiFont -Size 8.6 -Style Regular
    $btnSignIn.Size = [System.Drawing.Size]::new(118,28)
    $btnSignIn.Location = [System.Drawing.Point]::new(888,9)
    $btnSignIn.FlatStyle = [System.Windows.Forms.FlatStyle]::Standard
    $btnSignIn.UseVisualStyleBackColor = $true
    $btnSignIn.Visible = $usesInteractiveUserAuthentication
    $targetTenantRow.Controls.Add($btnSignIn)

    # Name assignment is separate from tenant selection in both operation modes.
    $assignedNameRow = New-Object System.Windows.Forms.Panel
    $assignedNameRow.Location = [System.Drawing.Point]::new(0,46)
    $assignedNameRow.Size = [System.Drawing.Size]::new(1030,46)
    $assignedNameRow.BackColor = [System.Drawing.Color]::White
    $assignedNameRow.Visible = $true
    $assignmentPanel.Controls.Add($assignedNameRow)
    $assignmentPanel.Height = 92

    $assignedNameTitle = New-Object System.Windows.Forms.Label
    $assignedNameTitle.Text = 'Assigned device name (optional)'
    $assignedNameTitle.Font = New-GuiFont -Size 8.5 -Style Bold
    $assignedNameTitle.Location = [System.Drawing.Point]::new(14,5)
    $assignedNameTitle.Size = [System.Drawing.Size]::new(300,17)
    $assignedNameRow.Controls.Add($assignedNameTitle)

    $assignedNameDescription = New-Object System.Windows.Forms.Label
    $assignedNameDescription.Text = if ($backendMode) { 'Select a tenant and check the cloud association.' } else { 'Sign in and check the cloud association.' }
    $assignedNameDescription.Font = New-GuiFont -Size 8.2 -Style Regular
    $assignedNameDescription.ForeColor = [System.Drawing.Color]::FromArgb(108,108,108)
    $assignedNameDescription.Location = [System.Drawing.Point]::new(14,23)
    $assignedNameDescription.Size = [System.Drawing.Size]::new(620,20)
    $assignedNameDescription.AutoEllipsis = $true
    $assignedNameRow.Controls.Add($assignedNameDescription)

    $assignedNameInput = New-Object System.Windows.Forms.TextBox
    $assignedNameInput.Font = New-GuiFont -Size 8.5 -Style Regular
    $assignedNameInput.Location = [System.Drawing.Point]::new(660,12)
    $assignedNameInput.Size = [System.Drawing.Size]::new(220,28)
    $assignedNameInput.Enabled = $false
    $assignedNameRow.Controls.Add($assignedNameInput)
    $toolTip.SetToolTip($assignedNameInput,'Edit the assigned name or erase it and confirm Clear name. A blank registration field leaves the assignment unchanged.')

    $btnUpdateName = New-Object System.Windows.Forms.Button
    $btnUpdateName.Text = 'Apply name'
    $btnUpdateName.Font = New-GuiFont -Size 8.6 -Style Regular
    $btnUpdateName.Size = [System.Drawing.Size]::new(118,28)
    $btnUpdateName.Location = [System.Drawing.Point]::new(888,9)
    $btnUpdateName.FlatStyle = [System.Windows.Forms.FlatStyle]::Standard
    $btnUpdateName.UseVisualStyleBackColor = $true
    $btnUpdateName.Enabled = $false
    $assignedNameRow.Controls.Add($btnUpdateName)
    $toolTip.SetToolTip($btnUpdateName,'Update the Autopilot name for the next enrollment. This does not rename the current Intune device or PC.')

    # Cloud values and operator drafts are deliberately separate. Never send an
    # already assigned name as an implicit write during Associate/Pre-associate.
    $script:WdlGuiNameFieldUpdating = $false
    $script:WdlGuiNameDraftDirty = $false
    $script:WdlGuiNameDraftApplyOnly = $false
    $script:WdlGuiNameBaseline = ''
    $script:WdlGuiNameBaselineKnown = $false
    $script:WdlGuiNameContextKey = $null

    function Set-GuiAssignedNameText {
        param([AllowEmptyString()][string]$Value)
        $script:WdlGuiNameFieldUpdating = $true
        try { $assignedNameInput.Text = $Value }
        finally { $script:WdlGuiNameFieldUpdating = $false }
    }

    function Update-GuiAssignedNameDraft {
        if (-not $script:WdlGuiNameFieldUpdating) {
            $script:WdlGuiNameDraftDirty = -not [string]::Equals(
                [string]$assignedNameInput.Text,
                [string]$script:WdlGuiNameBaseline,
                [StringComparison]::Ordinal
            )
            $script:WdlGuiNameDraftApplyOnly = $script:WdlGuiNameDraftDirty -and (Get-GuiAssignedNameAvailability).ApplyOnly
        }
    }

    function Sync-GuiAssignedNameInput {
        param([switch]$DiscardDraft)

        $cloud = $script:WdlGuiCloudStatus
        $selectedTenant = Get-SelectedTenantId
        $readable = $cloud -and $cloud.CloudChecked -eq $true -and
            [string]::IsNullOrWhiteSpace([string]$cloud.AssociationError)
        $state = if ($cloud) { ([string]$cloud.AssociationState).Trim().ToLowerInvariant() } else { '' }
        $identified = $readable -and $cloud.AssociationPresent -eq $true -and
            $state -in @('preassociated','associated') -and
            -not [string]::IsNullOrWhiteSpace([string]$cloud.TenantId) -and
            -not [string]::IsNullOrWhiteSpace([string]$cloud.AssociationId)

        $contextKey = if ($identified) { '{0}/{1}/{2}/{3}' -f $cloud.TenantId,$cloud.AssociationId,$cloud.SerialNumber,$state } else { '' }
        if ($contextKey) {
            # A registration draft can be retried on its new pre-association,
            # but must never become an edit to a discovered associated device.
            if (($script:WdlGuiNameContextKey -or $state -eq 'associated') -and -not [string]::Equals(
                [string]$script:WdlGuiNameContextKey,$contextKey,[StringComparison]::OrdinalIgnoreCase
            )) {
                # Never carry a draft to a different device, association or lifecycle state.
                $DiscardDraft = $true
            }
            $script:WdlGuiNameContextKey = $contextKey
        }
        elseif ($readable -and $cloud.AssociationPresent -eq $false) {
            if ($script:WdlGuiNameContextKey) { $DiscardDraft = $true }
            $script:WdlGuiNameContextKey = $null
        }

        # With no selected target, show the current cloud name read-only. When
        # another tenant is selected, do not copy the source tenant's name.
        $sameScope = $identified -and (-not $selectedTenant -or
            [string]$cloud.TenantId -ieq [string]$selectedTenant)
        $nameKnown = $sameScope -and $cloud.AssignedDeviceNameKnown -is [bool] -and $cloud.AssignedDeviceNameKnown -and
            $cloud.PSObject.Properties.Name -contains 'AssignedDeviceName' -and
            ($null -eq $cloud.AssignedDeviceName -or $cloud.AssignedDeviceName -is [string])
        $name = if ($nameKnown) { [string]$cloud.AssignedDeviceName } else { '' }
        # A pending deletion is specific to the name the operator erased.
        if ($script:WdlGuiNameDraftDirty -and $assignedNameInput.Text -ceq '' -and
            (-not $nameKnown -or -not [string]::Equals($script:WdlGuiNameBaseline,$name,[StringComparison]::Ordinal))) {
            $DiscardDraft = $true
        }
        $script:WdlGuiNameBaseline = $name
        $script:WdlGuiNameBaselineKnown = [bool]$nameKnown

        if ($DiscardDraft -or -not $script:WdlGuiNameDraftDirty) {
            Set-GuiAssignedNameText -Value $name
            $script:WdlGuiNameDraftDirty = $false
        }
        elseif ([string]::Equals([string]$assignedNameInput.Text,$name,[StringComparison]::Ordinal)) {
            $script:WdlGuiNameDraftDirty = $false
        }
        if (-not $script:WdlGuiNameDraftDirty) { $script:WdlGuiNameDraftApplyOnly = $false }
    }

    function Test-GuiAssignedNameChanged {
        $requestedName = [string]$assignedNameInput.Text
        if ($requestedName.Length -eq 0) { return (Get-GuiAssignedNameAvailability).CanClear }
        if ([string]::IsNullOrWhiteSpace($requestedName)) { return $false }
        $cloud = $script:WdlGuiCloudStatus
        if (-not $cloud -or $cloud.CloudChecked -ne $true -or
            -not [string]::IsNullOrWhiteSpace([string]$cloud.AssociationError) -or
            $cloud.AssociationPresent -ne $true) {
            return $false
        }
        if ($cloud.AssignedDeviceNameKnown -ne $true) { return $true }
        -not [string]::Equals($requestedName,[string]$cloud.AssignedDeviceName,[StringComparison]::Ordinal)
    }

    function Update-GuiTargetTenantDisplay {
        if (-not $targetTenantValue) { return }

        $targetTenantDescription.Text = if ($backendMode) {
            'Select the destination tenant.'
        }
        elseif ($script:WdlGuiSessionAuthenticated) {
            if ($showTenantSelector) { 'Actions will target the selected tenant.' } else { 'Actions will target the signed-in tenant.' }
        }
        elseif ($showTenantSelector) {
            'Select the destination tenant, then sign in.'
        }
        elseif ($fixedConfigurationTenantId) {
            'Sign in to the configured destination tenant.'
        }
        elseif ($outerBoundParameters.ContainsKey('TenantId')) {
            'The destination tenant is fixed by the supplied tenant ID.'
        }
        elseif ($usesInteractiveUserAuthentication) {
            'Sign in to select the destination tenant.'
        }
        else {
            'The destination tenant is determined by the authentication context.'
        }

        if ($showTenantSelector) { return }

        $targetTenantId = if (Get-SelectedTenantId) {
            Get-SelectedTenantId
        }
        elseif (-not [string]::IsNullOrWhiteSpace([string]$script:WdlGuiSessionTenantId)) {
            [string]$script:WdlGuiSessionTenantId
        }
        else {
            $null
        }

        $targetTenantValue.Text = if ($targetTenantId) {
            Get-TenantDisplayName -TenantId $targetTenantId
        }
        elseif ($script:WdlGuiSessionAuthenticated) {
            'Signed-in tenant'
        }
        elseif ($usesInteractiveUserAuthentication) {
            'Determined by sign-in'
        }
        else {
            'Authentication context'
        }
        $toolTip.SetToolTip($targetTenantValue, $(if ($targetTenantId) { $targetTenantId } else { $targetTenantValue.Text }))
    }

    function Set-GuiSigningInState {
        if (-not $usesInteractiveUserAuthentication) { return }

        $btnSignIn.Text = 'Signing in...'
        $ui.Authentication.Text = "$Method - Signing in..."
        $ui.Endpoint.Text = 'Waiting for sign-in...'
        $targetTenantDescription.Text = 'Waiting for authentication to establish the destination tenant.'
        foreach ($control in @($ui.CloudState,$ui.CloudTenant,$ui.CloudId,$ui.CloudChecked)) {
            $control.Text = 'Waiting for sign-in...'
        }
        [System.Windows.Forms.Application]::DoEvents()
    }

    Update-GuiTargetTenantDisplay

    $actionsTitle = New-Object System.Windows.Forms.Label
    $actionsTitle.Text = 'Actions'
    $actionsTitle.Font = New-GuiFont -Size 11.5 -Style Bold
    $actionsTitle.Location = [System.Drawing.Point]::new(16,($assignmentPanel.Bottom + 4))
    $actionsTitle.AutoSize = $true
    $content.Controls.Add($actionsTitle)

    $actionsPanel = New-Card -Title '' -X 14 -Y ($actionsTitle.Top + 26) -Width 1030 -Height 184

    $assignmentRow = New-Object System.Windows.Forms.Panel
    $assignmentRow.Location = [System.Drawing.Point]::new(0,0)
    $assignmentRow.Size = [System.Drawing.Size]::new(1030,46)
    $assignmentRow.BackColor = [System.Drawing.Color]::White
    $actionsPanel.Controls.Add($assignmentRow)

    $assignmentTitle = New-Object System.Windows.Forms.Label
    $assignmentTitle.Text = 'Device association'
    $assignmentTitle.Font = New-GuiFont -Size 8.5 -Style Bold
    $assignmentTitle.Location = [System.Drawing.Point]::new(14,5)
    $assignmentTitle.Size = [System.Drawing.Size]::new(300,17)
    $assignmentRow.Controls.Add($assignmentTitle)

    $assignmentDescription = New-Object System.Windows.Forms.Label
    $assignmentDescription.Text = 'Pre-associate or associate the device with the selected tenant.'
    $assignmentDescription.Font = New-GuiFont -Size 8.2 -Style Regular
    $assignmentDescription.ForeColor = [System.Drawing.Color]::FromArgb(108,108,108)
    $assignmentDescription.Location = [System.Drawing.Point]::new(14,23)
    $assignmentDescription.Height = 20
    $assignmentDescription.AutoEllipsis = $true
    $assignmentRow.Controls.Add($assignmentDescription)

    $btnAssign = New-Object System.Windows.Forms.Button
    $btnAssign.Text = 'Pre-associate'
    $btnAssign.Font = New-GuiFont -Size 8.6 -Style Regular
    $btnAssign.Size = [System.Drawing.Size]::new(94,28)
    $btnAssign.Location = [System.Drawing.Point]::new(816,9)
    $btnAssign.FlatStyle = [System.Windows.Forms.FlatStyle]::Standard
    $btnAssign.UseVisualStyleBackColor = $true
    $assignmentRow.Controls.Add($btnAssign)

    # Host the Associate button in an enabled panel. WinForms does not
    # display ToolTips for disabled controls, while the host can still receive
    # hover messages when Associate is capability-disabled in Windows PE.
    $btnAssociateHost = New-Object System.Windows.Forms.Panel
    $btnAssociateHost.Size = [System.Drawing.Size]::new(96,28)
    $btnAssociateHost.Location = [System.Drawing.Point]::new(918,9)
    $btnAssociateHost.BackColor = [System.Drawing.Color]::Transparent
    $assignmentRow.Controls.Add($btnAssociateHost)

    $btnAssociate = New-Object System.Windows.Forms.Button
    $btnAssociate.Text = 'Associate'
    $btnAssociate.Font = New-GuiFont -Size 8.6 -Style Regular
    $btnAssociate.Size = [System.Drawing.Size]::new(96,28)
    $btnAssociate.Location = [System.Drawing.Point]::new(0,0)
    $btnAssociate.FlatStyle = [System.Windows.Forms.FlatStyle]::Standard
    $btnAssociate.UseVisualStyleBackColor = $true
    $btnAssociateHost.Controls.Add($btnAssociate)

    $assignmentSeparator = New-Object System.Windows.Forms.Panel
    $assignmentSeparator.BackColor = [System.Drawing.Color]::FromArgb(232,232,232)
    $assignmentSeparator.Location = [System.Drawing.Point]::new(14,45)
    $assignmentSeparator.Size = [System.Drawing.Size]::new(1002,1)
    $assignmentRow.Controls.Add($assignmentSeparator)

    $rowTools = New-ActionRow -Parent $actionsPanel -Title 'Status' -Description 'Refresh local or cloud state.' -Y 46 -Buttons @('Refresh cloud','Refresh local')
    $rowExport = New-ActionRow -Parent $actionsPanel -Title 'Export' -Description 'Export DeviceLink CSV for manual import in Intune.' -Y 92 -Buttons @('Export CSV')
    $rowOffboard = New-ActionRow -Parent $actionsPanel -Title 'Offboarding' -Description 'Remove the cloud association, reset local state, or both.' -Y 138 -Buttons @('Remove cloud','Reset local','Remove both')

    $rowOffboard.Separator.Dispose()
    $rowOffboard.Separator = $null

    function Get-ActionButtonByText {
        param(
            [Parameter(Mandatory)][System.Windows.Forms.Control]$Row,
            [Parameter(Mandatory)][string]$Text
        )

        $button = @(
            $Row.Controls |
                Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq $Text }
        ) | Select-Object -First 1

        if (-not $button) {
            throw "GUI action button '$Text' could not be resolved."
        }

        $button
    }

    $btnRefresh = Get-ActionButtonByText -Row $rowTools.Panel -Text 'Refresh local'
    $btnOnline = Get-ActionButtonByText -Row $rowTools.Panel -Text 'Refresh cloud'
    $btnExport = Get-ActionButtonByText -Row $rowExport.Panel -Text 'Export CSV'
    $btnCloudOffboard = Get-ActionButtonByText -Row $rowOffboard.Panel -Text 'Remove cloud'
    $btnLocalOffboard = Get-ActionButtonByText -Row $rowOffboard.Panel -Text 'Reset local'
    $btnFullOffboard = Get-ActionButtonByText -Row $rowOffboard.Panel -Text 'Remove both'

    $allActionButtons = @(
        $btnAssign,
        $btnUpdateName,
        $btnSignIn,
        $btnRefresh,
        $btnOnline,
        $btnExport,
        $btnAssociate,
        $btnCloudOffboard,
        $btnLocalOffboard,
        $btnFullOffboard
    )

    $actionsPanel.Height = 184

    $activityTitle = New-Object System.Windows.Forms.Label
    $activityTitle.Text = 'Activity'
    $activityTitle.Font = New-GuiFont -Size 11 -Style Bold
    $activityTitle.Location = [System.Drawing.Point]::new(16,($actionsPanel.Bottom + 4))
    $activityTitle.AutoSize = $true
    $content.Controls.Add($activityTitle)

    $btnCopyActivity = New-Object System.Windows.Forms.Button
    $btnCopyActivity.Text = 'Copy'
    $btnCopyActivity.Font = New-GuiFont -Size 8.3 -Style Regular
    $btnCopyActivity.Size = [System.Drawing.Size]::new(64,24)
    $btnCopyActivity.FlatStyle = [System.Windows.Forms.FlatStyle]::Standard
    $content.Controls.Add($btnCopyActivity)

    $btnClearActivity = New-Object System.Windows.Forms.Button
    $btnClearActivity.Text = 'Clear'
    $btnClearActivity.Font = New-GuiFont -Size 8.3 -Style Regular
    $btnClearActivity.Size = [System.Drawing.Size]::new(64,24)
    $btnClearActivity.FlatStyle = [System.Windows.Forms.FlatStyle]::Standard
    $content.Controls.Add($btnClearActivity)

    $activityCard = New-Card -Title '' -X 14 -Y ($activityTitle.Top + 26) -Width 1030 -Height 118

    $consoleBox = New-Object System.Windows.Forms.TextBox
    $consoleBox.Location = [System.Drawing.Point]::new(12,10)
    $consoleBox.Size = [System.Drawing.Size]::new(1006,96)
    $consoleBox.Multiline = $true
    $consoleBox.ReadOnly = $true
    $consoleBox.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $consoleBox.WordWrap = $true
    $consoleBox.Font = New-GuiFont -Family 'Consolas' -Size 8 -Style Regular
    $consoleBox.BackColor = [System.Drawing.Color]::FromArgb(250,250,250)
    $consoleBox.BorderStyle = [System.Windows.Forms.BorderStyle]::None
    $activityCard.Controls.Add($consoleBox)

    # Keep the footer outside the scrollable content. Use the same Label
    # renderer and pixel font as the row descriptions, including at high DPI.
    $statusDivider = New-Object System.Windows.Forms.Panel
    $statusDivider.Dock = [System.Windows.Forms.DockStyle]::Bottom
    $statusDivider.Height = 1
    $statusDivider.BackColor = [System.Drawing.Color]::FromArgb(218,218,218)
    $form.Controls.Add($statusDivider)

    $statusBar = New-Object System.Windows.Forms.Panel
    $statusBar.Dock = [System.Windows.Forms.DockStyle]::Bottom
    $statusInset = [int](16 * $layoutScale)
    $statusPadding = [int](4 * $layoutScale)
    $statusBar.Padding = [System.Windows.Forms.Padding]::new($statusInset,$statusPadding,$statusInset,$statusPadding)

    $statusLabel = New-Object System.Windows.Forms.Label
    $statusLabel.Font = $targetTenantDescription.Font
    $statusLabel.Dock = [System.Windows.Forms.DockStyle]::Fill
    $statusLabel.Padding = [System.Windows.Forms.Padding]::new(0,0,[int](8 * $layoutScale),0)
    $statusLabel.AutoSize = $false
    $statusLabel.AutoEllipsis = $true
    $statusLabel.UseMnemonic = $false
    $statusLabel.Text = 'Ready'
    $statusLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft

    $statusProgress = New-Object System.Windows.Forms.ProgressBar
    $statusProgress.Dock = [System.Windows.Forms.DockStyle]::Right
    $statusProgress.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
    $statusProgress.MarqueeAnimationSpeed = 30
    $statusProgress.Width = [int](220 * $layoutScale)
    $statusProgress.Visible = $false

    # Dock processes controls in reverse order. Reserve progress space first.
    $statusBar.Controls.Add($statusLabel)
    $statusBar.Controls.Add($statusProgress)
    $form.Controls.Add($statusBar)

    function Set-GuiStatus {
        param([string]$Text)
        $statusLabel.Text = $Text
        [System.Windows.Forms.Application]::DoEvents()
    }

    function Write-GuiConsole {
        param(
            [AllowNull()][AllowEmptyString()][string]$Message,
            [switch]$Command,
            [switch]$Warning,
            [switch]$ErrorMessage
        )

        if ([string]::IsNullOrWhiteSpace($Message)) { return }

        $timestamp = (Get-Date).ToString('HH:mm:ss')
        $prefix = if ($Command) { '>' } elseif ($Warning -or $ErrorMessage) { '!' } else { '-' }
        $line = "[$timestamp] $prefix $Message"

        $consoleBox.AppendText($line + [Environment]::NewLine)
        $consoleBox.SelectionStart = $consoleBox.TextLength
        $consoleBox.ScrollToCaret()
        [System.Windows.Forms.Application]::DoEvents()
        Write-Host $line
    }

    function Write-GuiObject {
        param($InputObject)

        if ($null -eq $InputObject) { return }

        foreach ($item in @($InputObject)) {
            if ($null -eq $item) { continue }

            $properties = @($item.PSObject.Properties)
            if ($properties.Count -eq 0) {
                $text = [string]$item
                if (-not [string]::IsNullOrWhiteSpace($text)) {
                    Write-GuiConsole -Message $text
                }
                continue
            }

            $rows = New-Object System.Collections.Generic.List[object]
            $compactHiddenProperties = @(
                'RegistrationResult',
                'BeforeStatus',
                'AfterStatus',
                'AssociationDetails'
            )

            foreach ($property in $properties) {
                if ([string]$property.Name -in $compactHiddenProperties) { continue }

                $value = $property.Value
                if ($null -eq $value) { continue }

                if ($value -is [string] -and [string]::IsNullOrWhiteSpace($value)) { continue }

                if ($value -is [datetime]) {
                    $displayValue = $value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
                }
                elseif ($value -is [datetimeoffset]) {
                    $displayValue = $value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
                }
                elseif ($value -is [System.Collections.IEnumerable] -and -not ($value -is [string])) {
                    $items = @($value)
                    if ($items.Count -eq 0) { continue }
                    $displayValue = ($items | ForEach-Object { [string]$_ }) -join ', '
                }
                else {
                    $displayValue = [string]$value
                }

                if ([string]::IsNullOrWhiteSpace($displayValue)) { continue }

                $rows.Add([pscustomobject]@{
                    Name = [string]$property.Name
                    Value = $displayValue
                })
            }

            if ($rows.Count -eq 0) { continue }

            $nameWidth = [Math]::Min(
                34,
                [Math]::Max(
                    8,
                    (@($rows | ForEach-Object { $_.Name.Length }) | Measure-Object -Maximum).Maximum
                )
            )

            foreach ($row in $rows) {
                $name = $row.Name
                if ($name.Length -gt $nameWidth) {
                    $name = $name.Substring(0,$nameWidth)
                }
                Write-GuiConsole -Message (("{0,-$nameWidth} : {1}" -f $name,$row.Value))
            }
        }
    }

    function Invoke-GuiInformationCommand {
        param(
            [Parameter(Mandatory)]
            [scriptblock]$ScriptBlock
        )

        $resultObjects = New-Object System.Collections.Generic.List[object]

        & $ScriptBlock 6>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.InformationRecord]) {
                if ($_.Tags -contains 'WindowsDeviceLinkWamRefresh') {
                    Set-GuiStatus 'Intune returned HTTP 401. Checking the WAM session...'
                }
                elseif ($_.Tags -contains 'WindowsDeviceLinkInteractiveRetry') {
                    Set-GuiStatus 'Intune returned HTTP 401. Reconnecting once...'
                }
                $message = [string]$_.MessageData
                if (-not [string]::IsNullOrWhiteSpace($message)) {
                    Write-GuiConsole -Message $message
                }
            }
            else {
                $resultObjects.Add($_)
            }

            [System.Windows.Forms.Application]::DoEvents()
        }

        return @($resultObjects.ToArray())
    }

    function Show-GuiError {
        param([string]$Message)

        Write-GuiConsole -Message $Message -ErrorMessage
        [void][System.Windows.Forms.MessageBox]::Show(
            $form,$Message,'WindowsDeviceLink',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        )
    }

    function Confirm-GuiAction {
        param(
            [string]$Title,
            [string]$Message,
            [switch]$DefaultNo
        )

        $defaultButton = if ($DefaultNo) {
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2
        }
        else {
            [System.Windows.Forms.MessageBoxDefaultButton]::Button1
        }
        $result = [System.Windows.Forms.MessageBox]::Show(
            $form,
            $Message,
            $Title,
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning,
            $defaultButton
        )

        return ($result -eq [System.Windows.Forms.DialogResult]::Yes)
    }

    function Test-GuiLocalResetAvailable {
        $support = $script:WdlGuiSupport
        $local = $script:WdlGuiLocalAssociation
        $cloud = $script:WdlGuiCloudStatus
        if (-not $support -or -not $support.Supported -or
            -not $local -or [string]$local.FirmwareState -notin @('2/4','4/4')) {
            return $false
        }

        # Both Direct operator sign-in methods permit an explicitly confirmed offline reset.
        if (-not $backendMode -and $Method -in @('Interactive','DeviceCode')) {
            return $true
        }

        return [bool]($cloud -and (
            $cloud.AssociationPresent -eq $false -or
            ([string]$cloud.AssociationState).Trim().ToLowerInvariant() -eq 'notassociated'
        ))
    }

    function Get-GuiAssignedNameAvailability {
        $support = $script:WdlGuiSupport
        $local = $script:WdlGuiLocalAssociation
        $cloud = $script:WdlGuiCloudStatus
        $selectedTenantId = Get-SelectedTenantId
        $effectiveTenantId = if ($selectedTenantId) { $selectedTenantId } elseif (-not $backendMode) { [string]$script:WdlGuiSessionTenantId } else { $null }
        $runtimeReady = $support -and [bool]$support.Supported
        $backendNamesSupported = -not $backendMode -or 'AssignedDeviceName' -in @($backendCapabilities)
        $tenantReady = -not [string]::IsNullOrWhiteSpace($effectiveTenantId) -and
            (-not $hasDirectTenantCatalog -or -not [string]::IsNullOrWhiteSpace($selectedTenantId)) -and (
                $backendMode -or (-not $usesInteractiveUserAuthentication -or $script:WdlGuiSessionAuthenticated)
            )
        $cloudState = if ($cloud) { ([string]$cloud.AssociationState).Trim().ToLowerInvariant() } else { '' }
        $cloudReadable = $cloud -and $cloud.CloudChecked -eq $true -and [string]::IsNullOrWhiteSpace([string]$cloud.AssociationError)
        $cloudKnownAbsent = $cloudReadable -and $cloud.AssociationPresent -eq $false -and $cloudState -eq 'notassociated'
        $recordIdentified = $cloudReadable -and $cloud.AssociationPresent -eq $true -and
            -not [string]::IsNullOrWhiteSpace([string]$cloud.AssociationId) -and
            -not [string]::IsNullOrWhiteSpace([string]$cloud.SerialNumber) -and
            -not [string]::IsNullOrWhiteSpace([string]$cloud.TenantId)
        $sameTenant = $recordIdentified -and [string]$cloud.TenantId -ieq $effectiveTenantId
        $eligiblePreassociated = $sameTenant -and $cloudState -eq 'preassociated' -and
            $cloud.PSObject.Properties.Name -contains 'ManagedDeviceId' -and
            [string]::IsNullOrWhiteSpace([string]$cloud.ManagedDeviceId)
        # Move and Repair can name a replacement pre-association. A standalone
        # assignment always targets the existing record in the selected tenant.
        $nameAfterMove = $backendMode -and $recordIdentified -and -not $sameTenant -and
            $cloudState -in @('preassociated','associated')
        $nameAfterRepair = $backendMode -and $sameTenant -and $cloudState -eq 'associated' -and
            $local -and [string]$local.FirmwareState -eq '2/4' -and
            [string]$support.Environment -ne 'WindowsPE'
        $associatedNamesSupported = -not $backendMode -or 'AssociatedDeviceName' -in @($backendCapabilities)
        # An enrolled device still has an Autopilot assignment. Changing it
        # does not target the managed device or require a local repair.
        $eligibleAssociated = $sameTenant -and $cloudState -eq 'associated' -and $associatedNamesSupported -and
            ($cloud.AssociationId -as [guid]) -notin @($null,[guid]::Empty) -and
            ($cloud.TenantId -as [guid]) -notin @($null,[guid]::Empty) -and
            $cloud.CanUpdateAssociatedName -is [bool] -and $cloud.CanUpdateAssociatedName
        $eligibleExisting = $eligiblePreassociated -or $eligibleAssociated
        $namingReady = ($runtimeReady -or $eligibleAssociated) -and $backendNamesSupported -and $tenantReady
        $canEnter = $namingReady -and
            ($cloudKnownAbsent -or $eligibleExisting -or $nameAfterMove -or $nameAfterRepair)
        $canApply = $namingReady -and $eligibleExisting
        # An empty field is actionable only after a deliberate edit of the same
        # verified assignment. Never turn a registration draft into a deletion.
        $nameKnown = $cloud -and $cloud.AssignedDeviceNameKnown -is [bool] -and $cloud.AssignedDeviceNameKnown -and
            $cloud.PSObject.Properties.Name -contains 'AssignedDeviceName' -and
            ($null -eq $cloud.AssignedDeviceName -or $cloud.AssignedDeviceName -is [string])
        $clearRequested = $canApply -and $nameKnown -and $script:WdlGuiNameBaselineKnown -and
            $script:WdlGuiNameDraftDirty -and -not $script:WdlGuiNameFieldUpdating -and
            $assignedNameInput.Text -is [string] -and $assignedNameInput.Text.Length -eq 0 -and
            -not [string]::IsNullOrWhiteSpace($cloud.AssignedDeviceName) -and
            [string]::Equals($script:WdlGuiNameBaseline,$cloud.AssignedDeviceName,[StringComparison]::Ordinal) -and
            ($cloud.AssociationId -as [guid]) -notin @($null,[guid]::Empty) -and
            ($cloud.TenantId -as [guid]) -notin @($null,[guid]::Empty) -and
            $script:WdlGuiNameContextKey -ieq ('{0}/{1}/{2}/{3}' -f $cloud.TenantId,$cloud.AssociationId,$cloud.SerialNumber,$cloudState)
        $canClear = $clearRequested -and (-not $backendMode -or 'ClearAssignedDeviceName' -in @($backendCapabilities))
        $description = if (-not $backendNamesSupported) {
            'Update the Function App to enable assigned device names.'
        } elseif (-not $tenantReady) {
            if ($backendMode) { 'Select a target tenant before assigning a name.' } else { 'Sign in and check the cloud association.' }
        } elseif (-not $cloudReadable) {
            'Refresh cloud state before assigning a name.'
        } elseif (-not $runtimeReady -and -not $eligibleAssociated) {
            'Local runtime unavailable. Check for an existing associated device.'
        } elseif ($cloudKnownAbsent) {
            'No association yet. Optional name will be applied after registration.'
        } elseif ($nameAfterMove) {
            'Optional name will be applied in the selected target tenant after the move.'
        } elseif ($nameAfterRepair -and -not $eligibleAssociated) {
            'Optional name will be applied after the stale association is repaired.'
        } elseif ($sameTenant -and $cloudState -eq 'associated' -and -not $associatedNamesSupported) {
            'Update the Function App to edit an associated device name.'
        } elseif ($sameTenant -and -not $eligibleExisting) {
            'Read-only. Refresh cloud and verify the association in Intune.'
        } elseif ($clearRequested -and -not $canClear) {
            'Update the Function App to clear the assigned name. You can still enter a replacement.'
        } elseif ($sameTenant) {
            $assigned = if (-not $nameKnown) { 'Unknown' } elseif ([string]::IsNullOrEmpty([string]$cloud.AssignedDeviceName)) { 'Not assigned' } else { [string]$cloud.AssignedDeviceName }
            $enrolled = if ([string]::IsNullOrEmpty([string]$cloud.ManagedDeviceName)) { 'No name reported' } else { [string]$cloud.ManagedDeviceName }
            "Assigned: $assigned | Enrolled: $enrolled | Next enrollment only"
        } else { 'Cloud name is not verified for the selected tenant.' }
        [pscustomobject]@{
            CanEnter=[bool]$canEnter; CanApply=[bool]$canApply; ApplyOnly=[bool]$eligibleAssociated
            ClearRequested=[bool]$clearRequested; CanClear=[bool]$canClear; Description=$description
        }
    }

    function Get-GuiRequestedDeviceName {
        param([switch]$ForNameUpdate)
        $requestedName = [string]$assignedNameInput.Text
        if ($requestedName.Length -eq 0) {
            if (-not $ForNameUpdate -and (Get-GuiAssignedNameAvailability).ClearRequested) {
                throw 'Clear the assigned name separately or discard the edit before another action.'
            }
            return ''
        }

        # A displayed, unchanged cloud assignment is informational, not an
        # explicit request to PATCH the existing record during another action.
        $cloud = $script:WdlGuiCloudStatus
        $targetId = Get-SelectedTenantId
        if (-not $targetId -and -not $backendMode) { $targetId = [string]$script:WdlGuiSessionTenantId }
        if ($cloud -and $cloud.CloudChecked -eq $true -and
            [string]::IsNullOrWhiteSpace([string]$cloud.AssociationError) -and
            $cloud.AssociationPresent -eq $true -and $cloud.AssignedDeviceNameKnown -eq $true -and
            $targetId -and [string]$cloud.TenantId -ieq [string]$targetId -and
            [string]::Equals($requestedName,[string]$cloud.AssignedDeviceName,[StringComparison]::Ordinal)) {
            return ''
        }
        $availability = Get-GuiAssignedNameAvailability
        if (-not $availability.CanEnter) { throw ("The requested name cannot be applied in the current state. " + $availability.Description) }
        if (-not $ForNameUpdate -and ($availability.ApplyOnly -or $script:WdlGuiNameDraftApplyOnly)) {
            throw 'Use Apply name to change the existing assignment or discard the edit before another action.'
        }
        Assert-WindowsDeviceLinkDeviceName -DeviceName $requestedName
        $requestedName
    }

    function Set-GuiCapabilities {
        $support = $script:WdlGuiSupport
        $local = $script:WdlGuiLocalAssociation
        $cloud = $script:WdlGuiCloudStatus

        $runtimeReady = $support -and [bool]$support.Supported
        $canAssociate = $runtimeReady -and [string]$support.Environment -ne 'WindowsPE'

        $cloudState = if ($cloud) { ([string]$cloud.AssociationState).Trim().ToLowerInvariant() } else { '' }
        $cloudKnownAbsent = $cloud -and (
            $cloud.AssociationPresent -eq $false -or
            $cloudState -eq 'notassociated'
        )
        $cloudPresent = $cloud -and $cloud.AssociationPresent -eq $true
        $localAssociated = $local -and [string]$local.FirmwareState -eq '4/4'
        $offboardingStatePresent = $cloudPresent -or $localAssociated
        $selectedTenantId = Get-SelectedTenantId
        $effectiveTargetTenantId = if (-not [string]::IsNullOrWhiteSpace($selectedTenantId)) {
            $selectedTenantId
        }
        elseif (-not [string]::IsNullOrWhiteSpace([string]$script:WdlGuiSessionTenantId)) {
            [string]$script:WdlGuiSessionTenantId
        }
        else {
            $null
        }
        $selectedMatchesCloud = $cloudPresent -and -not [string]::IsNullOrWhiteSpace($effectiveTargetTenantId) -and
            [string]$cloud.TenantId -ieq $effectiveTargetTenantId
        $alreadyPreassociatedOrAssociatedInTarget = $selectedMatchesCloud -and $cloudState -in @('associated','preassociated')
        $alreadyAssociatedInTarget = $localAssociated -and $selectedMatchesCloud -and $cloudState -eq 'associated'

        $btnRefresh.Enabled = $true
        $tenantSelectionReady = -not $hasDirectTenantCatalog -or -not [string]::IsNullOrWhiteSpace($selectedTenantId)
        $interactiveTenantReady = $usesInteractiveUserAuthentication -and
            $script:WdlGuiSessionAuthenticated
        $directTenantReady = if ($usesInteractiveUserAuthentication) {
            $tenantSelectionReady -and $interactiveTenantReady
        }
        else {
            $tenantSelectionReady
        }
        $btnSignIn.Enabled = $usesInteractiveUserAuthentication -and
            ($script:WdlGuiSessionAuthenticated -or $tenantSelectionReady)
        # Like Sign in, a read-only refresh can fall back to the BIOS serial.
        # The status command checks the serial before sending a lookup.
        $btnOnline.Enabled = $backendMode -or $directTenantReady
        $btnExport.Enabled = $runtimeReady
        $targetReadyForAssociation = if ($backendMode) {
            -not [string]::IsNullOrWhiteSpace($selectedTenantId)
        }
        elseif ($usesInteractiveUserAuthentication) {
            $directTenantReady
        }
        elseif ($hasDirectTenantCatalog) {
            -not [string]::IsNullOrWhiteSpace($selectedTenantId)
        }
        else {
            $true
        }
        $btnAssign.Enabled = $runtimeReady -and $targetReadyForAssociation -and -not $alreadyPreassociatedOrAssociatedInTarget
        $btnAssociate.Enabled = $canAssociate -and $targetReadyForAssociation -and -not $alreadyAssociatedInTarget
        $btnCloudOffboard.Enabled = $runtimeReady -and $cloudPresent -and ($backendMode -or $directTenantReady)
        $btnLocalOffboard.Enabled = Test-GuiLocalResetAvailable
        $btnFullOffboard.Enabled = $runtimeReady -and $offboardingStatePresent -and ($backendMode -or $directTenantReady)
        if ($Method -eq 'Interactive' -and $cloud -and $cloud.AssociationError) {
            $btnAssign.Enabled = $false
            $btnAssociate.Enabled = $false
            $btnCloudOffboard.Enabled = $false
            $btnFullOffboard.Enabled = $false
        }

        $nameAvailability = Get-GuiAssignedNameAvailability
        $assignedNameInput.Enabled = $nameAvailability.CanEnter
        $btnUpdateName.Text = if ($nameAvailability.ClearRequested) { 'Clear name' } else { 'Apply name' }
        $btnUpdateName.Enabled = $nameAvailability.CanApply -and (Test-GuiAssignedNameChanged)
        $assignedNameDescription.Text = $nameAvailability.Description
        $toolTip.SetToolTip($assignedNameDescription,$assignedNameDescription.Text)

        $toolTip.SetToolTip($btnCloudOffboard, 'Remove only the tenant-side Device Association record.')
        $localResetToolTip = if (-not $backendMode -and $Method -in @('Interactive','DeviceCode')) {
            'Reset local DeviceLink state without sign-in or a cloud check. Any cloud registration remains unchanged; explicit confirmation is required.'
        }
        elseif (-not $cloud) {
            'Check cloud state before resetting the local DeviceLink firmware state.'
        }
        elseif (-not $cloudKnownAbsent) {
            'Local reset is blocked while a cloud association exists. Use pre-association, move, or Remove both to keep both states consistent.'
        }
        else {
            'Reset the local DeviceLink firmware state. Windows may create a new base identity automatically.'
        }
        $toolTip.SetToolTip($btnLocalOffboard, $localResetToolTip)
        $toolTip.SetToolTip($btnFullOffboard, 'Remove the cloud association and local DeviceLink firmware state.')
        $toolTip.SetToolTip($btnAssociate, 'Pre-associate the device with the selected tenant and complete Device Association on this Windows device.')
        $toolTip.SetToolTip($btnAssign, 'Pre-associate the device with the selected target tenant. Backend mode safely applies New, no-op, or Move.')
        $signInToolTip = if ($script:WdlGuiSessionAuthenticated) {
            'Sign out and clear the in-memory tenant authentication context.'
        }
        else {
            'Sign in once to establish the target tenant and load the cloud association.'
        }
        $toolTip.SetToolTip($btnSignIn, $signInToolTip)
        $toolTip.SetToolTip($btnOnline, 'Check the cloud association by serial number. The local DeviceLink runtime is optional for this lookup.')
        if ($hasDirectTenantCatalog -and -not $tenantSelectionReady) {
            $toolTip.SetToolTip($btnSignIn, 'Select a target tenant first. Sign-in will be scoped to that tenant.')
            $toolTip.SetToolTip($btnAssign, 'Select a target tenant first. Direct mode applies New or no-op only in that selected tenant.')
            $toolTip.SetToolTip($btnAssociate, 'Select a target tenant first, then sign in to associate the device.')
            $toolTip.SetToolTip($btnAssociateHost, 'Select a target tenant first, then sign in to associate the device.')
        }
        elseif ($usesInteractiveUserAuthentication -and -not $interactiveTenantReady) {
            $signInRequiredToolTip = 'Sign in to the target tenant first.'
            $toolTip.SetToolTip($btnAssign, $signInRequiredToolTip)
            $toolTip.SetToolTip($btnAssociate, $signInRequiredToolTip)
            $toolTip.SetToolTip($btnAssociateHost, $signInRequiredToolTip)
        }
        elseif (-not $backendMode) { $toolTip.SetToolTip($btnAssign, 'Direct mode applies New or no-op in the selected tenant, or in the tenant determined by sign-in when no catalog is configured.') }
        elseif (-not $cloud) { $toolTip.SetToolTip($btnAssign, 'Check all configured tenants, renew the local identity when required, and pre-associate the device with the selected target tenant.') }

        if ($alreadyAssociatedInTarget) {
            $toolTip.SetToolTip($btnAssociate, 'The device is already associated.')
        }
        if ($alreadyPreassociatedOrAssociatedInTarget) {
            $toolTip.SetToolTip($btnAssign, 'The device is already pre-associated or associated with the selected tenant. Select another tenant to move it.')
        }

        if ($cloudKnownAbsent) {
            $toolTip.SetToolTip($btnCloudOffboard, 'Cloud state is already known to be Not associated; there is nothing to remove.')
        }

        if ($support -and [string]$support.Environment -eq 'WindowsPE') {
            $winPeAssociationToolTip = 'Association is not available in Windows PE. Pre-associate the device now; association is completed automatically during Windows OOBE.'
            $toolTip.SetToolTip($btnAssociate,$winPeAssociationToolTip)
            $toolTip.SetToolTip($btnAssociateHost,$winPeAssociationToolTip)
            $onlineToolTip = if ($backendMode) {
                'Windows PE online operations are performed through the configured Function backend.'
            }
            else {
                "Windows PE online operations use authentication method '$Method'. Interactive browser authentication is not supported in WinPE."
            }
            $toolTip.SetToolTip($btnOnline,$onlineToolTip)
        }

        if (-not $runtimeReady -and $support) {
            $runtimeReason = if ([string]::IsNullOrWhiteSpace([string]$support.Reason)) {
                'The local DeviceLink runtime is unavailable.'
            }
            else {
                [string]$support.Reason
            }

            foreach ($button in @($btnAssign,$btnAssociate,$btnExport,$btnFullOffboard)) {
                $toolTip.SetToolTip($button,$runtimeReason)
            }
        }
    }

    function Set-GuiBusy {
        param(
            [Parameter(Mandatory)][bool]$Busy,
            [string]$StatusText
        )

        $script:WdlGuiBusy = $Busy

        if ($Busy) {
            foreach ($button in $allActionButtons) {
                $button.Enabled = $false
            }
            $actionsPanel.Enabled = $false
            $assignedNameInput.Enabled = $false
            $tenantSelector.Enabled = $false
        }
        else {
            $actionsPanel.Enabled = $true
            $tenantSelector.Enabled = $showTenantSelector -and
                -not ($usesInteractiveUserAuthentication -and $script:WdlGuiSessionAuthenticated)
            Set-GuiCapabilities
        }

        $btnCopyActivity.Enabled = -not $Busy
        $btnClearActivity.Enabled = -not $Busy
        $statusProgress.Visible = $Busy
        $form.UseWaitCursor = $Busy

        if (-not [string]::IsNullOrWhiteSpace($StatusText)) {
            Set-GuiStatus $StatusText
        }

        foreach ($button in $allActionButtons) {
            $button.Invalidate()
            $button.Update()
        }

        $actionsPanel.Invalidate($true)
        $actionsPanel.Update()
        $tenantSelector.Invalidate()
        $tenantSelector.Update()
        [System.Windows.Forms.Application]::DoEvents()
    }

    function Refresh-LocalView {
        Set-GuiStatus 'Refreshing local state...'
        Write-GuiConsole -Message 'Refresh local state' -Command

        $ui.LocalState.Text = 'Checking...'
        $ui.Firmware.Text = 'Checking...'
        $ui.LinkId.Text = 'Checking...'
        $ui.LocalCreated.Text = 'Checking...'
        [System.Windows.Forms.Application]::DoEvents()

        $bios = Get-CimInstance -ClassName Win32_BIOS -ErrorAction Stop
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
        $runtimeParameters = Get-GuiRuntimeParameters
        $support = Test-WindowsDeviceLinkSupport @runtimeParameters
        $local = Get-WindowsDeviceLinkLocalAssociation

        $script:WdlGuiSupport = $support
        $script:WdlGuiLocalAssociation = $local

        $ui.Manufacturer.Text = [string]$cs.Manufacturer
        $ui.Model.Text = [string]$cs.Model
        $ui.Serial.Text = [string]$bios.SerialNumber

        if ($support.Environment -eq 'WindowsPE') {
            $environmentText = 'Windows PE'
        }
        elseif ($os -and [string]$os.Caption -match 'Windows 11') {
            $environmentText = 'Windows 11'
        }
        elseif ($os -and -not [string]::IsNullOrWhiteSpace([string]$os.Caption)) {
            $environmentText = ([string]$os.Caption).Replace('Microsoft ','')
        }
        else {
            $environmentText = [string]$support.Environment
        }

        $architecture = Get-WindowsDeviceLinkHostArchitecture
        $processArchitecture = $architecture.ProcessArchitecture
        $operatingSystemArchitecture = $architecture.OSArchitecture

        $environmentDisplayText = if ([string]::IsNullOrWhiteSpace($operatingSystemArchitecture)) {
            $environmentText
        }
        else {
            "$environmentText ($operatingSystemArchitecture)"
        }

        $ui.OperatingSystem.Text = $environmentDisplayText

        $architectureDetails = @("Architecture: $operatingSystemArchitecture")
        if ($processArchitecture -and $processArchitecture -ne $operatingSystemArchitecture) {
            $architectureDetails += "PowerShell process: $processArchitecture (emulated)"
        }
        elseif ($processArchitecture) {
            $architectureDetails += "PowerShell process: $processArchitecture"
        }

        $environmentToolTip = if ($support.Supported) {
            @(
                $environmentDisplayText
                $architectureDetails
                "Activation: $($support.ActivationMode)"
                "Runtime: $($support.DllVersion)"
                if ($isWinPE -and $operatingSystemArchitecture -eq 'ARM64' -and $support.Warning) {
                    [string]$support.Warning
                }
            ) -join [Environment]::NewLine
        }
        else {
            @(
                $environmentDisplayText
                $architectureDetails
                "Runtime unavailable: $($support.Reason)"
            ) -join [Environment]::NewLine
        }
        $toolTip.SetToolTip($ui.OperatingSystem,$environmentToolTip)

        if (-not $support.Supported) {
            Write-GuiConsole -Message "DeviceLink runtime unavailable: $($support.Reason)"
        }

        $selectedTenant = Get-SelectedTenantId
        if ($backendMode) {
            $ui.ConnectionMode.Text = 'Backend'
            $ui.Authentication.Text = 'Function API key'
            $ui.EndpointCaption.Text = 'Endpoint'
            $ui.Endpoint.Text = [string]$BackendUri.Host
            $ui.TenantScope.Text = "$($effectiveTenants.Count) available tenants"
            $toolTip.SetToolTip($ui.Endpoint,[string]$BackendUri.AbsoluteUri)
        }
        else {
            $ui.ConnectionMode.Text = 'Direct'
            $ui.EndpointCaption.Text = 'Account'
            if ($usesInteractiveUserAuthentication) {
                $sessionState = if ($script:WdlGuiSessionAuthenticated) { 'Signed in' } else { 'Signed out' }
                $ui.Authentication.Text = "$Method - $sessionState"
            }
            else {
                $ui.Authentication.Text = "$Method - Non-interactive"
            }
            $ui.Endpoint.Text = if (-not [string]::IsNullOrWhiteSpace([string]$script:WdlGuiSessionAccountName)) {
                [string]$script:WdlGuiSessionAccountName
            }
            elseif ($usesInteractiveUserAuthentication) {
                'Not signed in'
            }
            else {
                'Not applicable'
            }
            $toolTip.SetToolTip($ui.Endpoint,$ui.Endpoint.Text)
            $connectionTenant = if ($selectedTenant) { $selectedTenant } else { [string]$script:WdlGuiSessionTenantId }
            $ui.TenantScope.Text = if ($connectionTenant) {
                Get-TenantDisplayName -TenantId $connectionTenant
            }
            elseif ($usesInteractiveUserAuthentication) {
                if ($script:WdlGuiSessionAuthenticated) { 'Signed-in tenant' } else { 'Determined by sign-in' }
            }
            else {
                'Authentication context'
            }
        }

        $ui.Firmware.Text = [string]$local.FirmwareState

        $friendlyLocalState = switch ([string]$local.LocalAssociationState) {
            'CompleteAssociationFirmwareState' { 'Associated' }
            'BaseIdentity' { 'Base identity' }
            'NoFirmwareState' { 'No firmware state' }
            'IncompleteFirmwareState' { 'Incomplete firmware state' }
            default { [string]$local.LocalAssociationState }
        }
        $ui.LocalState.Text = $friendlyLocalState
        $localLinkId = if ($local.LinkId) { [string]$local.LinkId } else { $null }
        $ui.LinkId.Text = if ($localLinkId) { $localLinkId } else { 'Unavailable' }
        $ui.LocalCreated.Text = if ($local.FirmwareCreationTimeUtc) {
            try { ([datetime]$local.FirmwareCreationTimeUtc).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss UTC') }
            catch { [string]$local.FirmwareCreationTimeUtc }
        }
        else { 'Unavailable' }
        $toolTip.SetToolTip($ui.LinkId, $(if ($localLinkId) { $localLinkId } else { 'Unavailable' }))
        $toolTip.SetToolTip($ui.LocalCreated, [string]$ui.LocalCreated.Text)

        Set-GuiCapabilities
        Set-GuiStatus "Local state refreshed | $($local.FirmwareState)"
        Write-GuiConsole -Message "Local state: $($local.FirmwareState), tenant source: $($local.Source)"
    }

    function Get-GuiCloudStateText {
        param([AllowNull()][object]$State)

        switch (([string]$State).Trim().ToLowerInvariant()) {
            'associated'    { return 'Associated' }
            'preassociated' { return 'Pre-associated' }
            'notassociated' { return 'Not associated' }
            default {
                if ([string]::IsNullOrWhiteSpace([string]$State)) {
                    return 'Not checked'
                }
                return [string]$State
            }
        }
    }

    function Assert-GuiCloudStatus {
        param(
            [AllowNull()][object]$CloudStatus,
            [ValidateSet('Known','Associated','NotAssociated')][string]$ExpectedState = 'Known',
            [AllowNull()][string]$ExpectedTenantId
        )

        $state = if ($CloudStatus) { ([string]$CloudStatus.AssociationState).Trim().ToLowerInvariant() } else { '' }
        $detail = if ($CloudStatus) { [string]$CloudStatus.AssociationError } else { '' }
        $knownState = $CloudStatus -and $CloudStatus.CloudChecked -eq $true -and
            $CloudStatus.AssociationPresent -is [bool] -and (
                ($CloudStatus.AssociationPresent -eq $true -and $state -in @('preassociated','associated')) -or
                ($CloudStatus.AssociationPresent -eq $false -and $state -eq 'notassociated')
            )
        if (-not [string]::IsNullOrWhiteSpace($detail) -or -not $knownState) {
            if ([string]::IsNullOrWhiteSpace($detail)) { $detail = 'No verified cloud association state was returned.' }
            throw "Cloud association lookup failed. $detail"
        }
        if ($ExpectedState -eq 'Associated' -and ($CloudStatus.AssociationPresent -ne $true -or $state -ne 'associated')) {
            throw "Association completion requires cloud state Associated. The latest lookup returned '$($CloudStatus.AssociationState)'. No automatic retry was performed."
        }
        if ($ExpectedState -eq 'NotAssociated' -and ($CloudStatus.AssociationPresent -ne $false -or $state -ne 'notassociated')) {
            throw 'Cloud removal could not be verified because the latest lookup still found an association. No automatic retry was performed.'
        }
        if (-not [string]::IsNullOrWhiteSpace($ExpectedTenantId) -and
            ($CloudStatus.AssociationPresent -ne $true -or [string]$CloudStatus.TenantId -ine $ExpectedTenantId)) {
            throw 'The verified cloud association does not belong to the intended target tenant.'
        }
    }

    function Refresh-CloudView {
        param(
            [switch]$WriteCommand
        )

        # A failed new lookup must not leave an older result authorizing actions.
        $script:WdlGuiCloudStatus = $null
        Sync-GuiAssignedNameInput
        $cloudPendingText = if ($usesInteractiveUserAuthentication -and -not $script:WdlGuiSessionAuthenticated) {
            'Waiting for sign-in...'
        }
        else {
            'Checking...'
        }
        $ui.CloudState.Text = $cloudPendingText
        $ui.CloudTenant.Text = $cloudPendingText
        $ui.CloudId.Text = $cloudPendingText
        $ui.CloudChecked.Text = $cloudPendingText
        [System.Windows.Forms.Application]::DoEvents()

        if ($backendMode) {
            $credential = New-Object System.Management.Automation.PSCredential('api-key',$BackendApiKey)
            $plainKey = $null
            try {
                $plainKey = $credential.GetNetworkCredential().Password
                $parameters = @{ BackendUri=$BackendUri; BackendApiKey=$plainKey }
                $runtimeParameters = Get-GuiOperationParameters
                foreach ($key in $runtimeParameters.Keys) { $parameters[$key]=$runtimeParameters[$key] }
                if ($WriteCommand) { Write-GuiConsole -Message 'Get-WindowsDeviceLinkStatus through Backend mode' -Command }
                $cloud = Get-WindowsDeviceLinkBackendStatus @parameters
            }
            finally { $plainKey=$null; $credential=$null }
        }
        else {
            $parameters = Get-GuiAuthParameters
            $runtimeParameters = Get-GuiOperationParameters
            foreach ($key in $runtimeParameters.Keys) { $parameters[$key]=$runtimeParameters[$key] }
            $parameters.Online = $true
            if ($WriteCommand) { Write-GuiConsole -Message "Get-WindowsDeviceLinkStatus -Online -Method $Method" -Command }
            $cloudResults = @(Invoke-GuiInformationCommand -ScriptBlock { Get-WindowsDeviceLinkStatusCore @parameters })
            $cloud = $cloudResults | Select-Object -Last 1
        }
        $script:WdlGuiCloudStatus = $cloud

        if ($usesInteractiveUserAuthentication) {
            $graphContext = if ($Method -eq 'Interactive' -and (Get-Command Get-MgContext -ErrorAction SilentlyContinue)) {
                Get-MgContext
            }
            else {
                $null
            }
            $authenticatedTenantId = if ($Method -eq 'Interactive' -and (Get-Command Get-MgContext -ErrorAction SilentlyContinue)) {
                [string]$graphContext.TenantId
            }
            elseif ($cloud.TenantId) {
                [string]$cloud.TenantId
            }
            else {
                [string]$script:WdlGuiSessionTenantId
            }
            $selectedTenantId = Get-SelectedTenantId
            if ($Method -eq 'Interactive' -and [string]::IsNullOrWhiteSpace($authenticatedTenantId)) {
                Clear-GuiSessionAuthentication -LocalOnly
                $script:WdlGuiCloudStatus = $null
                $authenticationDetail = if ($cloud -and -not [string]::IsNullOrWhiteSpace([string]$cloud.AssociationError)) {
                    [string]$cloud.AssociationError
                }
                else {
                    'No authenticated Microsoft Graph context was returned.'
                }
                throw "Interactive authentication did not complete. $authenticationDetail"
            }
            if ($Method -eq 'Interactive' -and $script:WdlGuiSessionAuthenticated -and (
                ($script:WdlGuiSessionAccountName -and $graphContext.Account -ine $script:WdlGuiSessionAccountName) -or
                ($script:WdlGuiSessionTenantId -and $authenticatedTenantId -ine $script:WdlGuiSessionTenantId))) {
                Clear-GuiSessionAuthentication -LocalOnly
                $script:WdlGuiCloudStatus = $null
                throw 'The account or tenant changed. Sign in again to check the cloud association.'
            }
            if ($selectedTenantId -and (
                [string]::IsNullOrWhiteSpace($authenticatedTenantId) -or
                $authenticatedTenantId -ine [string]$selectedTenantId)) {
                throw 'The authenticated tenant does not match the selected target tenant.'
            }
            $script:WdlGuiSessionAuthenticated = $true
            if (-not [string]::IsNullOrWhiteSpace($authenticatedTenantId)) {
                $script:WdlGuiSessionTenantId = $authenticatedTenantId
            }
            if ($graphContext -and -not [string]::IsNullOrWhiteSpace([string]$graphContext.Account)) {
                $script:WdlGuiSessionAccountName = [string]$graphContext.Account
            }
            if ($Method -eq 'Interactive' -and $graphContext -and $cloud.CloudChecked -eq $true -and -not $cloud.AssociationError) {
                Write-GuiConsole -Message ("Graph session | " + (Format-WindowsDeviceLinkGraphSession -GraphContext $graphContext))
            }
            $ui.Authentication.Text = "$Method - Signed in"
            $ui.Endpoint.Text = if (-not [string]::IsNullOrWhiteSpace([string]$script:WdlGuiSessionAccountName)) { [string]$script:WdlGuiSessionAccountName } else { 'Signed-in account' }
            $toolTip.SetToolTip($ui.Endpoint,$ui.Endpoint.Text)
            $btnSignIn.Text = 'Sign out'
            Update-GuiTargetTenantDisplay
            $connectionTenantId = if ($selectedTenantId) { $selectedTenantId } else { [string]$script:WdlGuiSessionTenantId }
            $ui.TenantScope.Text = if ($connectionTenantId) { Get-TenantDisplayName -TenantId $connectionTenantId } else { 'Signed-in tenant' }
            $toolTip.SetToolTip($ui.TenantScope,$(if ($connectionTenantId) { $connectionTenantId } else { $ui.TenantScope.Text }))
        }

        $ui.CloudState.Text = Get-GuiCloudStateText -State $cloud.AssociationState
        $ui.CloudTenant.Text = if ($cloud.TenantId) { Get-TenantDisplayName -TenantId ([string]$cloud.TenantId) } else { 'None' }
        $cloudAssociationId = if ($cloud.AssociationId) { [string]$cloud.AssociationId } else { $null }
        $ui.CloudId.Text = if ($cloudAssociationId) { $cloudAssociationId } else { 'None' }
        $ui.CloudChecked.Text = (Get-Date).ToString('HH:mm:ss')
        $ui.CloudAccent.BackColor = $colorCardAccent
        $cloudCard.BackColor = $colorCardTint

        $cloudTenantIdText = if ($cloud.TenantId) { [string]$cloud.TenantId } else { 'Unavailable' }
        $toolTip.SetToolTip($ui.CloudTenant,$cloudTenantIdText)
        $toolTip.SetToolTip($ui.CloudId, $(if ($cloudAssociationId) { $cloudAssociationId } else { 'None' }))
        Sync-GuiAssignedNameInput

        return $cloud
    }

    function Invoke-GuiRefresh {
        if ($script:WdlGuiBusy) { return }

        Set-GuiBusy -Busy $true -StatusText 'Refreshing local state...'
        try { Refresh-LocalView }
        catch { Show-GuiError $_.Exception.Message }
        finally { Set-GuiBusy -Busy $false }
    }

    function Invoke-GuiOnline {
        if ($script:WdlGuiBusy) { return }

        Set-GuiBusy -Busy $true -StatusText 'Checking tenant-side Device Association...'
        try {
            $cloud = Refresh-CloudView -WriteCommand
            Write-GuiObject $cloud
            Assert-GuiCloudStatus -CloudStatus $cloud

            Set-GuiStatus 'Cloud lookup completed'
        }
        catch {
            if (-not $script:WdlGuiCloudStatus) {
                $ui.CloudState.Text = 'Check failed'
                $ui.CloudTenant.Text = 'Unavailable'
                $ui.CloudId.Text = 'Unavailable'
                $ui.CloudChecked.Text = (Get-Date).ToString('HH:mm:ss')
            }
            Set-GuiStatus 'Cloud lookup failed'
            Show-GuiError $_.Exception.Message
        }
        finally { Set-GuiBusy -Busy $false }
    }

    function Invoke-GuiSignIn {
        if ($script:WdlGuiBusy -or $backendMode) { return }

        if ($script:WdlGuiSessionAuthenticated) {
            Clear-GuiSessionAuthentication
            $script:WdlGuiCloudStatus = $null
            Sync-GuiAssignedNameInput -DiscardDraft
            foreach ($control in @($ui.CloudState,$ui.CloudTenant,$ui.CloudId,$ui.CloudChecked)) {
                $control.Text = 'Not checked'
                $toolTip.SetToolTip($control,'Not checked')
            }
            if ($showTenantSelector) {
                $tenantSelector.SelectedIndex = 0
                $ui.TenantScope.Text = 'Not selected'
                $toolTip.SetToolTip($ui.TenantScope,'Not selected')
            }
            Set-GuiBusy -Busy $false -StatusText 'Signed out'
            Write-GuiConsole -Message 'Direct-mode session signed out; authentication and cached cloud status were cleared.'
            return
        }

        if ($Method -eq 'Interactive') {
            Clear-GuiSessionAuthentication -ForceGraphDisconnect
        }
        else {
            Clear-GuiSessionAuthentication
        }
        Set-GuiBusy -Busy $true -StatusText 'Signing in...'
        Set-GuiSigningInState
        Write-GuiConsole -Message "Waiting for $Method authentication..."
        if ($Method -eq 'Interactive') {
            Write-GuiConsole -Message 'Sign-in uses Web Account Manager (WAM). The sign-in window may open behind this window; check the taskbar or other open windows.' -Warning
            Write-GuiConsole -Message "If Windows asks whether to sign in to all apps, select 'No, this app only' to avoid registering this device in the signed-in tenant." -Warning
        }
        try {
            [void](Get-GuiAuthParameters)
            $cloud = Refresh-CloudView -WriteCommand
            Write-GuiObject $cloud
            if ($cloud -and -not [string]::IsNullOrWhiteSpace([string]$cloud.AssociationError)) {
                Set-GuiStatus 'Signed in; cloud association check failed'
                if ($Method -eq 'Interactive') { Show-GuiError $cloud.AssociationError }
            }
            else {
                Set-GuiStatus 'Signed in; cloud association loaded'
            }
        }
        catch {
            Clear-GuiSessionAuthentication -LocalOnly
            $script:WdlGuiCloudStatus = $null
            Sync-GuiAssignedNameInput -DiscardDraft
            $ui.CloudState.Text = 'Not checked'
            $ui.CloudTenant.Text = 'Not checked'
            $ui.CloudId.Text = 'Not checked'
            $ui.CloudChecked.Text = 'Not checked'
            Set-GuiStatus 'Sign-in failed'
            Show-GuiError $_.Exception.Message
        }
        finally { Set-GuiBusy -Busy $false }
    }

    function Invoke-GuiTenantAssignment {
        if ($script:WdlGuiBusy) { return }
        $targetId = Get-SelectedTenantId
        if ($backendMode -and [string]::IsNullOrWhiteSpace($targetId)) { Show-GuiError 'Select a target tenant first.'; return }
        if ($hasDirectTenantCatalog -and [string]::IsNullOrWhiteSpace($targetId)) { Show-GuiError 'Select a target tenant first. Direct-mode sign-in and pre-association will use that tenant.'; return }
        $targetLabel = if ($targetId) { [string]$tenantSelector.SelectedItem } else { 'Tenant determined by sign-in' }
        $sourceText = if ($script:WdlGuiCloudStatus -and $script:WdlGuiCloudStatus.TenantId) { [string]$script:WdlGuiCloudStatus.TenantId } else { 'determined automatically' }
        $modeText = if ($backendMode) {
            'Backend mode can perform a verified Move when another configured tenant currently contains the device.'
        } else {
            'Direct mode checks only the chosen sign-in tenant and can perform New or no-op; it cannot prove absence from other tenants.'
        }
        try { $requestedName = Get-GuiRequestedDeviceName }
        catch { Show-GuiError $_.Exception.Message; return }
        $nameText = if ($requestedName) { "Assigned device name: $requestedName" } else { 'Assigned device name: unchanged' }
        $message = @("Current cloud tenant: $sourceText","Target tenant: $targetLabel",$nameText,'',$modeText,'','Continue?') -join [Environment]::NewLine
        if ((-not $backendMode -or $requestedName) -and -not (Confirm-GuiAction -Title 'Pre-associate device' -Message $message)) { return }

        Set-GuiBusy -Busy $true -StatusText $(if ($backendMode) { 'Checking cloud state and pre-associating device...' } else { 'Applying device association...' })
        try {
            $parameters = if ($backendMode) { Get-GuiBackendParameters } else { Get-GuiAuthParameters }
            if ($backendMode) { $parameters.TargetTenantId = [guid]$targetId }
            if ($requestedName) { $parameters.DeviceName = $requestedName }
            $parameters.Confirm = $false
            $runtimeParameters = Get-GuiOperationParameters
            foreach ($key in $runtimeParameters.Keys) { $parameters[$key]=$runtimeParameters[$key] }
            $commandText = if ($backendMode) { "Set-WindowsDeviceLinkTenant -BackendUri <configured> -TargetTenantId $targetId" } elseif ($targetId) { "Set-WindowsDeviceLinkTenant -Method $Method -TenantId $targetId" } else { "Set-WindowsDeviceLinkTenant -Method $Method" }
            if ($requestedName) { $commandText += " -DeviceName '$requestedName'" }
            Write-GuiConsole -Message $commandText -Command
            $results = @(Invoke-GuiInformationCommand -ScriptBlock { Set-WindowsDeviceLinkTenantCore @parameters })
            $result = $results | Select-Object -Last 1
            Write-GuiObject $result
            Refresh-LocalView
            if ($backendMode) {
                $cloud = Refresh-CloudView
            }
            else {
                $cloud = $result.Details.AfterStatus
                $script:WdlGuiCloudStatus = $cloud
                Sync-GuiAssignedNameInput
                $ui.CloudState.Text = Get-GuiCloudStateText -State $cloud.AssociationState
                $ui.CloudTenant.Text = if ($cloud.TenantId) { Get-TenantDisplayName -TenantId ([string]$cloud.TenantId) } else { 'None' }
                $ui.CloudId.Text = if ($cloud.AssociationId) { [string]$cloud.AssociationId } else { 'None' }
                $ui.CloudChecked.Text = (Get-Date).ToString('HH:mm:ss')
                $ui.CloudAccent.BackColor = $colorCardAccent
                $cloudCard.BackColor = $colorCardTint
            }
            Write-GuiObject $cloud
            Set-GuiStatus ([string]$result.Message)
            if ($requestedName) {
                if ($result.NameUpdateResult.Success -eq $true) { Sync-GuiAssignedNameInput -DiscardDraft }
                else { Show-GuiError ([string]$result.Message) }
            }
            else { Sync-GuiAssignedNameInput -DiscardDraft }
        }
        catch {
            Set-GuiStatus 'Tenant assignment failed or requires verification'
            if ($backendMode) { try { $cloud = Refresh-CloudView; Write-GuiObject $cloud } catch {} }
            Show-GuiError $_.Exception.Message
        }
        finally { Set-GuiBusy -Busy $false }
    }

    function Invoke-GuiUpdateAssignedName {
        if ($script:WdlGuiBusy -or -not $btnUpdateName.Enabled) { return }
        $cloud = $script:WdlGuiCloudStatus
        try { $requestedName = Get-GuiRequestedDeviceName -ForNameUpdate }
        catch { Show-GuiError $_.Exception.Message; return }
        $availability = Get-GuiAssignedNameAvailability
        $clearAssignment = $availability.CanClear
        if ([string]::IsNullOrEmpty($requestedName) -and -not $clearAssignment) { return }
        $effectiveTenant = if (Get-SelectedTenantId) { Get-SelectedTenantId } else { [string]$script:WdlGuiSessionTenantId }
        if (-not $availability.CanApply -or -not $cloud -or $cloud.AssociationPresent -ne $true -or
            -not $effectiveTenant -or [string]$cloud.TenantId -ine $effectiveTenant -or
            -not $cloud.AssociationId -or [string]::IsNullOrWhiteSpace([string]$cloud.SerialNumber)) {
            Show-GuiError 'Refresh cloud state for the selected tenant before updating the assigned name.'
            return
        }
        $expectedState = ([string]$cloud.AssociationState).ToLowerInvariant()
        $expectedId = [string]$cloud.AssociationId
        $expectedSerial = [string]$cloud.SerialNumber
        $stateLabel = if ($expectedState -eq 'associated') { 'associated' } else { 'pre-associated' }
        $title = 'Update assigned device name'
        $prompt = "Assign '$requestedName' to the $stateLabel device '$expectedSerial' in tenant ${effectiveTenant}?"
        if ($clearAssignment) {
            $expectedName = $script:WdlGuiNameBaseline
            $title = 'Clear assigned device name'
            $prompt = "Clear '$expectedName' from the $stateLabel device '$expectedSerial' in tenant ${effectiveTenant}?"
        }
        $prompt += "`n`nOnly the Autopilot assigned name for the next enrollment will change. This keeps the association and does not rename the current Intune device or PC."
        if (-not (Confirm-GuiAction -Title $title -Message $prompt -DefaultNo)) { return }
        Set-GuiBusy -Busy $true -StatusText 'Updating assigned device name...'
        try {
            $parameters = if ($backendMode) { Get-GuiBackendParameters } else { Get-GuiAuthParameters }
            if ($backendMode) { $parameters.TargetTenantId = [guid]$effectiveTenant }
            else { $parameters.TenantId = $effectiveTenant }
            if (-not $backendMode -and $Method -eq 'Interactive' -and $script:WdlGuiSessionAccountName) {
                $parameters.ExpectedAccount = $script:WdlGuiSessionAccountName
            }
            $parameters.AssociationId = [guid]$expectedId
            $parameters.SerialNumber = $expectedSerial
            $parameters.DeviceName = $requestedName
            if ($clearAssignment) {
                $parameters.ClearAssignment = $true
                $parameters.ExpectedAssignedDeviceName = $expectedName
            }
            $parameters.Confirm = $false
            $commandText = if ($backendMode) { "Set-WindowsDeviceLinkDeviceName -BackendUri <configured> -TargetTenantId $effectiveTenant" } else { "Set-WindowsDeviceLinkDeviceName -Method $Method" }
            $commandText += " -AssociationId $expectedId -DeviceName '$requestedName'"
            if ($expectedState -eq 'associated') {
                $parameters.ExpectedAssociationState = 'Associated'
                $commandText += ' -ExpectedAssociationState Associated -SerialNumber <current device>'
            }
            elseif ($clearAssignment) { $commandText += ' -SerialNumber <current device>' }
            Write-GuiConsole -Message $commandText -Command
            $results = @(Invoke-GuiInformationCommand -ScriptBlock { Set-WindowsDeviceLinkDeviceNameCore @parameters })
            $result = $results | Select-Object -Last 1
            Write-GuiObject $result
            $script:WdlGuiCloudStatus = $null
            $verifiedCloud = Refresh-CloudView -WriteCommand
            Write-GuiObject $verifiedCloud
            if ($result.Success -ne $true) { throw ([string]$result.Message) }
            Assert-GuiCloudStatus -CloudStatus $verifiedCloud -ExpectedTenantId $effectiveTenant
            if ([string]$verifiedCloud.AssociationId -ine $expectedId -or
                [string]$verifiedCloud.SerialNumber -ine $expectedSerial -or
                [string]$verifiedCloud.AssociationState -ine $expectedState -or
                -not (Get-GuiAssignedNameAvailability).CanApply) {
                throw 'The subsequent cloud lookup did not confirm the same eligible device and association. Verify in Intune before retrying.'
            }
            if ($verifiedCloud.AssignedDeviceNameKnown -isnot [bool] -or -not $verifiedCloud.AssignedDeviceNameKnown -or
                $verifiedCloud.PSObject.Properties.Name -notcontains 'AssignedDeviceName' -or
                ($null -ne $verifiedCloud.AssignedDeviceName -and $verifiedCloud.AssignedDeviceName -isnot [string]) -or
                -not [string]::Equals([string]$verifiedCloud.AssignedDeviceName,$requestedName,[StringComparison]::Ordinal)) {
                throw 'The subsequent cloud lookup did not confirm the requested assigned name.'
            }
            Sync-GuiAssignedNameInput -DiscardDraft
            Set-GuiStatus ([string]$result.Message)
        }
        catch {
            Set-GuiStatus 'Assigned name update failed or requires verification'
            Show-GuiError $_.Exception.Message
        }
        finally { Set-GuiBusy -Busy $false }
    }

    function Select-GuiExportDirectory {
        if (-not $isWinPE) {
            $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
            $dialog.Description = 'Choose a folder for the DeviceLink CSV'
            try {
                if ($dialog.ShowDialog($form) -ne [System.Windows.Forms.DialogResult]::OK) {
                    return $null
                }
                return [string]$dialog.SelectedPath
            }
            finally {
                $dialog.Dispose()
            }
        }

        $defaultPath = $null
        if ($outerBoundParameters.ContainsKey('WindowsManagementServicePath')) {
            try {
                $defaultPath = Split-Path -Parent $WindowsManagementServicePath
            }
            catch {}
        }
        if ([string]::IsNullOrWhiteSpace($defaultPath)) {
            try { $defaultPath = (Get-Location).Path } catch {}
        }
        if ([string]::IsNullOrWhiteSpace($defaultPath)) {
            $defaultPath = 'X:\'
        }

        $pathForm = New-Object System.Windows.Forms.Form
        $pathForm.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
        $pathForm.Font = New-GuiFont -Size 8.6
        $pathForm.Text = 'Export DeviceLink CSV'
        $pathForm.StartPosition = 'CenterParent'
        $pathForm.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
        $pathForm.MinimizeBox = $false
        $pathForm.MaximizeBox = $false
        $pathForm.ShowInTaskbar = $false
        $pathForm.ClientSize = [System.Drawing.Size]::new(504,122)

        $pathLabel = New-Object System.Windows.Forms.Label
        $pathLabel.Text = 'Output folder'
        $pathLabel.Font = New-GuiFont -Size 9 -Style Regular
        $pathLabel.Location = [System.Drawing.Point]::new(14,14)
        $pathLabel.AutoSize = $true
        $pathForm.Controls.Add($pathLabel)

        $pathBox = New-Object System.Windows.Forms.TextBox
        $pathBox.Text = $defaultPath
        $pathBox.Font = New-GuiFont -Family 'Consolas' -Size 9 -Style Regular
        $pathBox.Location = [System.Drawing.Point]::new(16,40)
        $pathBox.Size = [System.Drawing.Size]::new(472,24)
        $pathForm.Controls.Add($pathBox)

        $okButton = New-Object System.Windows.Forms.Button
        $okButton.Text = 'Export'
        $okButton.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $okButton.Location = [System.Drawing.Point]::new(308,78)
        $okButton.Size = [System.Drawing.Size]::new(86,30)
        $pathForm.Controls.Add($okButton)

        $cancelButton = New-Object System.Windows.Forms.Button
        $cancelButton.Text = 'Cancel'
        $cancelButton.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $cancelButton.Location = [System.Drawing.Point]::new(402,78)
        $cancelButton.Size = [System.Drawing.Size]::new(86,30)
        $pathForm.Controls.Add($cancelButton)

        $pathForm.AcceptButton = $okButton
        $pathForm.CancelButton = $cancelButton
        if ($layoutScale -gt 1) { $pathForm.Scale([System.Drawing.SizeF]::new($layoutScale,$layoutScale)) }

        try {
            while ($true) {
                if ($pathForm.ShowDialog($form) -ne [System.Windows.Forms.DialogResult]::OK) {
                    return $null
                }

                $selectedPath = [string]$pathBox.Text
                if (-not [string]::IsNullOrWhiteSpace($selectedPath)) {
                    $selectedPath = $selectedPath.Trim()
                }

                if (-not [string]::IsNullOrWhiteSpace($selectedPath) -and [System.IO.Directory]::Exists($selectedPath)) {
                    return $selectedPath
                }

                [void][System.Windows.Forms.MessageBox]::Show(
                    $pathForm,
                    'The specified output folder does not exist. Enter an existing folder path.',
                    'WindowsDeviceLink',
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                )
            }
        }
        finally {
            $pathForm.Dispose()
        }
    }

    function Invoke-GuiExport {
        if ($script:WdlGuiBusy) { return }

        Set-GuiBusy -Busy $true -StatusText 'Choose export folder...'

        try {
            $selectedPath = Select-GuiExportDirectory
            if ([string]::IsNullOrWhiteSpace($selectedPath)) {
                Set-GuiStatus 'Export cancelled'
                return
            }

            Set-GuiStatus 'Exporting DeviceLink CSV...'
            Write-GuiConsole -Message "Get-WindowsDeviceLink -OutputDirectory '$selectedPath'" -Command

            $deviceLinkParameters = Get-GuiOperationParameters
            $deviceLinkParameters.OutputDirectory = $selectedPath
            $file = Get-WindowsDeviceLink @deviceLinkParameters
            Write-GuiObject $file

            [void][System.Windows.Forms.MessageBox]::Show(
                $form,
                ('Exported to:' + [Environment]::NewLine + $file.FullName),
                'WindowsDeviceLink',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information
            )

            Refresh-LocalView
        }
        catch { Show-GuiError $_.Exception.Message }
        finally {
            Set-GuiBusy -Busy $false
        }
    }

    function Invoke-GuiAssociate {
        if ($script:WdlGuiBusy) { return }

        if ($isWinPE) {
            Show-GuiError 'Association is not available in Windows PE. Pre-associate the device now; association is completed automatically during Windows OOBE.'
            return
        }

        $targetId = Get-SelectedTenantId
        if (($backendMode -or $hasDirectTenantCatalog) -and [string]::IsNullOrWhiteSpace($targetId)) {
            Show-GuiError 'Select a target tenant first.'
            return
        }

        try { $requestedName = Get-GuiRequestedDeviceName }
        catch { Show-GuiError $_.Exception.Message; return }
        if ($requestedName.Length -gt 0) {
            $nameTargetId = if ($targetId) { $targetId } else { [string]$script:WdlGuiSessionTenantId }
            if (-not (Confirm-GuiAction -Title 'Assign name and associate' -Message "Assign '$requestedName' in tenant '$nameTargetId' before completing Device Association? Completion will be blocked if the name cannot be verified." -DefaultNo)) { return }
        }
        Set-GuiBusy -Busy $true -StatusText 'Associating device...'
        try {
            if ($backendMode) {
                $assignmentParameters = Get-GuiBackendParameters
                $assignmentParameters.TargetTenantId = [guid]$targetId
                if ($requestedName) { $assignmentParameters.DeviceName = $requestedName }
                $assignmentParameters.Confirm = $false
                $runtimeParameters = Get-GuiOperationParameters
                foreach ($key in $runtimeParameters.Keys) { $assignmentParameters[$key] = $runtimeParameters[$key] }

                $cloudState = if ($script:WdlGuiCloudStatus) { ([string]$script:WdlGuiCloudStatus.AssociationState).Trim().ToLowerInvariant() } else { '' }
                $cloudTenantId = if ($script:WdlGuiCloudStatus) { [string]$script:WdlGuiCloudStatus.TenantId } else { '' }
                if ($script:WdlGuiLocalAssociation -and [string]$script:WdlGuiLocalAssociation.FirmwareState -eq '2/4' -and
                    $cloudState -eq 'associated' -and $cloudTenantId -ieq $targetId) {
                    $assignmentParameters.RepairExistingAssociation = $true
                    Write-GuiConsole -Message 'Same-tenant repair required: replacing the stale cloud association with the current local identity.'
                }

                $assignmentCommand = "Set-WindowsDeviceLinkTenant -BackendUri <configured> -TargetTenantId $targetId"
                if ($requestedName) { $assignmentCommand += " -DeviceName '$requestedName'" }
                Write-GuiConsole -Message $assignmentCommand -Command
                $assignmentResults = @(Invoke-GuiInformationCommand -ScriptBlock {
                    Set-WindowsDeviceLinkTenantCore @assignmentParameters
                })
                $assignment = $assignmentResults | Select-Object -Last 1
                Write-GuiObject $assignment
                if ($assignment.Success -ne $true -or ($requestedName -and $assignment.NameUpdateResult.Success -ne $true)) {
                    throw ("Local association was not started because tenant assignment or the requested name was not verified. " + [string]$assignment.Message)
                }

                Write-GuiConsole -Message 'Complete-WindowsDeviceLinkAssociation' -Command
                $completionResults = @(Invoke-GuiInformationCommand -ScriptBlock {
                    Complete-WindowsDeviceLinkAssociation -TimeoutSeconds $TimeoutSeconds -Confirm:$false
                })
                $result = $completionResults | Select-Object -Last 1
                if ($requestedName) { $result | Add-Member -NotePropertyName NameUpdateResult -NotePropertyValue $assignment.NameUpdateResult -Force }
            }
            else {
                $parameters = Get-GuiAuthParameters
                $runtimeParameters = Get-GuiOperationParameters
                foreach ($key in $runtimeParameters.Keys) { $parameters[$key] = $runtimeParameters[$key] }
                $parameters.Associate = $true
                if ($requestedName) { $parameters.DeviceName = $requestedName }
                $parameters.Confirm = $false

                Write-GuiConsole -Message "Initialize-WindowsDeviceLink -Method $Method -Associate" -Command
                $resultObjects = New-Object System.Collections.Generic.List[object]
                & {
                    Initialize-WindowsDeviceLinkCore @parameters
                } 6>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.InformationRecord]) {
                        $message = [string]$_.MessageData
                        if ($message) { Write-GuiConsole -Message $message }
                    }
                    else { $resultObjects.Add($_) }
                    [System.Windows.Forms.Application]::DoEvents()
                }
                $result = @($resultObjects.ToArray()) | Select-Object -Last 1
                if (-not $result -or [string]$result.Action -eq 'Blocked' -or [string]$result.AfterState -ne 'Associated') {
                    throw ("Device association was not verified. " + [string]$result.Message)
                }
            }

            Write-GuiObject $result

            $expectedTenant = if ($targetId) { $targetId } elseif ($script:WdlGuiSessionTenantId) { [string]$script:WdlGuiSessionTenantId } else { [string]$result.AfterStatus.TenantId }
            if ([string]::IsNullOrWhiteSpace($expectedTenant)) {
                throw 'The intended target tenant could not be established for association verification.'
            }
            $script:WdlGuiCloudStatus = $null
            Refresh-LocalView
            if (-not $script:WdlGuiLocalAssociation -or [string]$script:WdlGuiLocalAssociation.FirmwareState -ne '4/4') {
                throw 'Device association completion could not be verified in the local firmware state.'
            }
            $verifiedCloud = Refresh-CloudView -WriteCommand
            Write-GuiObject $verifiedCloud
            Assert-GuiCloudStatus -CloudStatus $verifiedCloud -ExpectedState Associated -ExpectedTenantId $expectedTenant
            if ($requestedName -and $result.NameUpdateResult.Success -ne $true) {
                throw ([string]$result.Message)
            }
            Sync-GuiAssignedNameInput -DiscardDraft
            Set-GuiStatus 'Association completed and verified'
        }
        catch {
            Set-GuiStatus 'Association failed or requires verification'
            if ($backendMode) { try { $cloud = Refresh-CloudView; Write-GuiObject $cloud } catch {} }
            Show-GuiError $_.Exception.Message
        }
        finally { Set-GuiBusy -Busy $false }
    }

    function Invoke-GuiCloudOffboard {
        if ($script:WdlGuiBusy) { return }

        if (-not (Confirm-GuiAction -Title 'Cloud offboarding' -Message 'Remove only the tenant-side Device Association record? Local DeviceLink firmware will remain unchanged.')) {
            return
        }

        Set-GuiBusy -Busy $true -StatusText 'Removing cloud association...'
        try {
            if ($backendMode) {
                $serialNumber = ([string](Get-CimInstance -ClassName Win32_BIOS -ErrorAction Stop).SerialNumber).Trim()
                $sourceTenantId = if ($script:WdlGuiCloudStatus) { [string]$script:WdlGuiCloudStatus.TenantId } else { $null }
                $credential = New-Object System.Management.Automation.PSCredential('api-key',$BackendApiKey)
                $plainKey = $null
                try {
                    $plainKey = $credential.GetNetworkCredential().Password
                    Write-GuiConsole -Message 'Invoke backend cloud offboarding' -Command
                    $result = Invoke-WindowsDeviceLinkBackendOffboard -BackendUri $BackendUri -BackendApiKey $plainKey -SerialNumber $serialNumber -SourceTenantId $sourceTenantId -TimeoutSeconds $TimeoutSeconds
                }
                finally { $plainKey=$null; $credential=$null }

                Write-GuiObject $result
                Refresh-LocalView
                $verifiedCloud = Refresh-CloudView -WriteCommand
                Write-GuiObject $verifiedCloud
                Assert-GuiCloudStatus -CloudStatus $verifiedCloud -ExpectedState NotAssociated
                Set-GuiStatus 'Cloud offboarding completed and verified'
                return
            }

            $parameters = Get-GuiAuthParameters
            $parameters.Confirm = $false

            Write-GuiConsole -Message "Remove-WindowsDeviceLinkAssociation -Method $Method" -Command
            $removalResults = @(Invoke-GuiInformationCommand -ScriptBlock {
                Remove-WindowsDeviceLinkAssociationCore @parameters
            })
            $result = $removalResults | Select-Object -Last 1
            Write-GuiObject $result

            $script:WdlGuiCloudStatus = $null
            Sync-GuiAssignedNameInput -DiscardDraft
            $ui.CloudState.Text = 'Not checked'
            $ui.CloudTenant.Text = 'Not checked'
            $ui.CloudId.Text = 'Not checked'
            $ui.CloudChecked.Text = 'Not checked'
            $ui.CloudAccent.BackColor = $colorCardAccent
            $cloudCard.BackColor = $colorCardTint

            Refresh-LocalView
            Set-GuiStatus 'Cloud offboarding completed'
        }
        catch {
            $message = [string]$_.Exception.Message
            if ($message -like "No Device Association record was found for serial number *") {
                $noChangeMessage = 'No cloud association was found. Nothing was removed.'
                Write-GuiConsole -Message $noChangeMessage
                $script:WdlGuiCloudStatus = $null
                Sync-GuiAssignedNameInput -DiscardDraft
                $ui.CloudState.Text = 'Not associated'
                $ui.CloudTenant.Text = 'None'
                $ui.CloudId.Text = 'None'
                $ui.CloudChecked.Text = (Get-Date).ToString('HH:mm:ss')
                $ui.CloudAccent.BackColor = $colorCardAccent
                $cloudCard.BackColor = $colorCardTint
                Refresh-LocalView
                Set-GuiStatus $noChangeMessage
                [void][System.Windows.Forms.MessageBox]::Show(
                    $form,
                    $noChangeMessage,
                    'WindowsDeviceLink',
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Information
                )
            }
            else {
                Set-GuiStatus 'Cloud offboarding failed or requires verification'
                Show-GuiError $message
            }
        }
        finally { Set-GuiBusy -Busy $false }
    }

    function Invoke-GuiLocalOffboard {
        if ($script:WdlGuiBusy) { return }

        if (-not (Test-GuiLocalResetAvailable)) {
            Set-GuiStatus 'Local reset is unavailable for the current mode or device state'
            return
        }

        $message = @(
            'Reset all known local DeviceLink UEFI variables?'
            ''
            'No online check will be performed. The device may still be registered in the cloud, even if it is not present in a previously checked tenant.'
            'Any cloud Device Association registration remains unchanged. Only the organization managing that registration can remove it.'
            ''
            'This does not remove Intune enrollment, the Entra device, or classic Windows Autopilot registration.'
            'Windows may create a new local base identity automatically.'
            ''
            'Continue with the local reset only?'
        ) -join [Environment]::NewLine

        if (-not (Confirm-GuiAction -Title 'Reset local state only' -Message $message -DefaultNo)) {
            return
        }

        Set-GuiBusy -Busy $true -StatusText 'Resetting local DeviceLink state...'
        try {
            Write-GuiConsole -Message 'Local reset only: no online check is performed; any cloud registration remains unchanged.' -Warning
            Write-GuiConsole -Message 'Reset-WindowsDeviceLinkFirmwareState' -Command
            $result = Reset-WindowsDeviceLinkFirmwareState -Confirm:$false
            Write-GuiObject $result

            Refresh-LocalView
            Set-GuiStatus 'Local state reset; cloud registration unchanged'
        }
        catch {
            Set-GuiStatus 'Local offboarding failed'
            Show-GuiError $_.Exception.Message
        }
        finally { Set-GuiBusy -Busy $false }
    }

    function Invoke-GuiFullOffboard {
        if ($script:WdlGuiBusy) { return }

        $message = @(
            'This performs full DeviceLink offboarding:'
            ''
            '1. Verify tenant-side Device Association state'
            '2. Remove the cloud Device Association if present'
            '3. Reset all known local DeviceLink UEFI variables'
            ''
            'This does not remove the Entra device or MDM enrollment record.'
            ''
            'Continue?'
        ) -join [Environment]::NewLine

        if (-not (Confirm-GuiAction -Title 'Full DeviceLink offboarding' -Message $message)) {
            return
        }

        Set-GuiBusy -Busy $true -StatusText 'Performing full offboarding...'
        $effectiveAccessToken = $null
        try {
            if ($backendMode) {
                $serialNumber = ([string](Get-CimInstance -ClassName Win32_BIOS -ErrorAction Stop).SerialNumber).Trim()
                $sourceTenantId = if ($script:WdlGuiCloudStatus) { [string]$script:WdlGuiCloudStatus.TenantId } else { $null }
                $credential = New-Object System.Management.Automation.PSCredential('api-key',$BackendApiKey)
                $plainKey = $null
                try {
                    $plainKey = $credential.GetNetworkCredential().Password
                    Write-GuiConsole -Message 'Invoke backend cloud offboarding' -Command
                    $removed = Invoke-WindowsDeviceLinkBackendOffboard -BackendUri $BackendUri -BackendApiKey $plainKey -SerialNumber $serialNumber -SourceTenantId $sourceTenantId -TimeoutSeconds $TimeoutSeconds
                }
                finally { $plainKey=$null; $credential=$null }
                Write-GuiObject $removed

                Write-GuiConsole -Message 'Reset-WindowsDeviceLinkFirmwareState' -Command
                $reset = Reset-WindowsDeviceLinkFirmwareState -Confirm:$false
                Write-GuiObject $reset

                $script:WdlGuiCloudStatus = $null
                Refresh-LocalView
                $verifiedCloud = Refresh-CloudView -WriteCommand
                Write-GuiObject $verifiedCloud
                Assert-GuiCloudStatus -CloudStatus $verifiedCloud -ExpectedState NotAssociated
                Set-GuiStatus 'Full offboarding completed and verified'
                return
            }

            $auth = Get-GuiAuthParameters
            $effectiveAuth = @{}
            foreach ($key in $auth.Keys) { $effectiveAuth[$key] = $auth[$key] }

            if ($effectiveAuth.Method -eq 'DeviceCode') {
                Write-GuiConsole -Message 'Acquiring one DeviceCode token for the complete offboarding flow.' -Command

                $tokenParameters = @{}
                if ($auth.ContainsKey('TenantId')) { $tokenParameters.TenantId = $auth.TenantId }
                if ($auth.ContainsKey('ClientId')) { $tokenParameters.ClientId = $auth.ClientId }

                $tokenResults = @(Invoke-GuiInformationCommand -ScriptBlock {
                    Get-WindowsDeviceLinkDeviceCodeToken @tokenParameters
                })
                $token = $tokenResults | Select-Object -Last 1

                if (-not $token -or [string]::IsNullOrWhiteSpace([string]$token.AccessToken)) {
                    throw 'Device code authentication did not return an access token.'
                }

                $effectiveAccessToken = ConvertTo-SecureString ([string]$token.AccessToken) -AsPlainText -Force
                $effectiveAuth = @{
                    Method = 'AccessToken'
                    AccessToken = $effectiveAccessToken
                    Environment = $Environment
                    ClientTimeout = $ClientTimeout
                }
                if ($token.TenantId) {
                    $effectiveAuth.TenantId = [string]$token.TenantId
                }

                $token = $null
                Write-GuiConsole -Message 'DeviceCode token acquired once; reusing it for cloud verification and removal.'
            }

            $statusParameters = @{}
            foreach ($key in $effectiveAuth.Keys) { $statusParameters[$key] = $effectiveAuth[$key] }
            $runtimeParameters = Get-GuiOperationParameters
            foreach ($key in $runtimeParameters.Keys) {
                $statusParameters[$key] = $runtimeParameters[$key]
            }
            $statusParameters.Online = $true

            $displayMethod = $Method
            Write-GuiConsole -Message "Get-WindowsDeviceLinkStatus -Online -Method $displayMethod" -Command
            $cloudResults = @(Invoke-GuiInformationCommand -ScriptBlock {
                Get-WindowsDeviceLinkStatusCore @statusParameters
            })
            $cloud = $cloudResults | Select-Object -Last 1
            Write-GuiObject $cloud

            if ($null -eq $cloud.AssociationPresent -or [string]$cloud.AssociationState -eq 'Unknown') {
                throw 'Cloud Device Association state is indeterminate. Local firmware was not reset.'
            }

            if ($cloud.AssociationPresent) {
                $removeParameters = @{}
                foreach ($key in $effectiveAuth.Keys) { $removeParameters[$key] = $effectiveAuth[$key] }
                $removeParameters.Confirm = $false

                Write-GuiConsole -Message "Remove-WindowsDeviceLinkAssociation -Method $displayMethod" -Command
                $removeResults = @(Invoke-GuiInformationCommand -ScriptBlock {
                    Remove-WindowsDeviceLinkAssociationCore @removeParameters
                })
                $removed = $removeResults | Select-Object -Last 1
                Write-GuiObject $removed
            }
            else {
                Write-GuiConsole -Message 'No tenant-side Device Association exists. Cloud removal skipped.'
            }

            Write-GuiConsole -Message 'Reset-WindowsDeviceLinkFirmwareState' -Command
            $reset = Reset-WindowsDeviceLinkFirmwareState -Confirm:$false
            Write-GuiObject $reset

            $script:WdlGuiCloudStatus = $null
            Sync-GuiAssignedNameInput -DiscardDraft
            $ui.CloudState.Text = 'Not checked'
            $ui.CloudTenant.Text = 'Not checked'
            $ui.CloudId.Text = 'Not checked'
            $ui.CloudChecked.Text = 'Not checked'
            $ui.CloudAccent.BackColor = $colorCardAccent
            $cloudCard.BackColor = $colorCardTint

            Refresh-LocalView
            Set-GuiStatus 'Full offboarding completed'
        }
        catch {
            Set-GuiStatus 'Full offboarding failed or requires verification'
            Show-GuiError $_.Exception.Message
        }
        finally {
            $effectiveAccessToken = $null
            Set-GuiBusy -Busy $false
        }
    }

    $btnSignIn.Add_Click({ Invoke-GuiSignIn })
    $btnRefresh.Add_Click({ Invoke-GuiRefresh })
    $btnAssign.Add_Click({ Invoke-GuiTenantAssignment })
    $btnUpdateName.Add_Click({ Invoke-GuiUpdateAssignedName })
    $assignedNameInput.Add_TextChanged({ Update-GuiAssignedNameDraft; if (-not $script:WdlGuiBusy) { Set-GuiCapabilities } })
    $btnOnline.Add_Click({ Invoke-GuiOnline })
    $btnExport.Add_Click({ Invoke-GuiExport })
    $btnAssociate.Add_Click({ Invoke-GuiAssociate })
    $btnCloudOffboard.Add_Click({ Invoke-GuiCloudOffboard })
    $btnLocalOffboard.Add_Click({ Invoke-GuiLocalOffboard })
    $btnFullOffboard.Add_Click({ Invoke-GuiFullOffboard })

    $tenantSelector.Add_SelectedIndexChanged({
        if (-not $script:WdlGuiBusy) {
            $selectedTenant = Get-SelectedTenantId
            Sync-GuiAssignedNameInput -DiscardDraft
            if (-not $backendMode) {
                if ($script:WdlGuiSessionAuthenticated) {
                    Clear-GuiSessionAuthentication
                    Write-GuiConsole -Message 'Target tenant changed; sign in again to create a Direct-mode session for the selected tenant.'
                }
                $ui.TenantScope.Text = if ($selectedTenant) { Get-TenantDisplayName -TenantId $selectedTenant } else { 'Determined by sign-in' }
            }
            Set-GuiCapabilities
        }
    })

    $btnClearActivity.Add_Click({
        $consoleBox.Clear()
        Write-GuiConsole -Message 'Activity log cleared.'
    })

    $btnCopyActivity.Add_Click({
        if ([string]::IsNullOrWhiteSpace($consoleBox.Text)) {
            Set-GuiStatus 'Activity log is empty.'
            return
        }

        try {
            [System.Windows.Forms.Clipboard]::SetText($consoleBox.Text)
            Set-GuiStatus 'Activity log copied to clipboard.'
        }
        catch {
            Set-GuiStatus 'Could not copy the activity log.'
            [System.Windows.Forms.MessageBox]::Show(
                "Could not copy the activity log to the clipboard.`r`n`r`n$($_.Exception.Message)",
                'WindowsDeviceLink',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
        }
    })

    $form.Add_FormClosing({
        param($sender,$eventArgs)

        if ($script:WdlGuiBusy) {
            $eventArgs.Cancel = $true
            Write-GuiConsole -Message 'Close request ignored because an operation is still running.'
        }
        else {
            Clear-GuiSessionAuthentication
        }
    })

    $form.Add_Shown({
        $environmentName = if ($isWinPE) { 'Windows PE' } else { 'Windows' }
        $connectionText = if ($backendMode) { 'Backend mode' } else { "Direct mode; authentication method: $Method" }
        Write-GuiConsole -Message "WindowsDeviceLink dashboard opened in $environmentName. $connectionText."
        Set-GuiBusy -Busy $true -StatusText 'Loading local state...'
        try {
            Refresh-LocalView
            if ($backendMode) {
                try {
                    Set-GuiStatus 'Checking cloud association...'
                    $cloud = Refresh-CloudView -WriteCommand
                    Write-GuiObject $cloud
                    Assert-GuiCloudStatus -CloudStatus $cloud
                    Set-GuiStatus 'Device and cloud state loaded'
                }
                catch {
                    $ui.CloudState.Text = 'Check failed'
                    $ui.CloudTenant.Text = 'Unavailable'
                    $ui.CloudId.Text = 'Unavailable'
                    $ui.CloudChecked.Text = (Get-Date).ToString('HH:mm:ss')
                    $ui.CloudAccent.BackColor = $colorCardAccent
                    $cloudCard.BackColor = $colorCardTint
                    Write-GuiConsole -Message ("Automatic cloud check failed: " + $_.Exception.Message) -ErrorMessage
                    Set-GuiStatus 'Local state loaded; cloud check unavailable'
                }
            }
            else {
                Set-GuiStatus 'Local state loaded; sign in to check the cloud association'
            }
        }
        catch { Show-GuiError $_.Exception.Message }
        finally { Set-GuiBusy -Busy $false }
    })

    # Scale the design bounds once. Resizing only redistributes the available space.
    # Reapplying the factor during Resize would accumulate rounding errors.
    if ($layoutScale -gt 1) {
        $content.Scale([System.Drawing.SizeF]::new($layoutScale,$layoutScale))
        $form.PerformLayout()
    }
    function Set-GuiControlMetrics {
        # Reserve one line in both idle and busy states. The footer is a
        # sibling of the scaled content and gets its padding only once.
        $statusBar.Height = [Math]::Max([int](16 * $layoutScale),$statusLabel.PreferredSize.Height) + $statusBar.Padding.Vertical

        # WinPE may substitute fonts. Desktop text metrics also round differently
        # at fractional DPI. Keep every action legible, including both Remove buttons.
        foreach ($button in ($allActionButtons + @($btnCopyActivity,$btnClearActivity))) {
            $button.Width = [Math]::Max($button.Width,$button.PreferredSize.Width)
        }
        # The compact Activity buttons can need one extra pixel at 96 DPI.
        # Keep them aligned and only move the log if the header runs out of space.
        $activityButtonHeight = [Math]::Max($btnCopyActivity.Height,$btnClearActivity.Height)
        $activityButtonHeight = [Math]::Max($activityButtonHeight,$btnCopyActivity.PreferredSize.Height)
        $activityButtonHeight = [Math]::Max($activityButtonHeight,$btnClearActivity.PreferredSize.Height)
        $btnCopyActivity.Height = $activityButtonHeight
        $btnClearActivity.Height = $activityButtonHeight
        $activityCard.Top = [Math]::Max($activityCard.Top,($activityTitle.Top + $activityButtonHeight + [int]$layoutScale))

        $btnAssociateHost.Width = $btnAssociate.Width
        foreach ($card in @($deviceCard,$connectionCard,$associationCard,$cloudCard)) {
            $captionWidth = 0
            foreach ($label in $card.Controls) {
                if ([string]$label.Tag -like 'Caption:*') {
                    $captionWidth = [Math]::Max($captionWidth,[Math]::Max($label.Width,$label.PreferredSize.Width))
                }
            }
            foreach ($label in $card.Controls) {
                if ([string]$label.Tag -like 'Caption:*') { $label.Width = $captionWidth }
                if ([string]$label.Tag -like 'Value:*') { $label.Left = $captionWidth + [int](20 * $layoutScale) }
            }
        }
        # A scaled 17 px heading can be shorter than the font's line height.
        # Use the top padding for extra height, keeping the description and
        # separator in place. Anchor to the scaled bounds on every Load.
        $textRows = @(
            @{ Title=$targetTenantTitle; Description=$targetTenantDescription }
            @{ Title=$assignedNameTitle; Description=$assignedNameDescription }
            @{ Title=$assignmentTitle; Description=$assignmentDescription }
            $rowTools
            $rowExport
            $rowOffboard
        )
        $lineGap = [Math]::Max(1,[int]$layoutScale)
        foreach ($row in $textRows) {
            $heading = $row.Title
            $bottom = $row.Description.Top - $lineGap
            $height = [Math]::Max($heading.Height,$heading.PreferredSize.Height)
            $heading.Top = [Math]::Max(0,[Math]::Min($heading.Top,$bottom - $height))
            $heading.Height = [Math]::Min($height,$bottom)
        }

        # Single-line edit controls use the native preferred height, which can
        # differ from the scaled design height. Centre them in their own rows.
        $tenantSelector.Top = [int](($targetTenantRow.Height - $tenantSelector.Height) / 2)
        $assignedNameInput.Top = [int](($assignedNameRow.Height - $assignedNameInput.Height) / 2)
    }

    function Resize-GuiLayout {
        $inset = [int](16 * $layoutScale)
        $gap = [int](14 * $layoutScale)
        $buttonGap = [int](8 * $layoutScale)
        if ($content.ClientSize.Width -le 0 -or $content.ClientSize.Height -le 0) { return }
        $activityTop = $activityCard.Top - $content.AutoScrollPosition.Y
        $minimumLogHeight = if ($isWinPE) { [int](66 * $layoutScale) } else { [int](96 * $layoutScale) }
        $requiredHeight = $activityTop + $minimumLogHeight + 2
        # Decide whether to scroll before measuring the usable row width. A
        # vertical scrollbar consumes client width even when the form did not resize.
        if ($requiredHeight -gt $content.ClientSize.Height) {
            $content.AutoScroll = $true
            $content.AutoScrollMinSize = [System.Drawing.Size]::new(1,$requiredHeight)
        }
        else {
            $content.AutoScrollMinSize = [System.Drawing.Size]::Empty
            $content.AutoScroll = $false
            $content.VerticalScroll.Value = 0
        }
        $fullWidth = [Math]::Max(1,$content.ClientSize.Width - 2 * $inset)
        $halfWidth = [int][Math]::Floor(($fullWidth - $gap) / 2)
        $connectionCard.Left = $deviceCard.Left + $halfWidth + $gap
        $cloudCard.Left = $connectionCard.Left

        foreach ($card in @($deviceCard,$connectionCard,$associationCard,$cloudCard)) {
            $card.Width = $halfWidth
            foreach ($control in $card.Controls) {
                if ([string]$control.Tag -like 'Value:*') {
                    $control.Width = [Math]::Max(1,$halfWidth - $control.Left - $gap)
                }
            }
        }

        $assignmentPanel.Width = $fullWidth
        $targetTenantRow.Width = $fullWidth
        $assignedNameRow.Width = $fullWidth
        $btnUpdateName.Left = $fullWidth - $inset - $btnUpdateName.Width
        $assignedNameInput.Left = $btnUpdateName.Left - $buttonGap - $assignedNameInput.Width
        $assignedNameDescription.Width = [Math]::Max(1,$assignedNameInput.Left - 2 * $gap)
        $assignedNameTitle.Width = $assignedNameDescription.Width
        $btnSignIn.Left = $fullWidth - $inset - $btnSignIn.Width
        $targetValueRight = if ($usesInteractiveUserAuthentication) { $btnSignIn.Left - $buttonGap } else { $fullWidth - $inset }
        if ($showTenantSelector) {
            $tenantSelector.Left = $targetValueRight - $tenantSelector.Width
            $targetTenantDescription.Width = [Math]::Max(1,$tenantSelector.Left - 2 * $gap)
        }
        else {
            $targetTenantValue.Left = [int](360 * $layoutScale)
            $targetTenantDescription.Width = $targetTenantValue.Left - 2 * $gap
            $targetTenantValue.Width = [Math]::Max(1,$targetValueRight - $targetTenantValue.Left)
        }
        $targetTenantTitle.Width = $targetTenantDescription.Width
        $actionsPanel.Width = $fullWidth
        $assignmentRow.Width = $fullWidth
        $btnAssociateHost.Left = $fullWidth - $inset - $btnAssociateHost.Width
        $btnAssign.Left = $btnAssociateHost.Left - $buttonGap - $btnAssign.Width
        $assignmentDescription.Width = [Math]::Max(1,$btnAssign.Left - 2 * $gap)
        $assignmentTitle.Width = $assignmentDescription.Width
        $assignmentSeparator.Width = $fullWidth - 2 * $gap

        $btnClearActivity.Left = $actionsPanel.Right - $inset - $btnClearActivity.Width
        $btnCopyActivity.Left = $btnClearActivity.Left - $buttonGap - $btnCopyActivity.Width
        $btnClearActivity.Top = $activityTitle.Top
        $btnCopyActivity.Top = $activityTitle.Top
        $activityCard.Width = $fullWidth
        $consoleBox.Width = $fullWidth - 2 * $consoleBox.Left

        # Let Activity consume the remaining client area instead of leaving an
        # unused band below the log on taller WinPE and Windows displays.
        $activityHeight = [Math]::Max($minimumLogHeight,$content.ClientSize.Height - $activityTop - [int](12 * $layoutScale))
        $activityCard.Height = $activityHeight
        $consoleBox.Height = $activityHeight - [int](22 * $layoutScale)

        foreach ($row in @($rowTools,$rowExport,$rowOffboard)) {
            $row.Panel.Width = $fullWidth

            $buttons = @($row.Buttons)
            $right = $fullWidth - $inset
            for ($i = $buttons.Count - 1; $i -ge 0; $i--) {
                $right -= $buttons[$i].Width
                $buttons[$i].Left = $right
                $right -= $buttonGap
            }

            $row.Description.Width = [Math]::Max(1,$buttons[0].Left - 2 * $gap)
            $row.Title.Width = $row.Description.Width
            if ($row.Separator) { $row.Separator.Width = $assignmentSeparator.Width }
        }
    }

    Set-GuiControlMetrics
    $form.Add_Resize({ Resize-GuiLayout })
    # Recheck the real viewport after Windows has created the native handles,
    # including the status bar and any vertical scrollbar.
    $form.Add_Load({
        Set-GuiControlMetrics
        Resize-GuiLayout
    })

    try {
        Resize-GuiLayout
        [void]$form.ShowDialog()
    }
    finally {
        $toolTip.Dispose()
        $form.Dispose()
        if ($formIcon) { $formIcon.Dispose() }
        Remove-Variable WdlGuiLocalAssociation -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable WdlGuiCloudStatus -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable WdlGuiBusy -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable WdlGuiSupport -Scope Script -ErrorAction SilentlyContinue
    }
}

