<#
Validates the real GUI name-field synchronization and change decisions without
opening WinForms, contacting a backend or changing local firmware. All identifiers
and names are synthetic.
#>
[CmdletBinding()]
param([string]$ModulePath)

$ErrorActionPreference = 'Stop'
if (-not $ModulePath) { $ModulePath = Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1' }
Remove-Module WindowsDeviceLink -Force -ErrorAction SilentlyContinue
Import-Module (Resolve-Path -LiteralPath $ModulePath).Path -Force -ErrorAction Stop
$command = Get-Command Show-WindowsDeviceLink -Module WindowsDeviceLink -ErrorAction Stop

$names = @(
    'Set-GuiAssignedNameText',
    'Update-GuiAssignedNameDraft',
    'Sync-GuiAssignedNameInput',
    'Test-GuiAssignedNameChanged',
    'Set-GuiCapabilities',
    'Test-GuiLocalResetAvailable',
    'Get-GuiAssignedNameAvailability',
    'Get-GuiRequestedDeviceName'
)
$definitions = foreach ($name in $names) {
    $definition = $command.ScriptBlock.Ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    },$true)
    if (-not $definition) { throw "FAIL: production GUI helper '$name' was not found." }
    $definition.Extent.Text
}
. ([scriptblock]::Create($definitions -join [Environment]::NewLine))

function Assert-True {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}
function Get-SelectedTenantId { $script:NameTestTarget }
function Assert-WindowsDeviceLinkDeviceName {
    param([string]$DeviceName)
    if ([string]::IsNullOrWhiteSpace($DeviceName) -or $DeviceName -notmatch '^[A-Za-z0-9][A-Za-z0-9-]{0,62}$') {
        throw 'Invalid synthetic test name.'
    }
}
function New-TestCloud {
    param(
        [string]$TenantId='11111111-1111-1111-1111-111111111111',
        [string]$Name='EXAMPLE-PC-006',
        [bool]$Known=$true,
        [bool]$Present=$true,
        [string]$State='preassociated',
        [string]$AssociationId='33333333-3333-3333-3333-333333333333',
        [bool]$Checked=$true,
        [string]$ErrorText=''
    )
    [pscustomobject]@{
        CloudChecked=$Checked
        AssociationError=$ErrorText
        AssociationPresent=$Present
        AssociationState=$State
        AssociationId=$AssociationId
        TenantId=$TenantId
        SerialNumber='SYNTHETIC-SERIAL'
        ManagedDeviceId=$null
        ManagedDeviceName=$null
        EnrolledDateTime=$null
        AssignedDeviceNameKnown=$Known
        AssignedDeviceName=$Name
    }
}
function Set-OperatorName {
    param([string]$Name)
    $assignedNameInput.Text=$Name
    Update-GuiAssignedNameDraft
}

$tenantA='11111111-1111-1111-1111-111111111111'
$tenantB='22222222-2222-2222-2222-222222222222'
$backendMode=$true
$backendCapabilities=@('TenantCatalog','MultitenantLookup','Reconcile','Offboarding','AssignedDeviceName')
$hasDirectTenantCatalog=$false
$usesInteractiveUserAuthentication=$false
$script:WdlGuiSessionTenantId=''
$script:WdlGuiSessionAuthenticated=$false
$script:WdlGuiSupport=[pscustomobject]@{Supported=$true;Environment='Windows'}
$script:WdlGuiLocalAssociation=[pscustomobject]@{FirmwareState='2/4'}
$script:WdlGuiNameFieldUpdating=$false
$script:WdlGuiNameDraftDirty=$false
$script:WdlGuiNameBaseline=''
$script:WdlGuiNameBaselineKnown=$false
$script:WdlGuiNameContextKey=$null
$assignedNameInput=[pscustomobject]@{Text='';Enabled=$false}
$script:NameTestTarget=''

$script:WdlGuiCloudStatus=New-TestCloud
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'EXAMPLE-PC-006') 'Initial cloud lookup did not show the current assigned name without a selected target.'
Assert-True (-not (Get-GuiAssignedNameAvailability).CanApply) 'Apply name must require a selected target.'
Write-Host 'PASS: known assigned name visible before target selection; Apply blocked'

