# Exercise the staged GUI without opening a form, signing in or touching device state.
[CmdletBinding()]
param([Parameter(Mandatory)][scriptblock]$GuiScript, [switch]$GeometryOnly)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
foreach ($name in 'Resolve-GuiDpi','Get-GuiWinPeScale','Get-GuiDesktopSizing','Resize-GuiLayout','New-GuiFont','Set-GuiControlMetrics') {
    $definition = $GuiScript.Ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    },$true)
    if (-not $definition) { throw "Missing GUI helper $name." }
    . ([scriptblock]::Create($definition.Extent.Text))
}

# A high reported DPI must never force the layout beyond the available work area.
$areas = '1024x768','1152x864','1280x720','1280x800','1366x768','1440x900',
         '1600x900','1920x1080','1920x1200','2256x1504','2560x1600','3840x2160'
$count = 0
foreach ($area in $areas) {
    $width,$height = [int[]]($area -split 'x')
    $previous = 1.0
    foreach ($dpi in 96,120,144,168,192,240,288) {
        $factor = Get-GuiWinPeScale -Width $width -Height $height -Dpi $dpi
        if ($factor -lt $previous -or $factor -gt ($dpi / 96.0) -or
            ($factor -gt 1 -and (1024 * $factor + 24 -gt $width + 0.001 -or 800 * $factor + 12 -gt $height + 0.001))) {
            throw "Invalid WinPE scale $factor for $area at $dpi DPI."
        }
        $previous = $factor
        $count++
    }
}
if ((Get-GuiWinPeScale -Width 3840 -Height 2160 -Dpi 192) -ne 2 -or
    (Get-GuiWinPeScale -Width 1366 -Height 768 -Dpi 192) -ne 1 -or
    (Get-GuiWinPeScale -Width 1920 -Height 1080 -Dpi 192) -ne 1.335) {
    throw 'Expected native, limited and full high-DPI scaling on representative work areas.'
}

# Surface Laptop 7 at 150%, including a taskbar, and an equivalent
# virtualized 96-DPI desktop. Never apply the Windows scale twice.
$dpiCases = @(
    @{ Window=144; System=0;   Graphics=96;  Override=0;   Expected=144; Source='GetDpiForWindow' }
    @{ Window=96;  System=144; Graphics=144; Override=0;   Expected=96;  Source='GetDpiForWindow' }
    @{ Window=0;   System=144; Graphics=96;  Override=0;   Expected=144; Source='GetDpiForSystem' }
    @{ Window=0;   System=0;   Graphics=120; Override=0;   Expected=120; Source='Graphics' }
    @{ Window=0;   System=0;   Graphics=0;   Override=0;   Expected=96;  Source='Default' }
    @{ Window=96;  System=0;   Graphics=96;  Override=150; Expected=144; Source='GetDpiForWindow' }
    @{ Window=144; System=0;   Graphics=144; Override=150; Expected=144; Source='GetDpiForWindow' }
)
foreach ($case in $dpiCases) {
    $result = Resolve-GuiDpi -WindowDpi $case.Window -SystemDpi $case.System -GraphicsDpi $case.Graphics -ScalePercent $case.Override
    if ($result.Source -ne $case.Source -or $result.Effective -ne $case.Expected -or
        ($case.Window -gt 0 -and $result.Detected -ne $case.Window)) {
        throw "Unexpected DPI $result in $($case.Source) test."
    }
}
$surfaceDpi = Resolve-GuiDpi -WindowDpi 144 -GraphicsDpi 96
$surface = Get-GuiDesktopSizing -Width 2496 -Height 1592 -Dpi $surfaceDpi.Effective
$virtualDpi = Resolve-GuiDpi -WindowDpi 96 -GraphicsDpi 144
$virtual = Get-GuiDesktopSizing -Width 1664 -Height 1061 -Dpi $virtualDpi.Effective
if ($surface.Scale -ne 1.5 -or $surface.Width -ne 1620 -or $surface.Height -ne 1230 -or
    $virtual.Scale -ne 1 -or $virtual.Width -ne 1080) { throw 'Surface layout scale mismatch.' }

