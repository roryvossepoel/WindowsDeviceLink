<#
Exercise production GUI result handling with synthetic cmdlet/UI boundaries.
No WinForms window, native device operation or network request is performed.
#>
[CmdletBinding()]
param([string]$ModulePath)

$ErrorActionPreference = 'Stop'
if (-not $ModulePath) { $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1' }
Remove-Module WindowsDeviceLink -Force -ErrorAction SilentlyContinue
Import-Module (Resolve-Path -LiteralPath $ModulePath).Path -Force -ErrorAction Stop
$command = Get-Command Show-WindowsDeviceLink -Module WindowsDeviceLink -ErrorAction Stop

$definitions = foreach ($name in @(
    'Assert-GuiCloudStatus','Get-GuiCloudStateText','Refresh-CloudView',
    'Invoke-GuiOnline','Invoke-GuiAssociate','Invoke-GuiCloudOffboard',
    'Invoke-GuiFullOffboard','Test-GuiLocalResetAvailable'
)) {
    $definition = $command.ScriptBlock.Ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true)
    if (-not $definition) { throw "FAIL: GUI function '$name' was not found." }
    # Replace only the UI event pump; all result/state decisions remain production code.
    $definition.Extent.Text.Replace('[System.Windows.Forms.Application]::DoEvents()', '$null = $null')
}
$production = [scriptblock]::Create($definitions -join [Environment]::NewLine)
$shown = $command.ScriptBlock.Ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
        $node.Member.Value -eq 'Add_Shown'
}, $true)
if (-not $shown) { throw 'FAIL: GUI startup handler was not found.' }
$startup = [scriptblock]::Create($shown.Arguments[0].ScriptBlock.EndBlock.Extent.Text)

