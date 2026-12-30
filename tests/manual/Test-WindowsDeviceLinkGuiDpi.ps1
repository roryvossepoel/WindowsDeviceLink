<#
.SYNOPSIS
    Check the dashboard on the current Windows desktop using synthetic data.
.DESCRIPTION
    Run with Windows PowerShell 5.1 in a fresh console at each display scale.
    No module import, elevation, network access or device actions are required.
    Only the control construction and layout code run. The buttons are inert.
.EXAMPLE
    .\Test-WindowsDeviceLinkGuiDpi.ps1 -ModuleRoot .\WindowsDeviceLink -KeepOpen
#>
[CmdletBinding()]
param(
    [string]$ModuleRoot = (Join-Path $PSScriptRoot '..\..\src\WindowsDeviceLink'),
    [ValidateRange(100,300)][int]$ScalePercent,
    [switch]$Direct,
    [switch]$KeepOpen
)
$ErrorActionPreference = 'Stop'
$file = Get-Item -LiteralPath (Join-Path $ModuleRoot 'Public\Show-WindowsDeviceLink.ps1')
$ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$null,[ref]$null)
$steps = $ast.EndBlock.Statements[0].Body.EndBlock.Statements

# Exclude startup checks, operational helpers, the Shown handler and every
# input event. Keep the sizing handlers for interactive inspection.
$started = $false
$helpers = 'Get-GuiWindowDpi','Resolve-GuiDpi','Get-GuiDesktopSizing','Get-GuiWinPeScale','New-GuiFont','New-Card',
           'New-ValuePair','New-ActionRow','Get-SelectedTenantId','Get-TenantDisplayName',
           'Update-GuiTargetTenantDisplay','Get-ActionButtonByText','Set-GuiControlMetrics','Resize-GuiLayout'
$code = foreach ($step in $steps) {
    $text = $step.Extent.Text
    if ($text.StartsWith('Add-Type -AssemblyName System.Windows.Forms')) { $started = $true }
    if (-not $started -or $step -eq $steps[-1]) { continue }
    if ($text -match '^\$\w+\.Add_(?!(?:Resize|Load)\()') { continue }
    if ($step -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $step.Name -notin $helpers) { continue }
    $text
}
$layout = [scriptblock]::Create($code -join [Environment]::NewLine)
if ($steps[-1].Extent.Text -notmatch '\$form\.ShowDialog\(' -or
    $layout -notmatch 'function Resize-GuiLayout' -or
    $layout -match '\.Add_(Shown|Click|FormClosing)\(|\b(?!Get-WindowsDeviceLinkBackendTenant\b)\w+-WindowsDeviceLink') {
    throw 'Unexpected GUI construction code. Update the isolated layout test before running.'
}
function Get-WindowsDeviceLinkBackendTenant {
    [pscustomobject]@{
        Name = 'Example tenant'
        TenantId = '11111111-1111-1111-1111-111111111111'
        Capabilities = @('AssignedDeviceName','AssociatedDeviceName')
    }
}
$isWinPE = $false
$backendMode = -not $Direct
$usesInteractiveUserAuthentication = [bool]$Direct
$configuredTenants = @()
$outerBoundParameters = @{}
$BackendUri = [uri]'https://example.invalid/api/devicelink'
$BackendApiKey = $null
# Let each control choose the renderer and include its own theme margins.
# The dashboard already uses pixel fonts. Measuring them separately in a
# different device context can yield different metrics at fractional DPI.
function Test-LayoutControlSize {
    param($Item, [string]$Label, [System.Drawing.Size]$Available = $Item.Size)
    $preferred = $Item.GetPreferredSize([System.Drawing.Size]::Empty)
    if ($preferred.Width -le 0 -or $preferred.Height -le 0) {
        return "$Label did not return a usable preferred size."
    }
    if ($preferred.Width -gt $Available.Width -or $preferred.Height -gt $Available.Height) {
        return "$Label prefers $($preferred.Width)x$($preferred.Height) px, available $($Available.Width)x$($Available.Height) px"
    }
}

function Test-LayoutBounds {
    param($Item, $ParentSize, [string]$Label)
    # Fractional scaling may round the parent and its last edge one pixel apart.
    if ($Item.Left -lt 0 -or $Item.Top -lt 0 -or
        $Item.Right -gt $ParentSize.Width + 1 -or $Item.Bottom -gt $ParentSize.Height + 1) {
        return "$Label bounds $($Item.Bounds) outside parent $ParentSize"
    }
}

function Test-LayoutOverlap {
    param($First, $Second, [string]$FirstName, [string]$SecondName)
    $intersection = [System.Drawing.Rectangle]::Intersect($First.Bounds,$Second.Bounds)
    if ($intersection.Width -gt 0 -and $intersection.Height -gt 0) {
        return "$FirstName overlaps $SecondName by $($intersection.Width)x$($intersection.Height) px"
    }
}

