<#
WindowsDeviceLink GUI contract validation.

This test is hardware-independent and does not open the GUI.
#>

[CmdletBinding()]
param([string]$ModulePath)

$ErrorActionPreference = 'Stop'

if (-not $ModulePath) {
    $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1'
}

$resolvedModulePath = (Resolve-Path -LiteralPath $ModulePath).Path
Remove-Module WindowsDeviceLink -Force -ErrorAction SilentlyContinue
Import-Module $resolvedModulePath -Force -ErrorAction Stop

$command = Get-Command Show-WindowsDeviceLink -Module WindowsDeviceLink -ErrorAction Stop
$source = $command.ScriptBlock.ToString()

if ($command.Parameters.ContainsKey('WhatIf') -or $command.Parameters.ContainsKey('Confirm')) {
    throw 'FAIL: Show-WindowsDeviceLink itself must not expose mutation controls; state-changing actions are delegated to guarded cmdlets after explicit GUI confirmation.'
}

if (-not $command.Parameters.ContainsKey('Method')) {
    throw 'FAIL: Show-WindowsDeviceLink must expose -Method.'
}
if (-not $command.Parameters.ContainsKey('Configuration') -or $command.Parameters['Configuration'].ParameterType -ne [string]) {
    throw 'FAIL: Show-WindowsDeviceLink must expose one string Configuration parameter.'
}
foreach ($oldParameter in @('Tenants','TenantsUri','TenantsPath')) {
    if ($command.Parameters.ContainsKey($oldParameter)) { throw "FAIL: Obsolete parameter $oldParameter remains." }
}
if (-not $command.Parameters.ContainsKey('WindowsManagementServicePath')) {
    throw 'FAIL: Show-WindowsDeviceLink must expose -WindowsManagementServicePath for Windows PE runtime selection.'
}
foreach ($parameterName in @('BackendUri','BackendApiKey','ViewMode')) {
    if (-not $command.Parameters.ContainsKey($parameterName)) { throw "FAIL: Show-WindowsDeviceLink must expose -$parameterName." }
}
if ($command.Parameters['BackendApiKey'].ParameterType -ne [securestring]) {
    throw 'FAIL: Show-WindowsDeviceLink -BackendApiKey must be SecureString.'
}
$methodParameter = $command.Parameters['Method']
$validateSet = @($methodParameter.Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] } | Select-Object -First 1)
if (-not $validateSet -or 'Interactive' -notin $validateSet.ValidValues) {
    throw 'FAIL: Show-WindowsDeviceLink -Method must continue to support Interactive.'
}

$methodParameterAst = $command.ScriptBlock.Ast.FindAll(
    {
        param($ast)

        $ast -is [System.Management.Automation.Language.ParameterAst] -and
        $ast.Name.VariablePath.UserPath -eq 'Method'
    },
    $true
) | Select-Object -First 1

if (-not $methodParameterAst) {
    throw 'FAIL: Show-WindowsDeviceLink Method parameter AST could not be resolved.'
}

if ($methodParameterAst.DefaultValue) {
    throw 'FAIL: Show-WindowsDeviceLink -Method must not have a static parameter default; the GUI resolves the default by environment.'
}

$environmentAwareDefault = '$Method = if ($isWinPE) { ''DeviceCode'' } else { ''Interactive'' }'
if ($source -notmatch [regex]::Escape($environmentAwareDefault)) {
    throw 'FAIL: Show-WindowsDeviceLink must default to DeviceCode in Windows PE and Interactive on full Windows when -Method is omitted.'
}


foreach ($required in @(
    'System.Windows.Forms',
    'ShowDialog',
    'MiniNT',
    'Get-GuiRuntimeParameters',
    'Set-GuiCapabilities',
    'Configuration',
    'Get-SelectedClientId',
    'fixedConfigurationTenantId',
    'Read-WindowsDeviceLinkConfiguration',
    'WindowsManagementServicePath',
    'Windows PE',
    'Association is not available in Windows PE',
    'btnAssociateHost',
    'Get-WindowsDeviceLinkLocalAssociation',
    'Get-GuiOperationParameters',
    'Get-WindowsDeviceLinkStatus',
    'Get-WindowsDeviceLink',
    'Initialize-WindowsDeviceLink',
    'Remove-WindowsDeviceLinkAssociation',
    'Reset-WindowsDeviceLinkFirmwareState',
    'Associate',
    'Full DeviceLink offboarding',
    'No cloud association was found. Nothing was removed.',
    'Set-WindowsDeviceLinkTenant',
    'Assigned device name (optional)',
    'Apply name',
    'Set-WindowsDeviceLinkDeviceNameCore',
    'Invoke-GuiUpdateAssignedName',
    'AssignedDeviceNameKnown',
    'RepairExistingAssociation',
    'Same-tenant repair required',
    'Invoke-WindowsDeviceLinkBackendOffboard',
    'Cloud offboarding completed and verified',
    'Full offboarding completed and verified',
    '$offboardingStatePresent = $cloudPresent -or $localAssociated',
    'Get-WindowsDeviceLinkBackendTenant',
    'Backend mode',
    'Direct mode',
    'Tenant determined by sign-in',
    'Local association',
    'Cloud association',
    "`$assignmentSectionTitle.Text = 'Assignment'",
    "-Title 'Connection'",
    "-Caption 'Manufacturer'",
    "-Caption 'Operating system'",
    '$loadedModule = $MyInvocation.MyCommand.Module',
    '$loadedModule.PrivateData.PSData.Prerelease',
    'Get-WindowsDeviceLinkHostArchitecture',
    '$architecture.OSArchitecture',
    '$environmentDisplayText',
    'PowerShell process:',
    "-Caption 'Tenant scope'",
    "'Caption:Endpoint'",
    'Device association',
    'Status',
    'Export',
    'Offboarding',
    'Last checked',
    'Activity log copied to clipboard.',
    '[System.Windows.Forms.Clipboard]::SetText($consoleBox.Text)',
    '$consoleBox.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical',
    '$consoleBox.WordWrap = $true',
    'Target tenant',
    'Pre-associate',
    'Associate',
    'Remove cloud',
    'Reset local',
    'Remove both',
    'Sign in',
    'Sign out',
    'Signing in...',
    'Waiting for sign-in...',
    '[switch]$Warning',
    'The sign-in window may open behind this window',
    "select 'No, this app only' to avoid registering this device",
    'Actions will target the signed-in tenant.',
    'Disconnect-MgGraph',
    'The authenticated tenant does not match the selected target tenant.',
    '$usesInteractiveUserAuthentication',
    'Non-interactive',
    'Invoke-GuiSignIn',
    'Signed out',
    'Interactive authentication did not complete.',
    'No authenticated Microsoft Graph context was returned.',
    'Signed in; cloud association check failed',
    'Signed in; cloud association loaded',
    'Local state loaded; sign in to check the cloud association',
    'WdlGuiSessionAccessToken',
    'WdlGuiSessionTenantId',
    'WdlGuiSessionAccountName',
    'WdlGuiSessionExpiresUtc',
    'Clear-GuiSessionAuthentication',
    'Clear-GuiSessionAuthentication -ForceGraphDisconnect',
    '[switch]$ForceGraphDisconnect',
    "Method = 'AccessToken'",
    "Write-GuiConsole -Message 'Authenticating once for this Direct-mode UI session.'",
    'the in-memory token will be reused for cloud actions.',
    'Target tenant changed; sign in again to create a Direct-mode session for the selected tenant.',
    'Select a target tenant before signing in or performing a cloud action.',
    '-Configuration cannot be combined with Backend mode, -TenantId or -ClientId. Put Direct tenant/client choices in the configuration.',
    '$hasDirectTenantCatalog',
    '$showTenantSelector',
    'Sign in to select the destination tenant.',
    '$targetTenantRow.Controls.Add($btnSignIn)',
    '$interactiveTenantReady',
    '-not ($usesInteractiveUserAuthentication -and $script:WdlGuiSessionAuthenticated)',
    'Get-GuiWindowDpi -WindowHandle $form.Handle',
    '::GetDpiForWindow($WindowHandle)',
    'Resolve-GuiDpi -WindowDpi $nativeDpi.Window',
    'Get-GuiDesktopSizing -Dpi $displayDpi',
    '$statusBar.Dock = [System.Windows.Forms.DockStyle]::Bottom',
    '$statusLabel = New-Object System.Windows.Forms.Label',
    '$statusLabel.Font = $targetTenantDescription.Font',
    '$statusLabel.AutoEllipsis = $true',
    '$statusLabel.UseMnemonic = $false',
    '$statusLabel.Dock = [System.Windows.Forms.DockStyle]::Fill',
    '$statusProgress.Dock = [System.Windows.Forms.DockStyle]::Right',
    '$statusProgress.Visible = $Busy',
    'Set-GuiControlMetrics',
    '[System.Drawing.GraphicsUnit]::Pixel',
    '$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None',
    '$content.Scale([System.Drawing.SizeF]::new($layoutScale,$layoutScale))',
    '$pathForm.Scale([System.Drawing.SizeF]::new($layoutScale,$layoutScale))',
    '$button.PreferredSize.Width',
    '$label.PreferredSize.Width',
    '$btnAssign.FlatStyle = [System.Windows.Forms.FlatStyle]::Standard',
    'New-GuiFont',
    '$colorCardTint',
    '$colorCardAccent',
    "'Tahoma'",
    "'Assets\WindowsDeviceLink.ico'"
)) {
    if ($source -notmatch [regex]::Escape($required)) {
        throw "FAIL: Show-WindowsDeviceLink is missing expected GUI/delegation contract '$required'."
    }
}

