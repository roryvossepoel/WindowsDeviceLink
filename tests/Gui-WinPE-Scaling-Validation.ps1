# Exercise the staged GUI without opening a form, signing in or touching device state.
[CmdletBinding()]
param([Parameter(Mandatory)][scriptblock]$GuiScript)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
foreach ($name in 'Get-GuiWinPeScale','Resize-GuiLayout','New-GuiFont') {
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

# Minimal stand-ins for the properties read and written by Resize-GuiLayout.
# Run each layout twice to catch cumulative growth and drift.
foreach ($mode in 'Windows','WinPE','WinPE-2x') {
    $isWinPE = $mode -ne 'Windows'
    $layoutScale = if ($mode -eq 'WinPE-2x') { 2 } else { 1 }
    $font = New-GuiFont -Size 9
    try {
        if ($isWinPE -and ($font.Unit -ne 'Pixel' -or $font.Size -ne (12 * $layoutScale))) {
            throw 'WinPE fonts must scale once in pixels.'
        }
        if (-not $isWinPE -and ($font.Unit -ne 'Point' -or $font.Size -ne 9)) {
            throw 'Full Windows must retain point-based fonts.'
        }
    }
    finally { $font.Dispose() }

    $usesInteractiveUserAuthentication = $true
    $showTenantSelector = $false
    $content = @{ ClientSize=@{Width=1000*$layoutScale;Height=690*$layoutScale}
                  AutoScrollPosition=@{Y=0}; HorizontalScroll=@{}; VerticalScroll=@{} }
    $deviceCard = @{ Left=14*$layoutScale; Controls=@() }
    $connectionCard = @{ Controls=@() }
    $associationCard = @{ Controls=@() }
    $cloudCard = @{ Controls=@() }
    $assignmentPanel = @{}
    $targetTenantRow = @{}
    $targetTenantDescription = @{ Right=250*$layoutScale }
    $targetTenantValue = @{}
    $btnSignIn = @{ Width=118*$layoutScale }
    $assignedNameRow = @{}
    $assignedNameDescription = @{}
    $assignedNameInput = @{ Width=220*$layoutScale }
    $btnUpdateName = @{ Width=118*$layoutScale }
    $assignmentRow = @{}
    $assignmentSeparator = @{}
    $actionsPanel = @{ Right=982*$layoutScale }
    $btnAssociateHost = @{ Width=96*$layoutScale }
    $btnAssign = @{ Width=94*$layoutScale }
    $btnClearActivity = @{ Width=72*$layoutScale }
    $btnCopyActivity = @{ Width=72*$layoutScale }
    $activityTitle = @{ Top=604*$layoutScale }
    $activityCard = @{ Top=630*$layoutScale }
    $consoleBox = @{ Left=12*$layoutScale }
    $rowTools = @{ Panel=@{}; Buttons=@(@{Width=112},@{Width=112}); Separator=@{} }
    $rowExport = @{ Panel=@{}; Buttons=@(@{Width=118}); Separator=@{} }
    $rowOffboard = @{ Panel=@{}; Buttons=@(@{Width=88},@{Width=88},@{Width=88}); Separator=$null }

    $minimum = if ($isWinPE) { 66*$layoutScale } else { 96 }
    foreach ($pass in 1,2) {
        Resize-GuiLayout
        if ($targetTenantValue.Width -le 0 -or $targetTenantValue.Left + $targetTenantValue.Width -ge $btnSignIn.Left -or
            $assignedNameInput.Left + $assignedNameInput.Width -ge $btnUpdateName.Left -or
            $activityCard.Height -ne $minimum -or $consoleBox.Height -ne ($minimum - 22*$layoutScale)) {
            throw "Overlapping controls or invalid Activity height in $mode on pass $pass."
        }
    }
    $content.ClientSize.Height = 900*$layoutScale
    Resize-GuiLayout
    if ($content.AutoScroll -or $activityCard.Height -ne (258*$layoutScale)) {
        throw "Activity did not expand with the window in $mode."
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
Write-Host "PASS: $count simulated WinPE DPI/work-area cases, font units, resize and scroll checks."