$desktopCount = 0
foreach ($area in ($areas + @('2496x1664','2496x1592','800x600'))) {
    $width,$height = [int[]]($area -split 'x')
    foreach ($dpi in 96,120,144,168,192,240,288) {
        $size = Get-GuiDesktopSizing -Width $width -Height $height -Dpi $dpi
        if ($size.Width -gt $width - 32 -or $size.Height -gt $height - 40 -or
            $size.Scale -lt 1 -or $size.Scale -gt $dpi / 96.0 -or
            ($width -ge 852 -and $size.Width -lt [int](820 * $size.Scale)) -or
            ($width -ge (820 * $dpi / 96.0 + 32) -and $size.Scale -ne $dpi / 96.0)) {
            throw "Desktop sizing overflow for $area at $dpi DPI."
        }
        $desktopCount++
    }
}

# Windows 11 ARM64 at 150%: all six headings had enough width but only
# 26 px of height for an intrinsic line height of 28 px.
$surfaceHeadings = @(
    @{ Name='Target';       Preferred=118; Available=1156 }
    @{ Name='AssignedName'; Preferred=275; Available=967 }
    @{ Name='Association';  Preferred=157; Available=1187 }
    @{ Name='Status';       Preferred=56;  Available=1136 }
    @{ Name='Export';       Preferred=59;  Available=1307 }
    @{ Name='Offboarding';  Preferred=106; Available=1064 }
)
$headingChecks = 0
$statusChecks = 0
$activityChecks = 0
# Minimal stand-ins for the real controls and measured text. Deliberately
# supply wider font metrics than the design for buttons and one caption.
foreach ($mode in 'Windows','WinPE') {
    $isWinPE = $mode -eq 'WinPE'
    foreach ($layoutScale in 1.0,1.25,1.5,1.75,2.0,2.5,3.0) {
        if (-not $GeometryOnly) {
            $font = New-GuiFont -Size 9
            try {
                if ($font.Unit -ne 'Pixel' -or $font.Size -ne (12 * $layoutScale)) {
                    throw "Incorrect $mode font at scale $layoutScale."
                }
            }
            finally { $font.Dispose() }
        }

        $usesInteractiveUserAuthentication = $true
        $showTenantSelector = $false
        $content = @{ ClientSize=@{Width=1000*$layoutScale;Height=690*$layoutScale}
                      AutoScrollPosition=@{Y=0}; HorizontalScroll=@{}; VerticalScroll=@{} }
        $caption = @{ Tag='Caption:Manufacturer'; Width=[int](105*$layoutScale); PreferredSize=@{Width=[int](117*$layoutScale)} }
        $value = @{ Tag='Value:Manufacturer' }
        $deviceCard = @{ Left=[int](14*$layoutScale); Controls=@($caption,$value) }
        $connectionCard = @{ Controls=@() }
        $associationCard = @{ Controls=@() }
        $cloudCard = @{ Controls=@() }
        $assignmentPanel = @{}
        $statusBar = @{ Padding=@{ Vertical=2*[int](4*$layoutScale) } }
        $statusLabel = @{ PreferredSize=@{ Height=[int](18*$layoutScale) } }
        $tenantSelector = @{ Width=[int](220*$layoutScale); Height=22*$layoutScale }
        $targetTenantRow = @{ Height=46*$layoutScale }
        $targetTenantDescription = @{}
        $targetTenantTitle = @{}
        $assignedNameTitle = @{}
        $assignmentTitle = @{}
        $targetTenantValue = @{}
        $btnSignIn = @{ Width=118*$layoutScale }
        $assignedNameRow = @{ Height=46*$layoutScale }
        $assignedNameDescription = @{}
        $assignedNameInput = @{ Width=220*$layoutScale; Height=24*$layoutScale }
        $btnUpdateName = @{ Width=118*$layoutScale }
        $assignmentRow = @{}
        $assignmentDescription = @{}
        $assignmentSeparator = @{}
        $actionsPanel = @{ Right=982*$layoutScale }
        $btnAssociateHost = @{ Width=96*$layoutScale }
        $btnAssign = @{ Width=94*$layoutScale }
        $btnClearActivity = @{ Width=[int](64*$layoutScale); Height=[int](24*$layoutScale) }
        $btnCopyActivity = @{ Width=[int](64*$layoutScale); Height=[int](24*$layoutScale) }
        $activityTitle = @{ Top=604*$layoutScale }
        $activityCard = @{ Top=[int](630*$layoutScale) }
        $consoleBox = @{ Left=12*$layoutScale }
        $rowTools = @{ Panel=@{}; Title=@{}; Description=@{}; Buttons=@(@{Width=112},@{Width=112}); Separator=@{} }
        $rowExport = @{ Panel=@{}; Title=@{}; Description=@{}; Buttons=@(@{Width=118}); Separator=@{} }
        $rowOffboard = @{ Panel=@{}; Title=@{}; Description=@{}; Buttons=@(@{Width=88},@{Width=88},@{Width=88}); Separator=$null }
        $headings = @($targetTenantTitle,$assignedNameTitle,$assignmentTitle,$rowTools.Title,$rowExport.Title,$rowOffboard.Title)
        $descriptions = @($targetTenantDescription,$assignedNameDescription,$assignmentDescription,$rowTools.Description,$rowExport.Description,$rowOffboard.Description)
        for ($i=0; $i -lt $surfaceHeadings.Count; $i++) {
            $sample = $surfaceHeadings[$i]
            $headings[$i].Top = [int](5*$layoutScale)
            $headings[$i].Height = [int](17*$layoutScale)
            $headings[$i].Width = [int]($sample.Available*$layoutScale/1.5)
            $headings[$i].PreferredSize = @{
                Width = [int]($sample.Preferred*$layoutScale/1.5)
                Height = [int][Math]::Ceiling(28*$layoutScale/1.5)
            }
            $descriptions[$i].Top = [int](23*$layoutScale)
            $descriptions[$i].Height = [int](20*$layoutScale)
            if ($layoutScale -eq 1.5 -and ($headings[$i].Height -ne 26 -or $headings[$i].PreferredSize.Height -ne 28)) {
                throw 'Expected the original Surface heading height mismatch.'
            }
        }
        $btnAssociate = @{Width=96*$layoutScale}
        $allActionButtons = $rowTools.Buttons + $rowExport.Buttons + $rowOffboard.Buttons + @($btnAssociate,$btnAssign,$btnSignIn,$btnUpdateName)
        foreach ($button in $allActionButtons) {
            $button.PreferredSize = @{Width=[int](102*$layoutScale)}
        }
        # Surface Laptop 3 at 96 DPI needs 64x25 in the 64x24 design box.
        # At higher scales retain the design height if the font already fits.
        $wantedHeight = if ($layoutScale -eq 1) { 25 } else { [int](23*$layoutScale) }
        foreach ($button in @($btnCopyActivity,$btnClearActivity)) {
            $button.PreferredSize = @{Width=[int](64*$layoutScale); Height=$wantedHeight}
        }
        $minimum = if ($isWinPE) { [int](66*$layoutScale) } else { [int](96*$layoutScale) }
        foreach ($pass in 1,2) {
            Set-GuiControlMetrics
            $expectedStatusHeight = [int](18*$layoutScale) + 2*[int](4*$layoutScale)
            if ($statusBar.Height -ne $expectedStatusHeight) {
                throw "Incorrect status height in $mode at scale $layoutScale on pass $pass."
            }
            $statusChecks++
            for ($i=0; $i -lt $surfaceHeadings.Count; $i++) {
                $heading = $headings[$i]
                $description = $descriptions[$i]
                if ($heading.Height -lt $heading.PreferredSize.Height -or $heading.Width -lt $heading.PreferredSize.Width -or
                    $heading.Top -lt 0 -or $heading.Top + $heading.Height -ge $description.Top -or
                    $description.Top -ne [int](23*$layoutScale) -or $description.Top + $description.Height -gt [int](45*$layoutScale)) {
                    throw "Clipped or overlapping $($surfaceHeadings[$i].Name) heading in $mode at scale $layoutScale."
                }
                $bounds = "$($heading.Top),$($heading.Height)"
                if ($pass -eq 1) { $heading.FirstBounds = $bounds }
                elseif ($bounds -ne $heading.FirstBounds) { throw 'Heading moved on repeated measurement.' }
                $headingChecks++
            }
            Resize-GuiLayout
            foreach ($button in @($btnCopyActivity,$btnClearActivity)) {
                if ($button.Height -ne [Math]::Max([int](24*$layoutScale),$wantedHeight) -or
                    $button.Top + $button.Height -ge $activityCard.Top -or
                    $button.Width -lt $button.PreferredSize.Width -or $activityCard.Top -ne [int](630*$layoutScale)) {
                    throw "Activity button size or spacing failed in $mode at scale $layoutScale on pass $pass."
                }
                $activityChecks++
            }
            if ($caption.Width -ne $caption.PreferredSize.Width -or $value.Left -le $caption.Width + $deviceCard.Left -or
                $btnAssociateHost.Width -ne $btnAssociate.Width -or $btnAssign.Left + $btnAssign.Width -ge $btnAssociateHost.Left) {
                throw "Overlapping caption or action buttons in $mode at scale $layoutScale."
            }
            foreach ($row in @($rowOffboard,$rowExport,$rowTools)) {
                if ($row.Title.Width -ne $row.Description.Width) { throw 'Title and description disagree on button boundary.' }
                $edge = [int](14*$layoutScale) + $row.Description.Width
                foreach ($button in $row.Buttons) {
                    if ($button.Width -lt $button.PreferredSize.Width -or $button.Left -le $edge -or
                        $button.Left + $button.Width -gt $row.Panel.Width) { throw "Clipped action in $mode at $layoutScale." }
                    $edge = $button.Left + $button.Width
                }
            }
            if ($targetTenantValue.Width -le 0 -or $targetTenantValue.Left + $targetTenantValue.Width -ge $btnSignIn.Left -or
                $assignedNameInput.Left + $assignedNameInput.Width -ge $btnUpdateName.Left -or
                $activityCard.Height -ne $minimum -or $consoleBox.Height -ne ($minimum - [int](22*$layoutScale))) {
                throw "Overlapping controls or invalid Activity height in $mode on pass $pass."
            }
        }
        $usesInteractiveUserAuthentication = $false
        # A short fallback font still needs room for the progress indicator.
        $statusLabel.PreferredSize.Height = [int](12*$layoutScale)
        Set-GuiControlMetrics
        if ($statusBar.Height -ne [int](16*$layoutScale) + 2*[int](4*$layoutScale)) {
            throw "Status bar does not reserve progress height in $mode at $layoutScale."
        }
        $statusChecks++
        $showTenantSelector = $true
        $content.ClientSize.Width = [int](780*$layoutScale)
        $content.ClientSize.Height = 900*$layoutScale
        Resize-GuiLayout
        if ($tenantSelector.Left -le ($targetTenantDescription.Width + 14*$layoutScale) -or
            $tenantSelector.Left + $tenantSelector.Width -gt $targetTenantRow.Width -or
            $actionsPanel.Width -gt $content.ClientSize.Width) { throw 'Backend controls overlap.' }
        if ($content.AutoScroll -or $activityCard.Height -ne ($content.ClientSize.Height - [int](630*$layoutScale) - [int](12*$layoutScale))) {
            throw "Activity did not expand with the window in $mode."
        }
        # A taller fallback font on only one button must clear the log on both.
        $btnClearActivity.PreferredSize.Height = [int](29*$layoutScale)
        $btnCopyActivity.PreferredSize.Width = [int](102*$layoutScale)
        foreach ($pass in 1,2) {
            Set-GuiControlMetrics
            Resize-GuiLayout
            if ($btnCopyActivity.Height -ne $btnClearActivity.PreferredSize.Height -or
                $btnClearActivity.Height -ne $btnCopyActivity.Height -or $btnCopyActivity.Width -lt $btnCopyActivity.PreferredSize.Width -or
                $btnCopyActivity.Left + $btnCopyActivity.Width -ge $btnClearActivity.Left -or
                $activityCard.Top -ne ($activityTitle.Top + $btnCopyActivity.Height + [int]$layoutScale)) {
                throw "Activity controls overlap or moved after layout in $mode at scale $layoutScale."
            }
            $activityChecks++
        }
        $content.ClientSize.Height = 610*$layoutScale
        Resize-GuiLayout
        if (-not $content.AutoScroll) { throw "Small window should allow scrolling in $mode." }
        $scrollHeight = $content.AutoScrollMinSize.Height
        $content.AutoScrollPosition.Y = -40
        $activityCard.Top -= 40
        Resize-GuiLayout
        if ($content.AutoScrollMinSize.Height -ne $scrollHeight) { throw "Scrolling changed the layout in $mode." }
    }
}
Write-Host "PASS: $($dpiCases.Count) DPI source cases, $count WinPE and $desktopCount desktop DPI/work-area cases. $headingChecks heading, $statusChecks status height and $activityChecks Activity checks. Resize, metrics and scroll checks. GeometryOnly=$GeometryOnly"