if ($source -match 'AutoScaleMode\]::Dpi|GraphicsUnit\]::Point' -or
    [regex]::Matches($source, '\$content\.Scale\(').Count -ne 1) {
    throw 'FAIL: The GUI must scale text and control bounds exactly once.'
}

# Exercise the packaged sizing and resize helpers with synthetic work areas.
& (Join-Path $PSScriptRoot 'Gui-WinPE-Scaling-Validation.ps1') -GuiScript $command.ScriptBlock

$runtimeHelperPattern = '(?s)function\s+Get-GuiRuntimeParameters\s*\{(?<Body>.*?)\n\s*\}'
$runtimeHelperMatch = [regex]::Match($source,$runtimeHelperPattern)
if (-not $runtimeHelperMatch.Success) {
    throw 'FAIL: GUI runtime-parameter helper was not found.'
}
if ($runtimeHelperMatch.Groups['Body'].Value -match 'TimeoutSeconds') {
    throw 'FAIL: Runtime-only parameters must not pass -TimeoutSeconds to Test-WindowsDeviceLinkSupport.'
}

$operationHelperPattern = '(?s)function\s+Get-GuiOperationParameters\s*\{(?<Body>.*?)\n\s*\}'
$operationHelperMatch = [regex]::Match($source,$operationHelperPattern)
if (-not $operationHelperMatch.Success -or $operationHelperMatch.Groups['Body'].Value -notmatch 'TimeoutSeconds') {
    throw 'FAIL: Operation parameters must include the caller-selected timeout.'
}

foreach ($offboardingEnableContract in @(
    '$btnCloudOffboard.Enabled = $runtimeReady -and $cloudPresent',
    '$btnLocalOffboard.Enabled = Test-GuiLocalResetAvailable',
    '$btnFullOffboard.Enabled = $runtimeReady -and $offboardingStatePresent'
)) {
    if ($source -notmatch [regex]::Escape($offboardingEnableContract)) {
        throw "FAIL: GUI offboarding availability must be based on known removable state: '$offboardingEnableContract'."
    }
}

foreach ($forbidden in @(
    'Invoke-MgGraphRequest',
    'Invoke-WindowsDeviceLinkGraphGet',
    'SetFirmwareEnvironmentVariable',
    'importTenantAssociatedDevice'
)) {
    if ($source -match [regex]::Escape($forbidden)) {
        throw "FAIL: Show-WindowsDeviceLink contains direct lifecycle/backend implementation '$forbidden' instead of delegating to public cmdlets."
    }
}

if ($source -match [regex]::Escape('PlaceholderText')) {
    throw 'FAIL: GUI uses TextBox.PlaceholderText, which is not compatible with Windows PowerShell 5.1 / .NET Framework WinForms.'
}

if ($source -match [regex]::Escape('Show-WindowsDeviceLink is not supported in Windows PE yet')) {
    throw 'FAIL: Show-WindowsDeviceLink must not hard-block Windows PE.'
}

foreach ($inconsistentCloudPlaceholder in @('Not checked yet','Not yet')) {
    if ($source -match [regex]::Escape($inconsistentCloudPlaceholder)) {
        throw "FAIL: Cloud association placeholders must consistently use 'Not checked', not '$inconsistentCloudPlaceholder'."
    }
}

foreach ($cloudField in @('CloudState','CloudTenant','CloudId','CloudChecked')) {
    if ($source -notmatch [regex]::Escape("`$ui.$cloudField.Text = `$cloudPendingText")) {
        throw "FAIL: Cloud association field '$cloudField' must use the shared pending state during lookup."
    }
}

foreach ($cloudPendingState in @('Waiting for sign-in...','Checking...')) {
    if ($source -notmatch [regex]::Escape($cloudPendingState)) {
        throw "FAIL: Cloud association pending state '$cloudPendingState' is missing."
    }
}

foreach ($localField in @('LocalState','Firmware','LinkId','LocalCreated')) {
    if ($source -notmatch [regex]::Escape("`$ui.$localField.Text = 'Not checked'")) {
        throw "FAIL: Local association field '$localField' must use the shared initial 'Not checked' state."
    }
    if ($source -notmatch [regex]::Escape("`$ui.$localField.Text = 'Checking...'")) {
        throw "FAIL: Local association field '$localField' must show the shared 'Checking...' state during refresh."
    }
}

if ($source -notmatch [regex]::Escape("-Title 'Status' -Description 'Refresh local or cloud state.' -Y 46 -Buttons @('Refresh cloud','Refresh local')")) {
    throw 'FAIL: Status actions must contain only cloud and local refresh, in the same order as Offboarding.'
}

if ($source -notmatch [regex]::Escape("-Title 'Export' -Description 'Export DeviceLink CSV for manual import in Intune.' -Y 92 -Buttons @('Export CSV')")) {
    throw 'FAIL: CSV export must use its own compact action row with the manual Intune import explanation.'
}