$form = $toolTip = $null
try {
    . $layout
    $form.Text = 'WindowsDeviceLink - offline layout check'
    $ui.OperatingSystem.Text = "Windows 11 ($env:PROCESSOR_ARCHITECTURE)"
    $ui.CloudState.Text = 'Associated'
    $ui.CloudTenant.Text = 'Example tenant'
    $ui.CloudId.Text = '22222222-2222-2222-2222-222222222222'
    $ui.Authentication.Text = if ($Direct) { 'Interactive' } else { 'Function API key' }
    $statusLabel.Text = 'Offline preview. No actions are connected.'
    Resize-GuiLayout
    $form.Show()
    [System.Windows.Forms.Application]::DoEvents()
    $sizeWarnings = [System.Collections.Generic.List[string]]::new()
    $overlaps = [System.Collections.Generic.List[string]]::new()
    $outside = [System.Collections.Generic.List[string]]::new()
    $checked = 0
    $panels = [ordered]@{
        Device=$deviceCard; Connection=$connectionCard; Local=$associationCard; Cloud=$cloudCard
        Target=$targetTenantRow; AssignedName=$assignedNameRow; Association=$assignmentRow
        Status=$rowTools.Panel; Export=$rowExport.Panel; Offboarding=$rowOffboard.Panel
    }
    function Get-ControlLabel($Item) {
        if ($Item.Tag) { return [string]$Item.Tag }
        if ($Item -eq $btnAssociateHost) { return 'Associate host' }
        if ($Item.Text) { return [string]$Item.Text }
        $Item.GetType().Name
    }
    # Verify both directions with the real controls and synthetic available
    # sizes. No real control is resized and no button is invoked.
    foreach ($sample in @($btnCloudOffboard,$targetTenantTitle)) {
        $room = $sample.GetPreferredSize([System.Drawing.Size]::Empty)
        $narrow = [System.Drawing.Size]::new(1,$room.Height)
        $short = [System.Drawing.Size]::new($room.Width,1)
        if ((Test-LayoutControlSize $sample 'Exact' $room) -or
            -not (Test-LayoutControlSize $sample 'Narrow' $narrow) -or
            -not (Test-LayoutControlSize $sample 'Short' $short)) {
            throw "Size check failed for '$($sample.Text)'."
        }
    }
    foreach ($button in ($allActionButtons + @($btnCopyActivity,$btnClearActivity))) {
        if (-not $button.Visible) { continue }
        $checked++
        $warning = Test-LayoutControlSize $button "Button '$($button.Text)'"
        if ($warning) { $sizeWarnings.Add($warning) }
    }
    # These are siblings on the scrolling dashboard, outside the row panels.
    foreach ($button in @($btnCopyActivity,$btnClearActivity)) {
        $warning = Test-LayoutOverlap $button $activityCard $button.Text 'Activity log'
        if ($warning) { $overlaps.Add($warning) }
        $warning = Test-LayoutOverlap $button $activityTitle $button.Text 'Activity heading'
        if ($warning) { $overlaps.Add($warning) }
    }
    $warning = Test-LayoutOverlap $btnCopyActivity $btnClearActivity 'Copy' 'Clear'
    if ($warning) { $overlaps.Add($warning) }
    foreach ($entry in $panels.GetEnumerator()) {
        $panel = $entry.Value
        $siblings = @()
        foreach ($control in $panel.Controls) {
            if (-not $control.Visible -or ($control -is [System.Windows.Forms.Panel] -and $control -ne $btnAssociateHost)) { continue }
            $id = Get-ControlLabel $control
            $where = "$($entry.Key) '$id'"
            $warning = Test-LayoutBounds $control $panel.ClientSize $where
            if ($warning) { $outside.Add($warning) }
            if ($control -is [System.Windows.Forms.Label] -and $control.Text -and -not $control.AutoEllipsis) {
                $checked++
                $warning = Test-LayoutControlSize $control $where
                if ($warning) { $sizeWarnings.Add($warning) }
            }
            foreach ($other in $siblings) {
                $warning = Test-LayoutOverlap $other $control "$($entry.Key) '$(Get-ControlLabel $other)'" "'$id'"
                if ($warning) { $overlaps.Add($warning) }
            }
            $siblings += $control
        }
    }
    # The footer is outside the scrolling panels. Check its renderer and
    # actual bounds explicitly, including the space taken by busy progress.
    $idleText = $statusLabel.Text
    $idleWidth = $statusLabel.Width
    $idleHeight = $statusBar.Height
    if ($statusLabel.GetType() -ne $targetTenantDescription.GetType() -or
        -not $statusLabel.Font.Equals($targetTenantDescription.Font) -or
        $statusLabel.UseCompatibleTextRendering -ne $targetTenantDescription.UseCompatibleTextRendering) {
        $sizeWarnings.Add('Status bar text does not match the row descriptions.')
    }
    try {
        foreach ($busy in $false,$true) {
            $state = if ($busy) { 'Busy' } else { 'Idle' }
            $statusLabel.Text = if ($busy) { 'Checking cloud association...' } else { 'Device and cloud state loaded' }
            $statusProgress.Visible = $busy
            $statusBar.PerformLayout()
            $checked++
            $warning = Test-LayoutControlSize $statusLabel "Status bar ($state)"
            if ($warning) { $sizeWarnings.Add($warning) }
            if ($statusBar.Height -ne $idleHeight -or $statusBar.Bottom -ne $form.ClientSize.Height -or
                -not $statusLabel.Visible -or $statusProgress.Visible -ne $busy) {
                $sizeWarnings.Add("Status bar ($state) height, position or visibility changed unexpectedly.")
            }
            $warning = Test-LayoutBounds $statusBar $form.ClientSize "Status bar ($state)"
            if ($warning) { $outside.Add($warning) }
            $warning = Test-LayoutBounds $statusLabel $statusBar.ClientSize "Status text ($state)"
            if ($warning) { $outside.Add($warning) }
            $warning = Test-LayoutOverlap $content $statusBar 'Dashboard' "Status bar ($state)"
            if ($warning) { $overlaps.Add($warning) }
            if ($busy) {
                $warning = Test-LayoutBounds $statusProgress $statusBar.ClientSize 'Progress'
                if ($warning) { $outside.Add($warning) }
                $warning = Test-LayoutOverlap $statusLabel $statusProgress 'Status text' 'Progress'
                if ($warning) { $overlaps.Add($warning) }
                if ($statusProgress.Width -le 0 -or $statusProgress.Height -lt [int](16*$layoutScale) -or
                    $statusLabel.Width + $statusProgress.Width -ne $idleWidth) {
                    $sizeWarnings.Add('Progress indicator did not get its own space in the status bar.')
                }
            }
        }
    }
    finally {
        $statusProgress.Visible = $false
        $statusLabel.Text = $idleText
        $statusBar.PerformLayout()
    }
    if ($statusLabel.Width -ne $idleWidth) { $sizeWarnings.Add('Status text did not regain its full width.') }
    $issues = @($overlaps.ToArray()) + @($outside.ToArray()) + @($sizeWarnings.ToArray())
    $removeSize = $btnCloudOffboard.GetPreferredSize([System.Drawing.Size]::Empty)
    $headingSizes = foreach ($heading in @($targetTenantTitle,$assignedNameTitle,$assignmentTitle,$rowTools.Title,$rowExport.Title,$rowOffboard.Title)) {
        "$($heading.GetPreferredSize([System.Drawing.Size]::Empty).Height)/$($heading.Height)"
    }
    $summary = [pscustomobject]@{
        Architecture = $env:PROCESSOR_ARCHITECTURE
        Mode = if ($Direct) { 'Direct' } else { 'Backend' }
        WorkArea = $workingArea.Size
        Window = $form.Size
        GraphicsDpi = $graphicsDpi
        WindowDpi = $nativeDpi.Window
        DpiSource = $dpiInfo.Source
        DetectedDpi = $dpiInfo.Detected
        Override = if ($ScalePercent) { "$ScalePercent%" } else { 'None' }
        Dpi = $displayDpi
        Scale = $layoutScale
        SizeChecks = $checked
        ActivityButtons = "Preferred/actual height px: Copy $($btnCopyActivity.PreferredSize.Height)/$($btnCopyActivity.Height), Clear $($btnClearActivity.PreferredSize.Height)/$($btnClearActivity.Height)"
        StatusBar = "Font $($statusLabel.Font.Size) px, row text $($targetTenantDescription.Font.Size) px, height $($statusBar.Height) px"
        RowHeadings = "Preferred/actual px: $($headingSizes -join ', ')"
        RemoveCloud = "Preferred $($removeSize.Width)x$($removeSize.Height), actual $($btnCloudOffboard.Width)x$($btnCloudOffboard.Height) px"
        SizeWarnings = $sizeWarnings.Count
        Overlaps = $overlaps.Count
        OutsideParent = $outside.Count
        Problems = $issues.Count
        Details = if ($issues.Count) { $issues -join [Environment]::NewLine } else { 'None' }
    }
    $summary
    $consoleBox.Text = (($summary | Format-List | Out-String -Width 180).Trim())
    $form.Text = "WindowsDeviceLink - offline | $([int](100 * $layoutScale))% | $($issues.Count) findings"
    if ($KeepOpen) { $form.Hide(); [void]$form.ShowDialog() }
    if ($issues.Count) { Write-Warning "Found $($issues.Count) items to review. See Details." }
}
finally {
    if ($toolTip) { $toolTip.Dispose() }
    if ($form) { $form.Dispose() }
}