$script:NameTestTarget=$tenantA
Sync-GuiAssignedNameInput -DiscardDraft
Assert-True ((Get-GuiAssignedNameAvailability).CanApply) 'Selected, eligible pre-association must allow name changes.'
Assert-True (-not (Test-GuiAssignedNameChanged)) 'An unchanged prefilled name enabled an update.'
Assert-True ((Get-GuiRequestedDeviceName) -ceq '') 'Associate would resubmit a prefilled unchanged name.'
Write-Host 'PASS: matching pre-association is visible but never treated as a new name request'

Set-OperatorName 'EXAMPLE-PC-007'
Assert-True ($script:WdlGuiNameDraftDirty -and (Test-GuiAssignedNameChanged)) 'Editing a name did not mark a real change.'
Assert-True ((Get-GuiRequestedDeviceName) -ceq 'EXAMPLE-PC-007') 'An edited name was not passed to the existing naming workflow.'
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'EXAMPLE-PC-007') 'Cloud refresh overwrote an operator draft.'
$script:WdlGuiCloudStatus=New-TestCloud -Name 'EXAMPLE-PC-008'
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'EXAMPLE-PC-007' -and $script:WdlGuiNameBaseline -ceq 'EXAMPLE-PC-008') 'A newer cloud value overwrote the operator draft or left a stale comparison baseline.'
Set-OperatorName 'EXAMPLE-PC-008'
Assert-True (-not (Test-GuiAssignedNameChanged) -and -not $script:WdlGuiNameDraftDirty) 'Returning to the latest cloud value did not disable Apply.'
Assert-True ((Get-GuiRequestedDeviceName) -ceq '') 'Returning to the latest cloud name still submitted a naming request.'
Write-Host 'PASS: edited drafts survive refresh, but exact equality is a no-op'

Set-OperatorName 'EXAMPLE-PC-009'
$script:WdlGuiCloudStatus=New-TestCloud -Name 'EXAMPLE-PC-009'
Sync-GuiAssignedNameInput -DiscardDraft
Assert-True ($assignedNameInput.Text -ceq 'EXAMPLE-PC-009' -and -not (Test-GuiAssignedNameChanged)) 'Verified successful naming should show the updated name without another enabled Apply.'
Write-Host 'PASS: a verified update remains visible in the field'

$script:NameTestTarget=$tenantB
Sync-GuiAssignedNameInput -DiscardDraft
Assert-True ($assignedNameInput.Text -ceq '' -and -not (Get-GuiAssignedNameAvailability).CanApply) 'The source tenant name leaked into a different target tenant.'
Set-OperatorName 'TARGET-PC-001'
Assert-True ((Get-GuiRequestedDeviceName) -ceq 'TARGET-PC-001') 'A deliberately entered target name must remain available for Move.'
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'TARGET-PC-001') 'Refresh erased the target tenant draft.'
$script:NameTestTarget=$tenantA
Sync-GuiAssignedNameInput -DiscardDraft
Assert-True ($assignedNameInput.Text -ceq 'EXAMPLE-PC-009') 'Returning to the original tenant did not restore its known assigned name.'
Write-Host 'PASS: tenant switching does not copy names between tenants'

Set-OperatorName 'EXAMPLE-PC-010'
$script:WdlGuiCloudStatus=$null
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'EXAMPLE-PC-010') 'An unsuccessful refresh erased an unfinished draft.'
Assert-True (-not (Test-GuiAssignedNameChanged) -and -not (Get-GuiAssignedNameAvailability).CanApply) 'A failed cloud lookup allowed an unsafe name update.'
$script:WdlGuiCloudStatus=New-TestCloud -Name 'EXAMPLE-PC-009'
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'EXAMPLE-PC-010' -and (Test-GuiAssignedNameChanged)) 'A verified refresh failed to preserve and re-enable the edited draft.'
$script:WdlGuiCloudStatus=New-TestCloud -Name 'REPLACEMENT-PC' -AssociationId '44444444-4444-4444-4444-444444444444'
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'REPLACEMENT-PC' -and -not $script:WdlGuiNameDraftDirty) 'An operator draft carried over to a different association ID.'
Write-Host 'PASS: failed refresh blocks Apply; changed association identity drops old drafts'