foreach ($layoutContract in @(
    '$targetTenantRow.Size = [System.Drawing.Size]::new(1030,46)',
    '$assignmentPanel = New-Card -Title '''' -X 14 -Y 294 -Width 1030 -Height 46',
    '$btnSignIn.Size = [System.Drawing.Size]::new(118,28)',
    '$assignmentRow.Size = [System.Drawing.Size]::new(1030,46)',
    '$tenantSelector.ItemHeight = [int](22 * $layoutScale)',
    '$tenantSelector.Size = [System.Drawing.Size]::new(220,28)',
    '$actionsPanel.Height = 184'
)) {
    if ($source -notmatch [regex]::Escape($layoutContract)) {
        throw "FAIL: Unified action-row layout contract is missing '$layoutContract'."
    }
}

$associationGuardPattern = '(?s)\$canAssociate\s*=\s*\$runtimeReady\s*-and\s*\[string\]\$support\.Environment\s*-ne\s*''WindowsPE'''
if ($source -notmatch $associationGuardPattern) {
    throw 'FAIL: Association must remain capability-disabled in Windows PE.'
}

if ($source -notmatch '(?s)\$btnAssociate\.Enabled\s*=.*\$canAssociate') {
    throw 'FAIL: Associate button must use the Windows PE-aware association capability.'
}

if ($source -notmatch '(?s)if \(\$backendMode\).*Set-WindowsDeviceLinkTenant.*Complete-WindowsDeviceLinkAssociation') {
    throw 'FAIL: Backend association must ensure tenant assignment before completing the local association.'
}

foreach ($requiredPolish in @(
    'cloudKnownAbsent',
    'alreadyAssociated',
    "-Caption 'Link ID'",
    "-Caption 'Created'",
    "'RegistrationResult'",
    "'BeforeStatus'",
    "'AfterStatus'",
    "'AssociationDetails'"
)) {
    if ($source -notmatch [regex]::Escape($requiredPolish)) {
        throw "FAIL: Show-WindowsDeviceLink is missing expected GUI polish contract '$requiredPolish'."
    }
}

# Exercise the actual nested reset policy and click handler without opening WinForms,
# changing firmware, or authenticating to a tenant.
$resetFunctions = foreach ($name in @('Test-GuiLocalResetAvailable','Invoke-GuiLocalOffboard')) {
    $definition = $command.ScriptBlock.Ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true)
    if (-not $definition) { throw "FAIL: GUI reset function '$name' was not found." }
    $definition.Extent.Text
}
$resetScript = [scriptblock]::Create($resetFunctions -join [Environment]::NewLine)
$localResetCommands = @(
    'Test-GuiLocalResetAvailable','Confirm-GuiAction','Set-GuiBusy','Set-GuiStatus',
    'Write-GuiConsole','Write-GuiObject','Reset-WindowsDeviceLinkFirmwareState',
    'Refresh-LocalView','Show-GuiError'
)
foreach ($invocation in $resetScript.Ast.FindAll({
    param($node) $node -is [System.Management.Automation.Language.CommandAst]
}, $true)) {
    if ($invocation.GetCommandName() -notin $localResetCommands) {
        throw "FAIL: Unexpected command in the local-only reset path: $($invocation.Extent.Text)"
    }
}
$confirmation = $command.ScriptBlock.Ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Confirm-GuiAction'
}, $true)
if ($confirmation.Extent.Text -notmatch '(?s)if \(\$DefaultNo\)\s*\{\s*\[System.Windows.Forms.MessageBoxDefaultButton\]::Button2' -or
    $confirmation.Extent.Text -notmatch 'MessageBoxIcon\]::Warning,\s*\$defaultButton') {
    throw 'FAIL: Reset confirmation must use the No button as its default selection.'
}
$absent = [pscustomobject]@{ AssociationPresent=$false; AssociationState='NotAssociated' }
$present = [pscustomobject]@{ AssociationPresent=$true; AssociationState='Associated' }
$unknown = [pscustomobject]@{ AssociationPresent=$null; AssociationState='Unknown' }
$cases = @(
    @{ Name='Interactive before sign-in'; Method='Interactive'; Cloud=$null; Allowed=$true },
    @{ Name='DeviceCode before sign-in'; Method='DeviceCode'; Cloud=$null; Allowed=$true },
    @{ Name='WinPE DeviceCode before sign-in'; Method='DeviceCode'; WinPE=$true; Cloud=$null; Allowed=$true },
    @{ Name='Interactive unknown cloud'; Method='Interactive'; Cloud=$unknown; Allowed=$true },
    @{ Name='DeviceCode unknown cloud'; Method='DeviceCode'; Cloud=$unknown; Allowed=$true },
    @{ Name='Interactive existing cloud record'; Method='Interactive'; Cloud=$present; Allowed=$true },
    @{ Name='DeviceCode existing cloud record'; Method='DeviceCode'; Cloud=$present; Allowed=$true },
    @{ Name='Interactive absent cloud'; Method='Interactive'; Cloud=$absent; Allowed=$true },
    @{ Name='Backend unchecked'; Backend=$true; Cloud=$null; Allowed=$false },
    @{ Name='Backend unknown'; Backend=$true; Cloud=$unknown; Allowed=$false },
    @{ Name='Backend present'; Backend=$true; Cloud=$present; Allowed=$false },
    @{ Name='Backend absent'; Backend=$true; Cloud=$absent; Allowed=$true },
    @{ Name='Backend cannot use Interactive exception'; Backend=$true; Method='Interactive'; Cloud=$present; Allowed=$false },
    @{ Name='No local firmware'; Method='Interactive'; Firmware='0/4'; Cloud=$absent; Allowed=$false },
    @{ Name='Partial local firmware'; Method='DeviceCode'; Firmware='1/4'; Cloud=$null; Allowed=$false },
    @{ Name='Unsupported runtime'; Method='Interactive'; Unsupported=$true; Cloud=$null; Allowed=$false },
    @{ Name='Base identity'; Method='DeviceCode'; Firmware='2/4'; Cloud=$null; Allowed=$true },
    @{ Name='Cancel reset'; Method='Interactive'; Cloud=$null; Allowed=$true; Cancel=$true },
    @{ Name='Busy reset'; Method='DeviceCode'; Cloud=$null; Allowed=$true; Busy=$true },
    @{ Name='Reset failure'; Method='Interactive'; Cloud=$null; Allowed=$true; FailReset=$true }
)

