# Exercise the packaged Direct-mode handlers without WinForms, Graph or hardware.
[CmdletBinding()]
param([string]$ModulePath)

$ErrorActionPreference = 'Stop'
if (-not $ModulePath) { $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1' }
Remove-Module WindowsDeviceLink -Force -ErrorAction SilentlyContinue
Import-Module (Resolve-Path -LiteralPath $ModulePath).Path -Force

$gui = (Get-Command Show-WindowsDeviceLink -Module WindowsDeviceLink).ScriptBlock
$definitions = foreach ($name in @(
    'Invoke-GuiSignIn','Invoke-GuiOnline','Refresh-CloudView','Invoke-GuiInformationCommand',
    'Get-GuiCloudStateText','Assert-GuiCloudStatus','Get-GuiAuthParameters','Set-GuiCapabilities',
    'Test-GuiLocalResetAvailable','Get-GuiAssignedNameAvailability','Test-GuiAssignedNameChanged'
)) {
    $definition = $gui.Ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true)
    if (-not $definition) { throw "FAIL: Missing GUI function $name." }
    $definition.Extent.Text.Replace('[System.Windows.Forms.Application]::DoEvents()', '')
}
. ([scriptblock]::Create($definitions -join [Environment]::NewLine))

$Method = 'Interactive'
$backendMode = $hasDirectTenantCatalog = $false
$usesInteractiveUserAuthentication = $true
$script:WdlGuiSupport = @{ Supported=$true; Environment='Windows' }
$script:WdlGuiLocalAssociation = @{ FirmwareState='4/4' }
$context = @{
    TenantId='11111111-1111-1111-1111-111111111111'; Account='tester@example.invalid'
    AuthType='Delegated'; TokenCredentialType='InteractiveBrowser'; WamEnabled=$true
    Scopes=@('DeviceManagementServiceConfig.ReadWrite.All','Unrelated.Scope')
}
$ui = @{}
foreach ($field in @('Authentication','Endpoint','TenantScope','CloudState','CloudTenant','CloudId','CloudChecked','CloudAccent')) {
    $ui[$field] = @{}
}
$cloudCard = @{}
foreach ($control in @('btnRefresh','btnSignIn','btnOnline','btnExport','btnAssign','btnAssociate',
    'btnCloudOffboard','btnLocalOffboard','btnFullOffboard','btnUpdateName','assignedNameInput','assignedNameDescription')) {
    Set-Variable -Name $control -Value @{}
}
$toolTip = [pscustomobject]@{}
$toolTip | Add-Member ScriptMethod SetToolTip { param($Control,$Message) }

function Get-SelectedTenantId { $context.TenantId }
function Get-SelectedClientId {}
function Get-TenantDisplayName { param($TenantId) $TenantId }
function Get-MgContext { $context }
function Format-WindowsDeviceLinkGraphSession {
    param($GraphContext)
    & (Get-Module WindowsDeviceLink) { param($Value) Format-WindowsDeviceLinkGraphSession -GraphContext $Value } $GraphContext
}
function Get-GuiOperationParameters { @{} }
function Update-GuiTargetTenantDisplay {}
function Sync-GuiAssignedNameInput { param([switch]$DiscardDraft) }
function Set-GuiSigningInState {}
function Clear-GuiSessionAuthentication {
    param([switch]$ForceGraphDisconnect,[switch]$LocalOnly)
    $script:WdlGuiSessionAuthenticated = $false
    $script:WdlGuiSessionTenantId = $script:WdlGuiSessionAccountName = $null
}
function Write-GuiConsole {
    param($Message,[switch]$Command,[switch]$Warning)
    if ($Message -like 'Graph session *') { $script:graphEvidence += $Message }
}
function Write-GuiObject { param($InputObject) }
function Set-GuiBusy {
    param($Busy,$StatusText)
    $script:WdlGuiBusy = $Busy
    if (-not $Busy) { Set-GuiCapabilities }
}
function Set-GuiStatus { param($Message) $script:statuses += $Message }
function Show-GuiError { param($Message) $script:messages += $Message }
function Get-WindowsDeviceLinkStatusCore {
    param($Method,$Online,$TenantId,$Environment,$ClientTimeout)
    if ($Method -ne 'Interactive' -or -not $Online -or $TenantId -ne $context.TenantId) { throw 'Unexpected lookup parameters.' }
    $script:lookups++
    if (-not $script:WdlGuiSupport.Supported) {
        return [pscustomobject]@{
            Supported=$false; SerialNumber='TEST-VM'; CloudChecked=$true
            AssociationState=$vmState; AssociationPresent=($vmState -eq 'associated')
            AssociationId=$(if ($vmState -eq 'associated') { 'record' }); TenantId=$TenantId
            AssociationError=$null
        }
    }
    if ($signIn) {
        Write-Information 'Checking WAM' -Tags WindowsDeviceLinkWamRefresh -InformationAction Continue
    }
    Write-Information 'Retrying once' -Tags WindowsDeviceLinkInteractiveRetry -InformationAction Continue
    if ($failed) {
        return [pscustomobject]@{CloudChecked=$true; AssociationState='Unknown'; AssociationPresent=$null; AssociationError='HTTP 401 after one new Interactive sign-in'}
    }
    [pscustomobject]@{CloudChecked=$true; AssociationState='associated'; AssociationPresent=$true; AssociationId='record'; TenantId=$TenantId}
}