$script:WdlGuiCloudStatus=New-TestCloud -Name 'DO-NOT-DISPLAY' -Known:$false
Sync-GuiAssignedNameInput -DiscardDraft
Assert-True ($assignedNameInput.Text -ceq '') 'A cloud name marked unknown was displayed as verified.'
$script:WdlGuiCloudStatus=New-TestCloud -Name 'ASSOCIATED-PC' -State 'associated'
Sync-GuiAssignedNameInput -DiscardDraft
Assert-True ($assignedNameInput.Text -ceq 'ASSOCIATED-PC' -and -not (Get-GuiAssignedNameAvailability).CanApply) 'An unverified associated record must be read-only for Apply.'
$script:WdlGuiCloudStatus=New-TestCloud -Present:$false -State 'NotAssociated' -Name '' -Known:$false
Sync-GuiAssignedNameInput -DiscardDraft
Assert-True ($assignedNameInput.Text -ceq '' -and (Get-GuiAssignedNameAvailability).CanEnter -and -not (Get-GuiAssignedNameAvailability).CanApply) 'Absent cloud state should allow an optional new-registration name, not Apply.'
Set-OperatorName 'FUTURE-PC-001'
Assert-True ((Get-GuiRequestedDeviceName) -ceq 'FUTURE-PC-001') 'An optional name for new registration stopped working.'
Write-Host 'PASS: unknown, associated and not-associated states preserve safety and registration naming'

$backendMode=$false
$usesInteractiveUserAuthentication=$true
$script:WdlGuiSessionAuthenticated=$true
$script:WdlGuiSessionTenantId=$tenantA
$script:NameTestTarget=''
$script:WdlGuiCloudStatus=New-TestCloud -Name 'DIRECT-PC-001'
Sync-GuiAssignedNameInput -DiscardDraft
Assert-True ($assignedNameInput.Text -ceq 'DIRECT-PC-001' -and (Get-GuiRequestedDeviceName) -ceq '') 'Direct sign-in tenant did not recognize an unchanged cloud name.'
Set-OperatorName 'DIRECT-PC-002'
Assert-True ((Get-GuiRequestedDeviceName) -ceq 'DIRECT-PC-002') 'Direct mode did not accept an edited assigned name.'
Write-Host 'PASS: Direct-mode authenticated tenant fallback preserves unchanged/name-change semantics'