foreach ($case in $cases) {
    & {
        param($case, $resetScript)
        . $resetScript
        $backendMode = [bool]$case.Backend
        $Method = [string]$case.Method
        $isWinPE = [bool]$case.WinPE
        $script:WdlGuiSessionAuthenticated = $false
        $script:WdlGuiBusy = [bool]$case.Busy
        $script:WdlGuiSupport = [pscustomobject]@{ Supported=(-not $case.Unsupported) }
        $script:WdlGuiLocalAssociation = [pscustomobject]@{
            FirmwareState=$(if ($case.Firmware) { $case.Firmware } else { '4/4' })
        }
        $script:WdlGuiCloudStatus = $case.Cloud
        $script:GuiResetTrace = New-Object System.Collections.Generic.List[string]
        $script:GuiResetPrompt = $null
        $script:GuiResetStatus = $null

        function Confirm-GuiAction {
            param($Title, $Message, [switch]$DefaultNo)
            if (-not $DefaultNo) { throw 'Local reset confirmation must default to No.' }
            $script:GuiResetTrace.Add('Confirm')
            $script:GuiResetPrompt = $Message
            return (-not $case.Cancel)
        }
        function Set-GuiBusy {
            param([bool]$Busy, [string]$StatusText)
            $script:WdlGuiBusy = $Busy
        }
        function Write-GuiConsole {
            param($Message, [switch]$Command, [switch]$Warning)
            if ($Warning) { $script:GuiResetTrace.Add('Warning') }
        }
        function Write-GuiObject { param($InputObject) }
        function Reset-WindowsDeviceLinkFirmwareState {
            [CmdletBinding(SupportsShouldProcess)] param()
            $script:GuiResetTrace.Add('Reset')
            if ($case.FailReset) { throw 'Mock firmware reset failure.' }
        }
        function Refresh-LocalView { $script:GuiResetTrace.Add('RefreshLocal') }
        function Set-GuiStatus { param($Message) $script:GuiResetStatus=$Message }
        function Show-GuiError { param($Message) $script:GuiResetTrace.Add('Error') }
        function Refresh-CloudView { throw 'Local reset must not check the cloud.' }
        function Get-GuiAuthParameters { throw 'Local reset must not request authentication.' }
        function Invoke-GuiSignIn { throw 'Local reset must not sign in.' }

        if ((Test-GuiLocalResetAvailable) -ne $case.Allowed) {
            throw "FAIL: $($case.Name) availability is incorrect."
        }
        Invoke-GuiLocalOffboard
        $expectedTrace = if (-not $case.Allowed -or $case.Busy) { '' }
            elseif ($case.Cancel) { 'Confirm' }
            elseif ($case.FailReset) { 'Confirm,Warning,Reset,Error' }
            else { 'Confirm,Warning,Reset,RefreshLocal' }
        if (($script:GuiResetTrace -join ',') -ne $expectedTrace) {
            throw "FAIL: $($case.Name) unexpected execution: $($script:GuiResetTrace -join ',')."
        }
        if ($script:GuiResetPrompt -and ($script:GuiResetPrompt -notmatch 'No online check' -or
            $script:GuiResetPrompt -notmatch 'registration remains unchanged')) {
            throw "FAIL: $($case.Name) must disclose the offline scope and remaining cloud registration."
        }
        if ($expectedTrace -eq 'Confirm,Warning,Reset,RefreshLocal' -and
            $script:GuiResetStatus -ne 'Local state reset; cloud registration unchanged') {
            throw "FAIL: $($case.Name) must not report full offboarding."
        }
        if ($case.FailReset -and $script:GuiResetStatus -ne 'Local offboarding failed') {
            throw 'FAIL: A failed local reset must not report success.'
        }
        if (-not [object]::ReferenceEquals($script:WdlGuiCloudStatus, $case.Cloud)) {
            throw 'FAIL: A local reset must not change or clear the last cloud observation.'
        }
        if (-not $case.Busy -and $script:WdlGuiBusy) { throw 'FAIL: Reset must release the busy state.' }
    } $case $resetScript
    Write-Host "PASS: $($case.Name)"
}