$tenantA = '11111111-1111-1111-1111-111111111111'
$tenantB = '22222222-2222-2222-2222-222222222222'
$cases = @(
    @{Name='Refresh known pre-association';Action='Online';State='preassociated';Success=$true},
    @{Name='Refresh confirmed absence';Action='Online';State='NotAssociated';Success=$true},
    @{Name='Refresh reports lookup failure';Action='Online';State='Unknown'},
    @{Name='Refresh rejects error with stale-looking state';Action='Online';State='associated';LookupError=$true},
    @{Name='Refresh exception invalidates previous absence';Action='Online';ThrowLookup=$true;CachedAbsent=$true},
    @{Name='Startup accepts known state';Action='Startup';State='preassociated';Success=$true},
    @{Name='Startup reports returned lookup failure';Action='Startup';State='Unknown'},
    @{Name='Backend Associate verifies expected final state';Action='Associate';State='associated';Success=$true},
    @{Name='Backend Associate rejects failed read-back';Action='Associate';State='Unknown'},
    @{Name='Backend Associate rejects pending cloud state';Action='Associate';State='preassociated'},
    @{Name='Backend Associate rejects absent record';Action='Associate';State='NotAssociated'},
    @{Name='Backend Associate rejects different tenant';Action='Associate';State='associated';OtherTenant=$true},
    @{Name='Backend Associate rejects incomplete local state';Action='Associate';State='associated';LocalIncomplete=$true},
    @{Name='Direct Associate verifies expected final state';Action='Associate';Direct=$true;State='associated';Success=$true},
    @{Name='Direct Associate rejects blocked initialization';Action='Associate';Direct=$true;State='Unknown';Blocked=$true},
    @{Name='Direct Associate rejects failed subsequent read-back';Action='Associate';Direct=$true;State='Unknown'},
    @{Name='Direct Associate rejects different tenant';Action='Associate';Direct=$true;State='associated';OtherTenant=$true},
    @{Name='Cloud offboarding verifies confirmed absence';Action='CloudOffboard';State='NotAssociated';Success=$true},
    @{Name='Cloud offboarding rejects failed read-back';Action='CloudOffboard';State='Unknown'},
    @{Name='Cloud offboarding rejects remaining association';Action='CloudOffboard';State='associated'},
    @{Name='Full offboarding verifies confirmed absence';Action='FullOffboard';State='NotAssociated';Success=$true},
    @{Name='Full offboarding rejects failed read-back';Action='FullOffboard';State='Unknown'},
    @{Name='Full offboarding rejects remaining association';Action='FullOffboard';State='preassociated'}
)
foreach ($case in $cases) {
    & {
        param($case,$production,$startup,$tenantA,$tenantB)
        . $production
        $backendMode=-not [bool]$case.Direct
        $usesInteractiveUserAuthentication=-not $backendMode
        $hasDirectTenantCatalog=$false; $isWinPE=$false; $Method='DeviceCode'
        $BackendUri=[uri]'https://backend.example.invalid/api/devicelink'
        $BackendApiKey=ConvertTo-SecureString 'synthetic-key' -AsPlainText -Force
        $TimeoutSeconds=37
        $colorCardAccent='accent'; $colorCardTint='tint'
        $cloudCard=[pscustomobject]@{BackColor=''}
        $ui=@{}
        foreach ($name in @('CloudState','CloudTenant','CloudId','CloudChecked','Authentication','Endpoint','TenantScope')) {
            $ui[$name]=[pscustomobject]@{Text=''}
        }
        $ui.CloudAccent=[pscustomobject]@{BackColor=''}
        $btnSignIn=[pscustomobject]@{Text='Sign out'}
        $toolTip=[pscustomobject]@{}
        $toolTip | Add-Member ScriptMethod SetToolTip {param($Control,$Message)}
        $assignedNameInput=[pscustomobject]@{Text='';ClearCount=0}
        $assignedNameInput | Add-Member ScriptMethod Clear {$this.Text='';$this.ClearCount++}

        $script:WdlGuiBusy=$false
        $script:WdlGuiSessionAuthenticated=$true
        $script:WdlGuiSessionTenantId=$tenantA
        $script:WdlGuiSessionAccountName='Synthetic account'
        $script:WdlGuiSupport=[pscustomobject]@{Supported=$true;Environment='Windows'}
        $script:WdlGuiLocalAssociation=[pscustomobject]@{FirmwareState='2/4'}
        $script:WdlGuiCloudStatus=[pscustomobject]@{
            AssociationPresent=(-not $case.CachedAbsent)
            AssociationState=$(if($case.CachedAbsent){'NotAssociated'}else{'preassociated'})
            TenantId=$tenantA
        }
        $script:GuiResultReadBack=[pscustomobject]@{
            CloudChecked=$true
            AssociationPresent=$(if($case.State -eq 'Unknown' -or $case.ThrowLookup){$null}else{$case.State -ne 'NotAssociated'})
            AssociationState=$case.State
            AssociationId='33333333-3333-3333-3333-333333333333'
            TenantId=$(if($case.OtherTenant){$tenantB}else{$tenantA})
            AssociationError=$(if($case.State -eq 'Unknown' -or $case.LookupError){'Synthetic lookup failure'}else{$null})
        }
        $script:GuiResultTrace=New-Object System.Collections.Generic.List[string]
        $script:GuiResultStatus=$null; $script:GuiResultError=$null
        $script:GuiCompletionTimeout=$null

        function Set-GuiBusy {
            param([bool]$Busy,[string]$StatusText)
            $script:WdlGuiBusy=$Busy
            if ($StatusText) { Set-GuiStatus $StatusText }
        }
        function Set-GuiStatus {param([string]$Text) $script:GuiResultStatus=$Text}
        function Show-GuiError {param([string]$Message) $script:GuiResultError=$Message}
        function Write-GuiConsole {param($Message,[switch]$Command,[switch]$Warning,[switch]$ErrorMessage)}
        function Write-GuiObject {param($InputObject)}
        function Update-GuiTargetTenantDisplay {}
        function Get-SelectedTenantId {$tenantA}
        function Get-TenantDisplayName {param($TenantId) 'Tenant Alpha'}
        function Sync-GuiAssignedNameInput { param([switch]$DiscardDraft) }
        function Get-GuiRequestedDeviceName {''}
        function Get-GuiBackendParameters {@{}}
        function Get-GuiAuthParameters {@{}}
        function Get-GuiOperationParameters {@{TimeoutSeconds=$TimeoutSeconds}}
        function Invoke-GuiInformationCommand {param($ScriptBlock) & $ScriptBlock}
        function Confirm-GuiAction {param($Title,$Message,[switch]$DefaultNo) $true}
        function Refresh-LocalView {}
        function Get-CimInstance {param($ClassName,$ErrorAction) [pscustomobject]@{SerialNumber='SYNTHETIC-SERIAL'}}
        function Get-WindowsDeviceLinkBackendStatus {
            param($BackendUri,$BackendApiKey,$TimeoutSeconds)
            $script:GuiResultTrace.Add('ReadBack')
            if ($case.ThrowLookup) { throw 'Synthetic lookup exception' }
            $script:GuiResultReadBack
        }
        function Get-WindowsDeviceLinkStatusCore {
            param([switch]$Online,$TimeoutSeconds)
            $script:GuiResultTrace.Add('ReadBack')
            $script:GuiResultReadBack
        }
        function Set-WindowsDeviceLinkTenantCore {
            [CmdletBinding(SupportsShouldProcess=$true)]param($TargetTenantId,$TimeoutSeconds,[switch]$RepairExistingAssociation)
            $script:GuiResultTrace.Add('Assignment')
            [pscustomobject]@{Success=$true;Message='Synthetic assignment verified'}
        }
        function Complete-WindowsDeviceLinkAssociation {
            [CmdletBinding(SupportsShouldProcess=$true)]param([int]$TimeoutSeconds=180)
            $script:GuiResultTrace.Add('Completion')
            $script:GuiCompletionTimeout=$TimeoutSeconds
            if (-not $case.LocalIncomplete) { $script:WdlGuiLocalAssociation.FirmwareState='4/4' }
            [pscustomobject]@{Result='AssociatedLocally';Changed=$true;FirmwareVariablesPresent='4/4'}
        }
        function Initialize-WindowsDeviceLinkCore {
            [CmdletBinding(SupportsShouldProcess=$true)]param($TimeoutSeconds,[switch]$Associate)
            $script:GuiResultTrace.Add('Initialize')
            if (-not $case.Blocked) { $script:WdlGuiLocalAssociation.FirmwareState='4/4' }
            [pscustomobject]@{
                Action=$(if($case.Blocked){'Blocked'}else{'None'})
                AfterState=$(if($case.Blocked){'CloudUnknown'}else{'Associated'})
                AfterStatus=[pscustomobject]@{TenantId=$tenantA}
                AssociationRequested=$true
                AssociationResult=$(if($case.Blocked){$null}else{'AssociatedLocally'})
                Message=$(if($case.Blocked){'Initialization was blocked because the cloud state is unknown.'}else{'Synthetic completion verified'})
            }
        }
        function Invoke-WindowsDeviceLinkBackendOffboard {
            param($BackendUri,$BackendApiKey,$SerialNumber,$SourceTenantId,$TimeoutSeconds)
            $script:GuiResultTrace.Add('Offboard')
            [pscustomobject]@{Success=$true;Removed=$true}
        }
        function Reset-WindowsDeviceLinkFirmwareState {
            [CmdletBinding(SupportsShouldProcess=$true)]param()
            $script:GuiResultTrace.Add('Reset')
            [pscustomobject]@{Removed=$true}
        }

        switch ($case.Action) {
            'Online' {Invoke-GuiOnline}
            'Startup' {& $startup}
            'Associate' {Invoke-GuiAssociate}
            'CloudOffboard' {Invoke-GuiCloudOffboard}
            'FullOffboard' {Invoke-GuiFullOffboard}
        }
        $successMessage=switch ($case.Action) {
            'Online' {'Cloud lookup completed'}
            'Startup' {'Device and cloud state loaded'}
            'Associate' {'Association completed and verified'}
            'CloudOffboard' {'Cloud offboarding completed and verified'}
            'FullOffboard' {'Full offboarding completed and verified'}
        }
        if ($case.Success) {
            if ($script:GuiResultStatus -ne $successMessage -or $script:GuiResultError) {
                throw "FAIL: $($case.Name): expected verified success; got '$script:GuiResultStatus' / '$script:GuiResultError'."
            }
        }
        else {
            if ($script:GuiResultStatus -eq $successMessage -or $script:GuiResultStatus -match 'completed and verified') {
                throw "FAIL: $($case.Name) claimed success for an unverified outcome."
            }
            if ($case.Action -ne 'Startup' -and [string]::IsNullOrWhiteSpace($script:GuiResultError)) {
                throw "FAIL: $($case.Name) did not explain the failed outcome."
            }
            if ($case.Action -eq 'Startup' -and ($script:GuiResultStatus -ne 'Local state loaded; cloud check unavailable' -or $ui.CloudState.Text -ne 'Check failed')) {
                throw 'FAIL: Startup must distinguish a lookup failure from loaded cloud state.'
            }
        }
        if ($case.ThrowLookup -and ($script:WdlGuiCloudStatus -or (Test-GuiLocalResetAvailable))) {
            throw 'FAIL: A failed refresh retained old confirmed absence and allowed Backend local reset.'
        }
        if ($case.Blocked -and 'ReadBack' -in $script:GuiResultTrace) {
            throw 'FAIL: A blocked initialization must be reported before a later lookup can obscure it.'
        }
        if ($case.Action -eq 'Associate' -and $backendMode -and $script:GuiCompletionTimeout -ne $TimeoutSeconds) {
            throw 'FAIL: Backend completion ignored the requested GUI timeout.'
        }
        foreach ($mutation in @('Assignment','Completion','Initialize','Offboard','Reset')) {
            if (@($script:GuiResultTrace | Where-Object {$_ -eq $mutation}).Count -gt 1) {
                throw "FAIL: $($case.Name) repeated '$mutation' after a failed verification."
            }
        }
        if ($script:WdlGuiBusy) { throw "FAIL: $($case.Name) did not release its busy state." }
    } $case $production $startup $tenantA $tenantB
    Write-Host "PASS: $($case.Name)"
}
Write-Host 'PASS: GUI result handling preserves failed/unknown states and verifies expected completion outcomes.'