# An associated record permits a standalone Autopilot assignment regardless
# of enrollment. Existing device names and assignments remain distinct.
$script:WdlGuiLocalAssociation.FirmwareState='4/4'
$script:WdlGuiCloudStatus=New-TestCloud -Name 'DIRECT-PC-003' -State 'associated'
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'DIRECT-PC-003') 'Pre-association draft transferred to an associated record.'
$cloud=$script:WdlGuiCloudStatus
Assert-True (-not (Get-GuiAssignedNameAvailability).CanEnter) 'Missing associated eligibility evidence enabled edits.'
$cloud | Add-Member NoteProperty CanUpdateAssociatedName $false
foreach ($invalid in @($false,'true',1,$null)) {
    $cloud.CanUpdateAssociatedName=$invalid
    Assert-True (-not (Get-GuiAssignedNameAvailability).CanApply) 'Invalid associated eligibility evidence enabled Apply.'
}
$cloud.CanUpdateAssociatedName=$true
Assert-True ((Get-GuiAssignedNameAvailability).CanApply) 'An eligible device awaiting enrollment could not be renamed.'
$verifiedId=$cloud.AssociationId
foreach ($invalidId in @('invalid',[guid]::Empty.ToString())) {
    $cloud.AssociationId=$invalidId
    Assert-True (-not (Get-GuiAssignedNameAvailability).CanApply) 'Invalid associated identity enabled an update.'
}
$cloud.AssociationId=$verifiedId
$cloud.ManagedDeviceId='44444444-4444-4444-4444-444444444444'
$cloud.ManagedDeviceName='CURRENT-PC'
$cloud.EnrolledDateTime='2026-01-01T04:05:06Z'
$cloud.AssociationError='Lookup failed'
Assert-True (-not (Get-GuiAssignedNameAvailability).CanEnter) 'An unsuccessful lookup enabled associated edits.'
$cloud.AssociationError=$null
$cloud.TenantId=$tenantB
Assert-True (-not (Get-GuiAssignedNameAvailability).CanApply) 'Direct edit allowed in a different tenant.'
$cloud.TenantId=$tenantA
$availability=Get-GuiAssignedNameAvailability
Assert-True ($availability.CanEnter -and $availability.CanApply -and -not (Test-GuiAssignedNameChanged)) 'Associated edit must wait for a changed name.'
Assert-True ($availability.Description -like '*Assigned: DIRECT-PC-003*Enrolled: CURRENT-PC*Next enrollment only*') 'The current name and future assignment are unclear.'
Set-OperatorName 'DIRECT-PC-004'
Assert-True ((Test-GuiAssignedNameChanged) -and (Get-GuiRequestedDeviceName -ForNameUpdate) -ceq 'DIRECT-PC-004') 'An eligible associated change was rejected.'
$rejected=$false
try { $null=Get-GuiRequestedDeviceName } catch { $rejected=$true }
Assert-True $rejected 'An associated name draft reached a lifecycle operation.'
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'DIRECT-PC-004' -and (Get-GuiAssignedNameAvailability).CanApply) 'Refreshing an enrolled device erased or disabled its assignment draft.'
$cloud.SerialNumber='REPLACEMENT-SERIAL'
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'DIRECT-PC-003') 'An associated draft moved to another serial number.'
Write-Host 'PASS: Direct associated naming requires explicit eligibility and cannot carry a draft to another state, operation or device'

$backendMode=$true
$usesInteractiveUserAuthentication=$false
$script:NameTestTarget=$tenantA
Assert-True (-not (Get-GuiAssignedNameAvailability).CanApply) 'A backend with only pre-association support enabled an associated update.'
$backendCapabilities+='AssociatedDeviceName'
Assert-True ((Get-GuiAssignedNameAvailability).CanApply) 'An eligible associated record was disabled on the matching backend.'
Set-OperatorName 'BACKEND-PC-002'
$script:WdlGuiLocalAssociation.FirmwareState='2/4'
$availability=Get-GuiAssignedNameAvailability
Assert-True ($availability.CanEnter -and $availability.CanApply -and $availability.ApplyOnly) 'A local repair suggestion must not block a verified cloud assignment.'
$rejected=$false
try { $null=Get-GuiRequestedDeviceName } catch { $rejected=$true }
Assert-True $rejected 'An existing Apply name draft became a repair request.'
$script:WdlGuiCloudStatus=New-TestCloud -Present:$false -State 'NotAssociated' -Name '' -Known:$false
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq '' -and -not $script:WdlGuiNameDraftDirty) 'A disappeared record transferred its draft to a new registration.'
Write-Host 'PASS: Both Backend capabilities are required and stale repair does not consume an associated name edit'

Set-OperatorName 'FUTURE-PC-002'
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'FUTURE-PC-002') 'An unchanged absent lookup discarded the registration draft.'
$script:WdlGuiCloudStatus=New-TestCloud -State 'associated' -Name 'CLOUD-PC-001'
$script:WdlGuiCloudStatus | Add-Member NoteProperty CanUpdateAssociatedName $true
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -ceq 'CLOUD-PC-001' -and -not $script:WdlGuiNameDraftDirty -and
    -not (Test-GuiAssignedNameChanged)) 'An existing association inherited the name intended for a new registration.'
Write-Host 'PASS: discovering an associated device discards a pending new-registration name'