# Run the production naming policy without WinForms. In Backend mode, entering a
# target name for New/Move/Repair is separate from changing an existing record.
$nameDefinitions = foreach ($name in @(
    'Set-GuiAssignedNameText','Sync-GuiAssignedNameInput',
    'Get-GuiAssignedNameAvailability','Get-GuiRequestedDeviceName',
    'Invoke-GuiUpdateAssignedName','Invoke-GuiTenantAssignment','Invoke-GuiAssociate','Assert-GuiCloudStatus'
)) {
    $definition = $command.ScriptBlock.Ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true)
    if (-not $definition) { throw "FAIL: GUI naming function '$name' was not found." }
    $definition.Extent.Text
}
$nameScript = [scriptblock]::Create($nameDefinitions -join [Environment]::NewLine)
$nameTenantA = '11111111-1111-1111-1111-111111111111'
$nameTenantB = '22222222-2222-2222-2222-222222222222'
$nameAssociationId = '33333333-3333-3333-3333-333333333333'
$nameCases = @(
    @{ Name='Backend existing pre-association'; Backend=$true; CanEnter=$true; CanApply=$true },
    @{ Name='Backend confirmed absent'; Backend=$true; Absent=$true; CanEnter=$true; CanApply=$false },
    @{ Name='Backend move to another tenant'; Backend=$true; OtherTenant=$true; CanEnter=$true; CanApply=$false },
    @{ Name='Backend move from associated source'; Backend=$true; OtherTenant=$true; Associated=$true; CanEnter=$true; CanApply=$false },
    @{ Name='Backend stale association repair'; Backend=$true; Associated=$true; BaseIdentity=$true; CanEnter=$true; CanApply=$false },
    @{ Name='WinPE cannot complete stale association repair'; Backend=$true; Associated=$true; BaseIdentity=$true; WinPE=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Backend missing capability'; Backend=$true; Legacy=$true; CanEnter=$false; CanApply=$false; Description='Update the Function App' },
    @{ Name='Backend no selected target'; Backend=$true; NoSelection=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Backend unchecked cloud'; Backend=$true; Unchecked=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Backend failed cloud lookup'; Backend=$true; LookupError=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Backend managed link'; Backend=$true; Managed=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Backend missing managed-link property'; Backend=$true; MissingManaged=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Backend associated in target'; Backend=$true; Associated=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Backend missing record identity'; Backend=$true; MissingId=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Unsupported runtime cannot name'; Backend=$true; Unsupported=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Interactive eligible assignment'; Method='Interactive'; CanEnter=$true; CanApply=$true },
    @{ Name='DeviceCode eligible assignment'; Method='DeviceCode'; CanEnter=$true; CanApply=$true },
    @{ Name='Direct confirmed absent'; Method='DeviceCode'; Absent=$true; CanEnter=$true; CanApply=$false },
    @{ Name='Direct requires sign-in'; Method='DeviceCode'; SignedOut=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Direct catalog requires a selected tenant'; Method='DeviceCode'; Catalog=$true; NoSelection=$true; CanEnter=$false; CanApply=$false },
    @{ Name='Direct cannot name another tenant'; Method='Interactive'; OtherTenant=$true; CanEnter=$false; CanApply=$false }
)
foreach ($case in $nameCases) {
    & {
        param($case, $nameScript, $nameTenantA, $nameTenantB, $nameAssociationId)
        . $nameScript
        $backendMode = [bool]$case.Backend
        $backendCapabilities = if ($case.Legacy) { @('TenantCatalog','MultitenantLookup','Reconcile','Offboarding') } else { @('TenantCatalog','AssignedDeviceName') }
        $usesInteractiveUserAuthentication = -not $backendMode
        $hasDirectTenantCatalog = [bool]$case.Catalog
        $Method = [string]$case.Method
        $script:SelectedNameTenant = if ($case.NoSelection) { $null } else { $nameTenantA }
        function Get-SelectedTenantId { $script:SelectedNameTenant }
        function Assert-WindowsDeviceLinkDeviceName { param($DeviceName) }
        $script:WdlGuiSessionAuthenticated = -not $case.SignedOut
        $script:WdlGuiSessionTenantId = if ($case.SignedOut) { $null } else { $nameTenantA }
        $script:WdlGuiSupport = [pscustomobject]@{
            Supported=(-not $case.Unsupported); Environment=$(if ($case.WinPE) { 'WindowsPE' } else { 'Windows' })
        }
        $script:WdlGuiLocalAssociation = [pscustomobject]@{ FirmwareState=$(if ($case.BaseIdentity) { '2/4' } else { '4/4' }) }
        $record = [pscustomobject]@{
            CloudChecked=$true; AssociationPresent=$true; AssociationState=$(if ($case.Associated) { 'associated' } else { 'preassociated' })
            AssociationId=$(if ($case.MissingId) { $null } else { $nameAssociationId })
            TenantId=$(if ($case.OtherTenant) { $nameTenantB } else { $nameTenantA })
            SerialNumber='SYNTHETIC-SERIAL'; ManagedDeviceId=$(if ($case.Managed) { 'managed-device' } else { $null })
            AssignedDeviceName='DEVICE-OLD'; AssignedDeviceNameKnown=$true; ManagedDeviceName='DEVICE-ENROLLED'
            AssociationError=$(if ($case.LookupError) { 'Lookup failed' } else { $null })
        }
        if ($case.MissingManaged) { $record.PSObject.Properties.Remove('ManagedDeviceId') }
        if ($case.Absent) { $record.AssociationPresent=$false; $record.AssociationState='NotAssociated'; $record.AssociationId=$null }
        $script:WdlGuiCloudStatus = if ($case.Unchecked) { $null } else { $record }
        $availability = Get-GuiAssignedNameAvailability
        if ($availability.CanEnter -ne $case.CanEnter -or $availability.CanApply -ne $case.CanApply) {
            throw "FAIL: $($case.Name) has incorrect name availability."
        }
        if ($case.Description -and $availability.Description -notlike "*$($case.Description)*") {
            throw "FAIL: $($case.Name) must explain how to enable naming."
        }
        if ($case.CanApply -and ($availability.Description -notlike '*Assigned: DEVICE-OLD*' -or
            $availability.Description -notlike '*Enrolled: DEVICE-ENROLLED*')) {
            throw 'FAIL: Assigned and enrolled names must be shown separately in both modes.'
        }
        $assignedNameInput = [pscustomobject]@{Text='DEVICE-NEW'}
        $rejected=$false
        try { $requested=Get-GuiRequestedDeviceName } catch { $rejected=$true }
        if ($case.CanEnter) {
            if ($rejected -or $requested -ne 'DEVICE-NEW') { throw 'FAIL: Eligible pending name was not returned.' }
        } elseif (-not $rejected) {
            throw 'FAIL: A pending name in an ineligible state must be rejected, never silently dropped.'
        }
        $assignedNameInput.Text=''
        if ((Get-GuiRequestedDeviceName) -ne '') { throw 'FAIL: Blank name must preserve unnamed operations.' }
    } $case $nameScript $nameTenantA $nameTenantB $nameAssociationId
    Write-Host "PASS: $($case.Name)"
}

# An older backend still opens the same dashboard. Run the actual capability
# policy to prove that missing naming support disables only the naming controls.
$legacyCapabilityDefinitions = foreach ($name in @('Set-GuiCapabilities','Get-GuiAssignedNameAvailability','Test-GuiAssignedNameChanged','Test-GuiLocalResetAvailable')) {
    $definition = $command.ScriptBlock.Ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true)
    if (-not $definition) { throw "FAIL: GUI capability function '$name' was not found." }
    $definition.Extent.Text
}
$legacyCapabilityScript = [scriptblock]::Create($legacyCapabilityDefinitions -join [Environment]::NewLine)
foreach ($present in @($false,$true)) {
    & {
        param($present,$legacyCapabilityScript,$nameTenantA,$nameAssociationId)
        . $legacyCapabilityScript
        $backendMode=$true
        $backendCapabilities=@('TenantCatalog','MultitenantLookup','Reconcile','Offboarding')
        $hasDirectTenantCatalog=$false; $usesInteractiveUserAuthentication=$false; $Method=$null
        $script:WdlGuiSessionAuthenticated=$false; $script:WdlGuiSessionTenantId=$null
        $script:WdlGuiSupport=[pscustomobject]@{Supported=$true;Environment='Windows'}
        $script:WdlGuiLocalAssociation=[pscustomobject]@{FirmwareState='2/4'}
        $script:WdlGuiCloudStatus=[pscustomobject]@{
            CloudChecked=$true; AssociationPresent=$present; AssociationState=$(if ($present) {'preassociated'} else {'NotAssociated'})
            TenantId=$(if ($present) {$nameTenantA} else {$null}); AssociationId=$(if ($present) {$nameAssociationId} else {$null})
            SerialNumber='SYNTHETIC-SERIAL'; ManagedDeviceId=$null; AssociationError=$null
            AssignedDeviceName=$null; AssignedDeviceNameKnown=$false; ManagedDeviceName=$null
        }
        function Get-SelectedTenantId { $nameTenantA }
        foreach ($buttonName in @('btnRefresh','btnSignIn','btnOnline','btnExport','btnAssign','btnAssociate','btnCloudOffboard','btnLocalOffboard','btnFullOffboard','btnUpdateName','btnAssociateHost')) {
            Set-Variable -Name $buttonName -Value ([pscustomobject]@{Enabled=$false;Text=''})
        }
        $assignedNameInput=[pscustomobject]@{Text='';Enabled=$true}
        $assignedNameDescription=[pscustomobject]@{Text=''}
        $toolTip=[pscustomobject]@{}
        $toolTip | Add-Member ScriptMethod SetToolTip { param($Control,$Message) }
        Set-GuiCapabilities
        if (-not $btnRefresh.Enabled -or -not $btnOnline.Enabled -or -not $btnExport.Enabled -or -not $btnAssociate.Enabled) {
            throw 'FAIL: The old backend lost existing refresh, export or association controls.'
        }
        if ($btnAssign.Enabled -ne (-not $present) -or $btnCloudOffboard.Enabled -ne $present -or
            $btnFullOffboard.Enabled -ne $present -or $btnLocalOffboard.Enabled -ne (-not $present)) {
            throw 'FAIL: The old backend changed the existing registration/offboarding availability.'
        }
        if ($assignedNameInput.Enabled -or $btnUpdateName.Enabled -or $assignedNameDescription.Text -notlike '*Update the Function App*') {
            throw 'FAIL: The old backend must disable only naming with an actionable explanation.'
        }
    } $present $legacyCapabilityScript $nameTenantA $nameAssociationId
}
Write-Host 'PASS: older Backend capabilities preserve existing dashboard controls while disabling naming'

# Exercise actual click handlers and intercept only their cmdlet/UI boundaries.
$nameHandlerCases = @(
    @{ Name='Interactive Clear on a pre-association'; Interactive=$true; ClearName=$true; Action='Apply'; Core=1 },
    @{ Name='DeviceCode Clear on an enrolled association'; Associated=$true; Enrolled=$true; ClearName=$true; Action='Apply'; Core=1 },
    @{ Name='Backend Clear on a pre-association'; Backend=$true; ClearName=$true; Action='Apply'; Core=1 },
    @{ Name='Backend Clear on an enrolled association'; Backend=$true; ClearName=$true; Associated=$true; Enrolled=$true; Action='Apply'; Core=1 },
    @{ Name='Clear requires backend capability'; Backend=$true; NoClear=$true; ClearName=$true; Action='Apply'; Core=0 },
    @{ Name='Clear cancelled'; Interactive=$true; ClearName=$true; Cancel=$true; Action='Apply'; Core=0 },
    @{ Name='Clear cannot trigger association'; ClearName=$true; Action='Associate'; Error=$true },
    @{ Name='Clear cannot trigger registration'; ClearName=$true; Action='Assign'; Error=$true },
    @{ Name='Clear null read-back'; ClearName=$true; NullRead=$true; Action='Apply'; Core=1 },
    @{ Name='Clear missing name with known flag'; ClearName=$true; MissingRead=$true; Action='Apply'; Core=1; Error=$true },
    @{ Name='Clear missing proof'; ClearName=$true; ChangeField='AssignedDeviceNameKnown'; Action='Apply'; Core=1; Error=$true },
    @{ Name='Clear changed identity'; ClearName=$true; ChangeField='AssociationId'; Action='Apply'; Core=1; Error=$true },
    @{ Name='Clear failed verification'; ClearName=$true; NameFailed=$true; Action='Apply'; Core=1; Error=$true },
    @{ Name='Backend Apply name routing'; Backend=$true; Action='Apply'; Core=1 },
    @{ Name='Direct Apply name routing'; Action='Apply'; Core=1 },
    @{ Name='Interactive Apply on an associated device'; Interactive=$true; Associated=$true; Action='Apply'; Core=1 },
    @{ Name='Backend Apply on an associated device'; Backend=$true; Associated=$true; Action='Apply'; Core=1 },
    @{ Name='Interactive Apply on an enrolled associated device'; Interactive=$true; Associated=$true; Enrolled=$true; Action='Apply'; Core=1 },
    @{ Name='Backend Apply on an enrolled associated device'; Backend=$true; Associated=$true; Enrolled=$true; Action='Apply'; Core=1 },
    @{ Name='DeviceCode Apply on an enrolled associated device'; Associated=$true; Enrolled=$true; Action='Apply'; Core=1 },
    @{ Name='Older Backend cannot apply an enrolled assignment'; Backend=$true; Older=$true; Associated=$true; Enrolled=$true; Action='Apply'; Core=0; Error=$true },
    @{ Name='Associated edit cancelled'; Associated=$true; Action='Apply'; Core=0; Cancel=$true },
    @{ Name='Associated edit rejected by older Backend'; Backend=$true; Older=$true; Associated=$true; Action='Apply'; Core=0; Error=$true },
    @{ Name='Associated edit cannot start Associate'; Backend=$true; Associated=$true; Action='Associate'; Error=$true },
    @{ Name='Associated edit cannot start registration'; Backend=$true; Associated=$true; Action='Assign'; Error=$true },
    @{ Name='Associated read-back rejects changed ID'; Associated=$true; Action='Apply'; Core=1; Error=$true; ChangeField='AssociationId' },
    @{ Name='Associated read-back rejects changed tenant'; Associated=$true; Action='Apply'; Core=1; Error=$true; ChangeField='TenantId' },
    @{ Name='Associated read-back rejects changed serial'; Associated=$true; Action='Apply'; Core=1; Error=$true; ChangeField='SerialNumber' },
    @{ Name='Associated read-back rejects changed state'; Associated=$true; Action='Apply'; Core=1; Error=$true; ChangeField='AssociationState' },
    @{ Name='Associated read-back allows enrollment'; Associated=$true; Action='Apply'; Core=1; ChangeField='ManagedDeviceId' },
    @{ Name='Associated read-back rejects missing evidence'; Associated=$true; Action='Apply'; Core=1; Error=$true; ChangeField='CanUpdateAssociatedName' },
    @{ Name='Associated read-back rejects mismatched name'; Associated=$true; Action='Apply'; Core=1; Error=$true; ChangeField='AssignedDeviceName' },
    @{ Name='Backend Apply cancelled'; Backend=$true; Action='Apply'; Cancel=$true; Core=0 },
    @{ Name='Backend Apply unverified'; Backend=$true; Action='Apply'; NameFailed=$true; Core=1; Error=$true },
    @{ Name='Backend Apply wrong tenant'; Backend=$true; Action='Apply'; OtherTenant=$true; Core=0; Error=$true },
    @{ Name='Backend Apply old server'; Backend=$true; Action='Apply'; Legacy=$true; Core=0; Error=$true },
    @{ Name='Backend pre-associate with name'; Backend=$true; Action='Assign'; Assignment=1 },
    @{ Name='Backend pre-associate name failure'; Backend=$true; Action='Assign'; NameFailed=$true; Assignment=1; Error=$true },
    @{ Name='Backend pre-associate old server'; Backend=$true; Action='Assign'; Legacy=$true; Assignment=0; Error=$true },
    @{ Name='Legacy Backend pre-associate without name'; Backend=$true; Action='Assign'; Legacy=$true; EmptyName=$true; Assignment=1; MissingNameResult=$true },
    @{ Name='Backend pre-associate cancelled'; Backend=$true; Action='Assign'; Cancel=$true; Assignment=0 },
    @{ Name='Backend Associate verified name'; Backend=$true; Action='Associate'; Assignment=1; Completion=1 },
    @{ Name='Backend Associate name failure'; Backend=$true; Action='Associate'; NameFailed=$true; Assignment=1; Completion=0; Error=$true },
    @{ Name='Backend Associate missing name result'; Backend=$true; Action='Associate'; MissingNameResult=$true; Assignment=1; Completion=0; Error=$true },
    @{ Name='Backend Associate assignment failed'; Backend=$true; Action='Associate'; AssignmentFailed=$true; Assignment=1; Completion=0; Error=$true },
    @{ Name='Backend Associate old server'; Backend=$true; Action='Associate'; Legacy=$true; Assignment=0; Completion=0; Error=$true },
    @{ Name='Legacy Backend Associate without name'; Backend=$true; Action='Associate'; Legacy=$true; EmptyName=$true; Assignment=1; Completion=1; MissingNameResult=$true },
    @{ Name='Backend Associate in WinPE'; Backend=$true; Action='Associate'; WinPE=$true; Assignment=0; Completion=0; Error=$true },
    @{ Name='Backend Associate cancelled'; Backend=$true; Action='Associate'; Cancel=$true; Assignment=0; Completion=0 },
    @{ Name='Backend busy action'; Backend=$true; Action='Apply'; Busy=$true; Core=0 }
)
foreach ($case in $nameHandlerCases) {
    & {
        param($case, $nameScript, $nameTenantA, $nameTenantB, $nameAssociationId)
        . $nameScript
        $backendMode=[bool]$case.Backend; $backendCapabilities=if ($case.Legacy) { @('TenantCatalog','MultitenantLookup','Reconcile','Offboarding') } else { @('AssignedDeviceName') }
        if ($case.Associated -and -not $case.Older) { $backendCapabilities=@('AssignedDeviceName','AssociatedDeviceName') }
        if ($case.ClearName -and -not $case.NoClear) { $backendCapabilities=@($backendCapabilities) + 'ClearAssignedDeviceName' }
        $hasDirectTenantCatalog=$false; $usesInteractiveUserAuthentication=-not $backendMode
        $Method=if ($case.Interactive) {'Interactive'} else {'DeviceCode'}
        $isWinPE=[bool]$case.WinPE
        $BackendUri=[uri]'https://backend.example.invalid/api/devicelink'
        $BackendApiKey=ConvertTo-SecureString 'synthetic-key' -AsPlainText -Force
        $TimeoutSeconds=23
        $script:WdlGuiBusy=[bool]$case.Busy
        $script:WdlGuiSessionAuthenticated=$true; $script:WdlGuiSessionTenantId=$nameTenantA
        $script:WdlGuiSupport=[pscustomobject]@{ Supported=$true; Environment=$(if ($isWinPE) {'WindowsPE'} else {'Windows'}) }
        $script:WdlGuiLocalAssociation=[pscustomobject]@{ FirmwareState=$(if ($case.Associated) { '4/4' } else { '2/4' }) }
        $script:WdlGuiSessionAccountName='operator@example.invalid'
        $script:NameCloudFixture=[pscustomobject]@{
            CloudChecked=$true; AssociationPresent=$true; AssociationState=$(if ($case.Associated) {'associated'} else {'preassociated'}); AssociationId=$nameAssociationId
            TenantId=$(if ($case.OtherTenant) {$nameTenantB} else {$nameTenantA}); SerialNumber='SYNTHETIC-SERIAL'
            ManagedDeviceId=$null; AssignedDeviceName='DEVICE-OLD'; AssignedDeviceNameKnown=(-not $case.Legacy)
            CanUpdateAssociatedName=[bool]$case.Associated; EnrolledDateTime=$null
            ManagedDeviceName=$null; AssociationError=$null
        }
        if ($case.Enrolled) {
            $script:NameCloudFixture.ManagedDeviceId='44444444-4444-4444-4444-444444444444'
            $script:NameCloudFixture.ManagedDeviceName='CURRENT-PC'
            $script:NameCloudFixture.EnrolledDateTime='2026-01-01T04:05:06Z'
        }
        $script:WdlGuiCloudStatus=$script:NameCloudFixture
        $script:WdlGuiNameBaseline='DEVICE-OLD'
        $script:WdlGuiNameBaselineKnown=(-not $case.Legacy)
        $script:WdlGuiNameFieldUpdating=$false
        $script:WdlGuiNameDraftDirty=(-not $case.EmptyName)
        $script:WdlGuiNameContextKey='{0}/{1}/{2}/{3}' -f $nameTenantA,$nameAssociationId,$script:NameCloudFixture.SerialNumber,$script:NameCloudFixture.AssociationState
        $tenantSelector=[pscustomobject]@{SelectedItem='Tenant Alpha'}
        $expectedNameText=if ($case.EmptyName -or $case.ClearName) {''} else {'DEVICE-NEW'}
        $assignedNameInput=[pscustomobject]@{Text=$expectedNameText; Enabled=$true; ClearCount=0}
        $assignedNameInput | Add-Member ScriptMethod Clear { $this.Text=''; $this.ClearCount++ }
        $btnUpdateName=[pscustomobject]@{Enabled=$true}
        $script:NameTrace=New-Object System.Collections.Generic.List[string]
        $script:NameParameters=$null; $script:AssignmentNameParameters=$null
        $script:NameError=$null; $script:NamePrompt=$null
        function Get-SelectedTenantId { $nameTenantA }
        function Get-GuiBackendParameters { @{BackendUri=$BackendUri;BackendApiKey=$BackendApiKey;TimeoutSeconds=$TimeoutSeconds} }
        function Get-GuiAuthParameters {
            if ($Method -eq 'Interactive') { return @{Method='Interactive';TenantId=$nameTenantA} }
            @{Method='AccessToken';AccessToken=$BackendApiKey;TenantId=$nameTenantA}
        }
        function Get-GuiOperationParameters { @{TimeoutSeconds=$TimeoutSeconds} }
        function Assert-WindowsDeviceLinkDeviceName { param($DeviceName) }
        function Confirm-GuiAction {
            param($Title,$Message,[switch]$DefaultNo)
            $script:NamePrompt=$Message
            if ($case.Action -ne 'Assign' -and -not $DefaultNo) { throw 'Name update/completion confirmation must default to No.' }
            return (-not $case.Cancel)
        }
        function Set-GuiBusy { param([bool]$Busy,$StatusText) $script:WdlGuiBusy=$Busy }
        function Set-GuiStatus { param($Message) }
        function Show-GuiError { param($Message) $script:NameError=$Message }
        function Write-GuiConsole { param($Message,[switch]$Command,[switch]$Warning) }
        function Write-GuiObject { param($InputObject) }
        function Invoke-GuiInformationCommand { param($ScriptBlock) & $ScriptBlock }
        function Refresh-LocalView {}
        function Refresh-CloudView {
            param([switch]$WriteCommand)
            $script:WdlGuiCloudStatus=$script:NameCloudFixture.PSObject.Copy()
            if ($case.ChangeField) { $script:WdlGuiCloudStatus.($case.ChangeField)='different' }
            if ($case.NullRead) { $script:WdlGuiCloudStatus.AssignedDeviceName=$null }
            if ($case.MissingRead) { $script:WdlGuiCloudStatus.PSObject.Properties.Remove('AssignedDeviceName') }
            $script:WdlGuiCloudStatus
        }
        function Set-WindowsDeviceLinkDeviceNameCore {
            [CmdletBinding(SupportsShouldProcess)]
            param($BackendUri,$BackendApiKey,$TargetTenantId,$AssociationId,$SerialNumber,$DeviceName,$TimeoutSeconds,$Method,$AccessToken,$TenantId,$ExpectedAssociationState,$ExpectedAccount,[switch]$ClearAssignment,$ExpectedAssignedDeviceName)
            $script:NameTrace.Add('Name')
            $script:NameParameters=@{} + $PSBoundParameters
            if (-not $case.NameFailed) {
                $script:NameCloudFixture.AssignedDeviceName=$DeviceName
                $script:NameCloudFixture.AssignedDeviceNameKnown=$true
            }
            [pscustomobject]@{Success=(-not $case.NameFailed);Message='Name result'}
        }
        function Set-WindowsDeviceLinkTenantCore {
            [CmdletBinding(SupportsShouldProcess)]
            param($BackendUri,$BackendApiKey,$TargetTenantId,$DeviceName,$TimeoutSeconds,[switch]$RepairExistingAssociation)
            $script:NameTrace.Add('Assignment')
            $script:AssignmentNameParameters=@{} + $PSBoundParameters
            if ($DeviceName -and -not $case.NameFailed -and -not $case.AssignmentFailed) {
                $script:NameCloudFixture.AssignedDeviceName=$DeviceName
                $script:NameCloudFixture.AssignedDeviceNameKnown=$true
            }
            $nameResult=if ($case.MissingNameResult) {$null} else {[pscustomobject]@{Success=(-not $case.NameFailed)}}
            [pscustomobject]@{Success=(-not ($case.NameFailed -or $case.AssignmentFailed)); NameUpdateResult=$nameResult; Message='Assignment result'}
        }
        function Complete-WindowsDeviceLinkAssociation {
            [CmdletBinding(SupportsShouldProcess)] param([int]$TimeoutSeconds)
            $script:NameTrace.Add('Completion')
            if ($TimeoutSeconds -ne 23) { throw 'FAIL: Backend completion must receive the requested GUI timeout.' }
            $script:WdlGuiLocalAssociation.FirmwareState='4/4'
            $script:NameCloudFixture.AssociationState='associated'
            [pscustomobject]@{Result='AssociatedLocally';FirmwareVariablesPresent='4/4';Message='Completion result'}
        }
        switch ($case.Action) {
            'Apply' { Invoke-GuiUpdateAssignedName }
            'Assign' { Invoke-GuiTenantAssignment }
            'Associate' { Invoke-GuiAssociate }
        }
        if (@($script:NameTrace | Where-Object {$_ -eq 'Name'}).Count -ne [int]$case.Core -or
            @($script:NameTrace | Where-Object {$_ -eq 'Assignment'}).Count -ne [int]$case.Assignment -or
            @($script:NameTrace | Where-Object {$_ -eq 'Completion'}).Count -ne [int]$case.Completion) {
            throw "FAIL: $($case.Name) invoked unexpected operations: $($script:NameTrace -join ',')."
        }
        if ($case.Action -eq 'Apply' -and $case.Core -eq 1 -and -not $case.Error -and
            ($assignedNameInput.Text -cne $expectedNameText -or $script:WdlGuiNameDraftDirty)) {
            throw 'FAIL: Verified Apply must show the updated name and mark the draft as saved.'
        }
        if ($case.Enrolled -and $case.Core -eq 1 -and
            ($script:WdlGuiCloudStatus.ManagedDeviceId -ne '44444444-4444-4444-4444-444444444444' -or
             $script:WdlGuiCloudStatus.ManagedDeviceName -cne 'CURRENT-PC' -or
             $script:WdlGuiCloudStatus.EnrolledDateTime -ne '2026-01-01T04:05:06Z' -or
             $script:WdlGuiCloudStatus.AssignedDeviceName -cne $expectedNameText)) {
            throw 'FAIL: Only the Autopilot assignment should change for an enrolled device.'
        }
        if ($case.Action -eq 'Assign' -and $case.Assignment -eq 1 -and -not $case.NameFailed -and -not $case.EmptyName -and
            ($assignedNameInput.Text -cne 'DEVICE-NEW' -or $script:WdlGuiNameDraftDirty)) {
            throw 'FAIL: Verified pre-association must retain the assigned name in the field.'
        }
        if ($case.Action -eq 'Associate' -and $case.Completion -eq 1 -and -not $case.EmptyName -and
            ($assignedNameInput.Text -cne 'DEVICE-NEW' -or $script:WdlGuiNameDraftDirty)) {
            throw 'FAIL: Verified association must retain the assigned name without a pending draft.'
        }
        if ([bool]$script:NameError -ne [bool]$case.Error) { throw "FAIL: $($case.Name) reported an unexpected error outcome: $script:NameError" }
        if ($script:NameParameters) {
            if ($case.Associated -and ($script:NameParameters.ExpectedAssociationState -ne 'Associated' -or
                $script:NamePrompt -notlike '*Autopilot*next enrollment*' -or $script:NamePrompt -notlike '*does not rename the current Intune device or PC*')) {
                throw 'FAIL: Associated edits must be explicit, state-bound and explain their scope.'
            }
            if ($script:NameParameters.DeviceName -isnot [string] -or $script:NameParameters.DeviceName -cne $expectedNameText -or
                [string]$script:NameParameters.AssociationId -ne $nameAssociationId -or
                $script:NameParameters.SerialNumber -ne 'SYNTHETIC-SERIAL') { throw 'FAIL: Apply name did not forward the selected record identity and requested name.' }
            if ($case.ClearName) {
                if (-not $script:NameParameters.ClearAssignment -or $script:NameParameters.ExpectedAssignedDeviceName -cne 'DEVICE-OLD' -or
                    $script:NameParameters.Confirm -ne $false -or $script:NamePrompt -notlike "*Clear*DEVICE-OLD*SYNTHETIC-SERIAL*$nameTenantA*") {
                    throw 'FAIL: A confirmed Clear requires the original name and the exact device and tenant.'
                }
            } elseif ($script:NameParameters.ContainsKey('ClearAssignment') -or $script:NameParameters.ContainsKey('ExpectedAssignedDeviceName')) {
                throw 'FAIL: An ordinary name update carried clear intent.'
            }
            if ($backendMode) {
                if ([string]$script:NameParameters.TargetTenantId -ne $nameTenantA -or
                    $script:NameParameters.BackendUri -ne $BackendUri -or
                    $script:NameParameters.BackendApiKey -isnot [securestring] -or
                    $script:NameParameters.TimeoutSeconds -ne $TimeoutSeconds -or
                    $script:NameParameters.ContainsKey('Method') -or $script:NameParameters.ContainsKey('TenantId')) {
                    throw 'FAIL: Backend Apply name must use only Backend parameters and the selected target tenant.'
                }
            } elseif ($case.Interactive) {
                if ($script:NameParameters.Method -ne 'Interactive' -or $script:NameParameters.TenantId -ne $nameTenantA -or
                    $script:NameParameters.ExpectedAccount -ne 'operator@example.invalid' -or
                    $script:NameParameters.ContainsKey('AccessToken')) { throw 'FAIL: Interactive Apply changed authentication method.' }
            } elseif ($script:NameParameters.Method -ne 'AccessToken' -or $script:NameParameters.TenantId -ne $nameTenantA) {
                throw 'FAIL: Direct Apply name must retain the delegated session parameters.'
            }
        }
        if ($script:AssignmentNameParameters) {
            if ([string]$script:AssignmentNameParameters.TargetTenantId -ne $nameTenantA) {
                throw 'FAIL: Backend pre-association/completion did not forward the selected target.'
            }
            if ($case.EmptyName) {
                if ($script:AssignmentNameParameters.ContainsKey('DeviceName')) {
                    throw 'FAIL: An unnamed legacy Backend action must not add a DeviceName parameter.'
                }
            } elseif ($script:AssignmentNameParameters.DeviceName -ne 'DEVICE-NEW') {
                throw 'FAIL: Backend pre-association/completion did not forward the requested name.'
            }
        }
        if (-not $case.EmptyName -and -not $case.ClearName -and $script:NamePrompt -and ($script:NamePrompt -notlike '*DEVICE-NEW*' -or
            ($case.Action -ne 'Assign' -and $script:NamePrompt -notlike "*$nameTenantA*"))) {
            throw 'FAIL: Name confirmation must identify the requested name and target.'
        }
        if (-not $case.Busy -and $script:WdlGuiBusy) { throw 'FAIL: Naming handler did not release its busy state.' }
    } $case $nameScript $nameTenantA $nameTenantB $nameAssociationId
    Write-Host "PASS: $($case.Name)"
}

# Elevation must be checked before configuration retrieval or GUI/firmware work.
$elevationGuard = $command.ScriptBlock.Ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.IfStatementAst] -and
    $node.Clauses[0].Item1.Extent.Text -eq '-not (Test-WindowsDeviceLinkElevation)'
}, $true)
if (-not $elevationGuard -or $elevationGuard.Extent.Text -notmatch 'Run as administrator' -or
    -not $elevationGuard.Find({ param($node) $node -is [System.Management.Automation.Language.ReturnStatementAst] }, $true)) {
    throw 'FAIL: Non-elevated startup must give actionable guidance and return before opening the dashboard.'
}
if ($source.IndexOf('Test-WindowsDeviceLinkElevation') -gt $source.IndexOf('Read-WindowsDeviceLinkConfiguration') -or
    $source.IndexOf('Test-WindowsDeviceLinkElevation') -gt $source.IndexOf('$form = New-Object')) {
    throw 'FAIL: Elevation must be checked before configuration retrieval and dashboard creation.'
}
$module = Get-Module WindowsDeviceLink | Select-Object -First 1
$actualElevation = & $module { Test-WindowsDeviceLinkElevation }
$testIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
try {
    $testPrincipal = New-Object Security.Principal.WindowsPrincipal($testIdentity)
    $expectedElevation = $testPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($actualElevation -ne $expectedElevation) { throw 'FAIL: Elevation detection disagrees with the process token.' }
}
finally { $testIdentity.Dispose() }

Write-Host 'PASS: Show-WindowsDeviceLink is exported, WinPE-aware, WinForms-based, runtime-path capable, and delegates lifecycle actions to existing cmdlets.'