foreach ($signIn in @($true,$false)) {
    foreach ($failed in @($false,$true)) {
        $script:lookups = 0
        $script:statuses = @()
        $script:messages = @()
        $script:graphEvidence = @()
        if ($signIn) {
            Clear-GuiSessionAuthentication
            Invoke-GuiSignIn
            $expected = if ($failed) { 'Signed in; cloud association check failed' } else { 'Signed in; cloud association loaded' }
        } else {
            Invoke-GuiOnline
            $expected = if ($failed) { 'Cloud lookup failed' } else { 'Cloud lookup completed' }
        }
        if ($script:lookups -ne 1 -or @($script:statuses -like '*401*Reconnecting once*').Count -ne 1 -or
            @($script:statuses -like '*401*Checking the WAM session*').Count -ne [int]$signIn -or
            $script:statuses[-1] -ne $expected -or $script:WdlGuiBusy -or -not $btnOnline.Enabled -or
            -not $script:WdlGuiSessionAuthenticated -or $script:WdlGuiSessionTenantId -ne $context.TenantId -or
            $script:WdlGuiSessionAccountName -ne $context.Account) {
            throw "FAIL: Expected '$expected' with the original session. Got $script:statuses $script:messages"
        }
        if ($failed -and $script:graphEvidence.Count) { throw 'FAIL: Graph evidence must follow a successful lookup.' }
        if (-not $failed -and ($script:graphEvidence.Count -ne 1 -or
            $script:graphEvidence[0] -cne 'Graph session | AuthType=Delegated | TokenCredentialType=InteractiveBrowser | WamEnabled=True | DeviceManagementServiceConfig.ReadWrite.All=True')) {
            throw 'FAIL: Interactive activity must report only the route, WAM status and relevant scope.'
        }
        if ($failed) {
            if ($script:messages.Count -ne 1 -or $script:messages[0] -notlike '*HTTP 401*' -or
                $ui.CloudState.Text -ne 'Unknown' -or $null -ne $script:WdlGuiCloudStatus.AssociationPresent -or
                $ui.CloudId.Text -eq 'record' -or $btnAssign.Enabled -or $btnAssociate.Enabled -or
                $btnCloudOffboard.Enabled -or $btnFullOffboard.Enabled -or $btnUpdateName.Enabled) {
                throw 'FAIL: Terminal 401 must explain the failure, replace stale state and disable cloud writes.'
            }
        } elseif ($script:messages.Count -or $ui.CloudState.Text -ne 'Associated' -or
            $ui.CloudId.Text -ne 'record' -or -not $btnCloudOffboard.Enabled) {
            throw 'FAIL: Verified association did not restore the cloud record and actions.'
        }
        Write-Host "PASS: $expected"
    }
}

# The sign-in lookup and the Status button must work equally well on a VM
# with a BIOS serial and no usable local DeviceLink runtime.
$script:WdlGuiSupport = @{ Supported=$false; Environment='Windows'; Reason='Runtime unavailable' }
$script:WdlGuiLocalAssociation = @{ FirmwareState='2/4' }
$script:WdlGuiCloudStatus = $null
$script:lookups = 0
$script:messages = @()
Clear-GuiSessionAuthentication
Set-GuiCapabilities
if ($btnOnline.Enabled) { throw 'FAIL: Direct refresh requires sign-in.' }
$vmState = 'NotAssociated'
Invoke-GuiSignIn
if (-not $btnOnline.Enabled -or $ui.CloudState.Text -ne 'Not associated' -or $script:lookups -ne 1) {
    throw 'FAIL: A successful signed-in lookup must enable Refresh cloud without a local runtime.'
}
foreach ($vmState in @('NotAssociated','associated')) {
    $previous = $script:lookups
    Invoke-GuiOnline
    if (-not $btnOnline.Enabled -or $script:lookups -ne ($previous + 1) -or $script:messages.Count -or
        $script:WdlGuiCloudStatus.AssociationState -ne $vmState -or $script:statuses[-1] -ne 'Cloud lookup completed') {
        throw "FAIL: A read-only VM refresh must show the current cloud state ($vmState)."
    }
    foreach ($button in @($btnAssign,$btnAssociate,$btnUpdateName,$btnExport,$btnCloudOffboard,$btnLocalOffboard,$btnFullOffboard)) {
        if ($button.Enabled) { throw 'FAIL: Cloud refresh must not enable runtime-dependent operations.' }
    }
}
# A confirmed cloud assignment is independent of the runtime. No local or
# lifecycle operation should become available when only its name is editable.
$script:WdlGuiCloudStatus.AssociationId='33333333-3333-3333-3333-333333333333'
$script:WdlGuiCloudStatus | Add-Member NoteProperty CanUpdateAssociatedName $true
$script:WdlGuiCloudStatus | Add-Member NoteProperty AssignedDeviceNameKnown $true
$script:WdlGuiCloudStatus | Add-Member NoteProperty AssignedDeviceName 'DEVICE-OLD'
$assignedNameInput.Text='DEVICE-NEW'
Set-GuiCapabilities
if (-not $assignedNameInput.Enabled -or -not $btnUpdateName.Enabled) {
    throw 'FAIL: An identified associated device must allow an Autopilot assignment without the local runtime.'
}
foreach ($button in @($btnAssign,$btnAssociate,$btnExport,$btnCloudOffboard,$btnLocalOffboard,$btnFullOffboard)) {
    if ($button.Enabled) { throw 'FAIL: A cloud name edit enabled an unrelated action.' }
}
Invoke-GuiSignIn
if ($btnOnline.Enabled -or $btnUpdateName.Enabled -or $script:WdlGuiSessionAuthenticated) { throw 'FAIL: Sign-out must disable Direct refresh and name updates.' }
Write-Host 'PASS: VM sign-in, cloud refresh and verified associated naming without a runtime, with lifecycle operations disabled'