# Exercise the button text and capability gate with the actual GUI handlers.
foreach ($control in @('btnRefresh','btnSignIn','btnOnline','btnExport','btnAssign','btnAssociate',
    'btnCloudOffboard','btnLocalOffboard','btnFullOffboard','btnUpdateName','assignedNameDescription')) {
    Set-Variable -Name $control -Value @{}
}
$toolTip=[pscustomobject]@{}
$toolTip | Add-Member ScriptMethod SetToolTip { param($Control,$Message) }
Set-OperatorName ''
Set-GuiCapabilities
Assert-True ($btnUpdateName.Text -eq 'Clear name' -and -not $btnUpdateName.Enabled -and
    $assignedNameDescription.Text -like '*Update the Function App*') 'An older backend did not explain why Clear name was blocked.'
Set-OperatorName 'REPLACEMENT'
Set-GuiCapabilities
Assert-True ($btnUpdateName.Text -eq 'Apply name' -and $btnUpdateName.Enabled) 'An older backend lost the ability to replace names.'
$backendCapabilities+='ClearAssignedDeviceName'
Set-OperatorName ''
Set-GuiCapabilities
Assert-True ($btnUpdateName.Text -eq 'Clear name' -and $btnUpdateName.Enabled) 'Erasing a verified assignment should allow a confirmed clear.'
Set-OperatorName '   '
Set-GuiCapabilities
Assert-True (-not $btnUpdateName.Enabled -and $btnUpdateName.Text -eq 'Apply name') 'Whitespace enabled a name mutation.'
Set-OperatorName ''
$script:WdlGuiCloudStatus.AssignedDeviceName='REPLACED'
Assert-True (-not (Test-GuiAssignedNameChanged)) 'A stale blank edit targeted an unseen name.'
Sync-GuiAssignedNameInput
Set-GuiCapabilities
Assert-True ($assignedNameInput.Text -eq 'REPLACED' -and -not $btnUpdateName.Enabled) 'A remote replacement retained a pending deletion.'
Set-OperatorName ''
$script:WdlGuiCloudStatus.SerialNumber='DIFFERENT-SERIAL'
Assert-True (-not (Test-GuiAssignedNameChanged)) 'An edited blank field moved to a different device.'
$script:WdlGuiCloudStatus.SerialNumber='SYNTHETIC-SERIAL'
$script:WdlGuiCloudStatus=$null
Sync-GuiAssignedNameInput
$script:WdlGuiCloudStatus=New-TestCloud -Name 'REPLACED'
Sync-GuiAssignedNameInput
Assert-True ($assignedNameInput.Text -eq 'REPLACED' -and -not (Test-GuiAssignedNameChanged)) 'An unsuccessful lookup left a pending deletion.'
$backendMode=$false
$usesInteractiveUserAuthentication=$true
Set-OperatorName ''
Set-GuiCapabilities
Assert-True ($btnUpdateName.Enabled -and $btnUpdateName.Text -eq 'Clear name') 'Direct clear did not activate after an explicit edit.'
foreach ($case in 'Empty','Null','Unknown','Missing','WrongType','Whitespace') {
    $script:WdlGuiCloudStatus=New-TestCloud -Name ''
    switch ($case) {
        Null { $script:WdlGuiCloudStatus.AssignedDeviceName=$null }
        Unknown { $script:WdlGuiCloudStatus.AssignedDeviceNameKnown=$false }
        Missing { $script:WdlGuiCloudStatus.PSObject.Properties.Remove('AssignedDeviceName') }
        WrongType { $script:WdlGuiCloudStatus.AssignedDeviceNameKnown='true'; $script:WdlGuiCloudStatus.AssignedDeviceName='DO-NOT-CLEAR' }
        Whitespace { $script:WdlGuiCloudStatus.AssignedDeviceName='   ' }
    }
    Sync-GuiAssignedNameInput -DiscardDraft
    Set-OperatorName ''
    Set-GuiCapabilities
    Assert-True (-not $btnUpdateName.Enabled -and $btnUpdateName.Text -eq 'Apply name') "$case cloud assignment enabled Clear name."
}
Write-Host 'PASS: clear requires a deliberate empty edit of the same known name and backend support'
Write-Host 'PASS: assigned-name GUI prefill and Apply-name decision regression completed without cloud or firmware changes.'
