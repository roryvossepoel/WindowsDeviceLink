[CmdletBinding()]
param([string]$ModulePath = (Join-Path $PSScriptRoot '..\src\WindowsDeviceLink\WindowsDeviceLink.psd1'))

$ErrorActionPreference = 'Stop'
function Assert-True([bool]$Condition,[string]$Message) { if (-not $Condition) { throw "FAIL: $Message" } }
Remove-Module WindowsDeviceLink -Force -ErrorAction SilentlyContinue
Import-Module (Resolve-Path $ModulePath) -Force
$module = Get-Module WindowsDeviceLink
$backendUri = [uri]'https://legacy.example.test/api/devicelink'
$tenantA = '11111111-1111-1111-1111-111111111111'
$tenantB = '22222222-2222-2222-2222-222222222222'
$associationId = '33333333-3333-3333-3333-333333333333'
$apiKey = 'SYNTHETIC-LEGACY-BACKEND-KEY'
$secureKey = ConvertTo-SecureString $apiKey -AsPlainText -Force

# Fixture shapes match the reference Function backend at v0.10.1-preview1:
# API 1.0, minimum module 0.10.0, four existing capabilities, no assigned-name
# capability/endpoint or assigned/enrolled name fields. Exercise real module
# catalog, lookup, webhook, reconcile, offboard and initialization code. Only
# HTTP and native firmware boundaries are replaced; no requests leave this test.
& $module {
    $script:LegacyFixture = [pscustomobject]@{
        CloudTenant=$null; CloudState='preassociated'; Resets=0; Completions=0
        Posts=0; Calls=(New-Object 'System.Collections.Generic.List[string]')
    }
    function script:Test-WindowsDeviceLinkSupport { [pscustomobject]@{Supported=$true;Environment='Windows';ActivationMode='RegisteredWinRT'} }
    function script:Invoke-RestMethod {
        [CmdletBinding()]
        param([string]$Method,[uri]$Uri,[hashtable]$Headers,$Body,$ContentType,$TimeoutSec)
        if ($Uri.Host -ne 'legacy.example.test' -or $Headers['X-WindowsDeviceLink-Key'] -cne 'SYNTHETIC-LEGACY-BACKEND-KEY') {
            throw 'Unexpected endpoint or missing legacy backend credential.'
        }
        $script:LegacyFixture.Calls.Add("$Method $($Uri.AbsolutePath)")
        switch ($Uri.AbsolutePath) {
            '/api/devicelink/tenants' {
                if ($Method -ine 'GET') { throw 'The tenant catalog must remain a GET.' }
                return [pscustomobject]@{
                    success=$true; requestId=[guid]::NewGuid().ToString()
                    apiVersion='1.0'; minimumModuleVersion='0.10.0'
                    capabilities=@('TenantCatalog','MultitenantLookup','Reconcile','Offboarding')
                    tenantCount=2; tenants=@(
                        [pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';name='Tenant A'},
                        [pscustomobject]@{tenantId='22222222-2222-2222-2222-222222222222';name='Tenant B'}
                    )
                }
            }
            '/api/devicelink/lookup' {
                if ($Method -ine 'GET' -or $Uri.Query -ne '?serialNumber=LEGACY-SERIAL') { throw 'The legacy lookup request changed.' }
                $matches = @()
                if ($script:LegacyFixture.CloudTenant) {
                    $matches = @([pscustomobject]@{
                        tenantId=$script:LegacyFixture.CloudTenant
                        tenantName=$(if ($script:LegacyFixture.CloudTenant -eq '11111111-1111-1111-1111-111111111111') {'Tenant A'} else {'Tenant B'})
                        associationId='33333333-3333-3333-3333-333333333333'
                        associationState=$script:LegacyFixture.CloudState; serialNumber='LEGACY-SERIAL'
                        manufacturer='Synthetic'; model='Fixture'; managedDeviceId=''
                        preassociationDateTime='2026-01-01T00:00:00Z'; deploymentProfileId=''
                    })
                }
                return [pscustomobject]@{
                    success=$true; requestId=[guid]::NewGuid().ToString(); serialNumber='LEGACY-SERIAL'
                    searchedTenantCount=2; successfulTenantCount=2; failedTenantCount=0
                    matchCount=$matches.Count; matches=$matches; tenantErrors=@(); tenants=@(
                        [pscustomobject]@{tenantId='11111111-1111-1111-1111-111111111111';tenantName='Tenant A';success=$true;lookupMode='ServerFilter';matchCount=$(if ($script:LegacyFixture.CloudTenant -eq '11111111-1111-1111-1111-111111111111') {$matches.Count} else {0})},
                        [pscustomobject]@{tenantId='22222222-2222-2222-2222-222222222222';tenantName='Tenant B';success=$true;lookupMode='ServerFilter';matchCount=$(if ($script:LegacyFixture.CloudTenant -eq '22222222-2222-2222-2222-222222222222') {$matches.Count} else {0})}
                    )
                }
            }
        }
        if ($Method -ine 'POST') { throw 'Unexpected legacy HTTP request.' }
        $request = $Body | ConvertFrom-Json -ErrorAction Stop
        if ($request.PSObject.Properties.Name -contains 'deviceName' -or $request.PSObject.Properties.Name -contains 'assignedDeviceName') {
            throw 'An unnamed operation added a naming field to the legacy payload.'
        }
        if ($request.schemaVersion -ne 1 -or $request.requestId -ne $Headers['X-WindowsDeviceLink-RequestId'] -or
            $Headers['X-WindowsDeviceLink-Schema'] -ne '1') { throw 'The existing schema/request correlation changed.' }
        $script:LegacyFixture.Posts++
        switch ($Uri.AbsolutePath) {
            '/api/devicelink/preassociate' {
                if ($request.requestType -ne 'DeviceLinkPreassociation' -or $request.device.serialNumber -ne 'LEGACY-SERIAL') { throw 'The existing webhook request changed.' }
                $script:LegacyFixture.CloudTenant=$request.tenantId
                $script:LegacyFixture.CloudState='preassociated'
                return [pscustomobject]@{
                    success=$true; requestId=$request.requestId; tenantId=$request.tenantId
                    associationId='33333333-3333-3333-3333-333333333333'; associationState='preassociated'
                    serialNumber='LEGACY-SERIAL'; manufacturer='Synthetic'; model='Fixture'
                    preassociationDateTime='2026-01-01T00:00:00Z'
                }
            }
            '/api/devicelink/reconcile' {
                if ($request.requestType -ne 'DeviceLinkReconcile' -or $request.device.serialNumber -ne 'LEGACY-SERIAL') { throw 'The existing reconcile request changed.' }
                $decision=if ($request.repairExistingAssociation) {'Repair'} elseif ($request.sourceTenantId) {'Move'} else {'New'}
                $sourceAssociationId=if ($script:LegacyFixture.CloudTenant) {'33333333-3333-3333-3333-333333333333'} else {$null}
                $script:LegacyFixture.CloudTenant=$request.targetTenantId
                $script:LegacyFixture.CloudState='preassociated'
                return [pscustomobject]@{
                    success=$true; requestId=$request.requestId; decision=$decision; changed=$true
                    sourceTenantId=$request.sourceTenantId; targetTenantId=$request.targetTenantId
                    sourceAssociationId=$sourceAssociationId
                    targetAssociationId='33333333-3333-3333-3333-333333333333'
                    associationState='preassociated'; serialNumber='LEGACY-SERIAL'
                }
            }
            '/api/devicelink/offboard' {
                if ($request.requestType -ne 'DeviceLinkOffboard' -or $request.serialNumber -ne 'LEGACY-SERIAL') { throw 'The existing offboard request changed.' }
                $removedState=$script:LegacyFixture.CloudState
                $script:LegacyFixture.CloudTenant=$null
                return [pscustomobject]@{
                    success=$true; requestId=$request.requestId; decision='Remove'; changed=$true
                    sourceTenantId=$request.sourceTenantId; associationId='33333333-3333-3333-3333-333333333333'
                    associationState=$removedState; serialNumber='LEGACY-SERIAL'
                }
            }
            default { throw 'The older backend has no assigned-name endpoint.' }
        }
    }
    function script:Get-WindowsDeviceLink {
        param($TimeoutSeconds,$WindowsManagementServicePath)
        [pscustomobject]@{
            PSTypeName='Windows.DeviceLink.Information'; SerialNumber='LEGACY-SERIAL'
            LinkId=$(if ($script:LegacyFixture.Resets) {'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'} else {'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'})
            DeviceLink='synthetic-device-link'; Manufacturer='Synthetic'; Model='Fixture'
        }
    }
    function script:Get-WindowsDeviceLinkStatus {
        param($TimeoutSeconds,$WindowsManagementServicePath)
        [pscustomobject]@{
            PSTypeName='Windows.DeviceLink.Status'; SerialNumber='LEGACY-SERIAL'
            Supported=$true; DeviceLinkPresent=$true; FirmwareChecked=$true
            FirmwareVariablesPresent=$(if ($script:LegacyFixture.Completions) {'4/4'} else {'2/4'})
            LinkId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
        }
    }
    function script:Get-WindowsDeviceLinkLocalAssociation {
        [pscustomobject]@{ConflictDetected=$false;FirmwareState='2/4';TenantId=$null}
    }
    function script:Reset-WindowsDeviceLinkFirmwareState {
        [CmdletBinding(SupportsShouldProcess)] param()
        $script:LegacyFixture.Resets++
        [pscustomobject]@{Success=$true}
    }
    function script:Complete-WindowsDeviceLinkAssociation {
        [CmdletBinding(SupportsShouldProcess)] param($TimeoutSeconds,$WindowsManagementServicePath)
        $script:LegacyFixture.Completions++
        $script:LegacyFixture.CloudState='associated'
        [pscustomobject]@{Result='AssociatedLocally';Changed=$true}
    }
    function script:Get-WindowsDeviceLinkDeviceCodeToken { throw 'Legacy backend compatibility must not switch to Direct authentication.' }
    function script:Invoke-MgGraphRequest { throw 'Legacy backend compatibility must not switch to Direct Graph requests.' }
}
function Reset-LegacyFixture([string]$CloudTenant,[string]$CloudState='preassociated') {
    & $module {
        param($Tenant,$State)
        $script:LegacyFixture.CloudTenant=$Tenant; $script:LegacyFixture.CloudState=$State
        $script:LegacyFixture.Resets=0; $script:LegacyFixture.Completions=0; $script:LegacyFixture.Posts=0
        $script:LegacyFixture.Calls.Clear()
    } $CloudTenant $CloudState
}
function Read-LegacyFixture { & $module { $script:LegacyFixture } }

$tenants = @(Get-WindowsDeviceLinkBackendTenant -BackendUri $backendUri -BackendApiKey $secureKey)
Assert-True ($tenants.Count -eq 2 -and $tenants[1].TenantId -eq $tenantB) 'The module rejected the existing authenticated tenant catalog.'
Assert-True ('AssignedDeviceName' -notin $tenants[0].Capabilities -and 'Offboarding' -in $tenants[0].Capabilities) 'The module invented capabilities for an older backend.'
Reset-LegacyFixture $tenantB
$status = & $module { param($Uri,$Key) Get-WindowsDeviceLinkBackendStatus -BackendUri $Uri -BackendApiKey $Key } $backendUri $apiKey
Assert-True ($status.AssociationPresent -and $status.AssociationState -eq 'preassociated' -and -not $status.AssociationError) 'An old lookup response without name fields must remain readable.'
Assert-True (-not $status.AssignedDeviceNameKnown -and $null -eq $status.AssignedDeviceName -and -not $status.ManagedDeviceName) 'Missing legacy name fields must stay unknown.'
Write-Host 'PASS: new module loads the legacy API 1.0 catalog and lookup without naming support'

$device = & $module { Get-WindowsDeviceLink }
Reset-LegacyFixture ''
$registered = Register-WindowsDeviceLink -InputObject $device -Method Webhook -WebhookUri "$($backendUri.AbsoluteUri)/preassociate" -WebhookApiKey $apiKey -TenantId $tenantB -Confirm:$false
Assert-True ($registered.Response.success -and (Read-LegacyFixture).Posts -eq 1) 'Unnamed registration must accept the old pre-association response.'
Write-Host 'PASS: unnamed Webhook registration preserves the legacy request and response'

foreach ($scenario in @('New','None','Move','Repair')) {
    $source=if ($scenario -eq 'Move') {$tenantA} elseif ($scenario -in @('None','Repair')) {$tenantB} else {''}
    Reset-LegacyFixture $source $(if ($scenario -eq 'Repair') {'associated'} else {'preassociated'})
    $result=Set-WindowsDeviceLinkTenant -BackendUri $backendUri -BackendApiKey $secureKey -TargetTenantName 'Tenant B' -RepairExistingAssociation:($scenario -eq 'Repair') -Confirm:$false
    $state=Read-LegacyFixture
    Assert-True ($result.Success -and $result.Decision -eq $scenario -and $result.TargetTenantId -eq $tenantB) "Unnamed $scenario failed against the legacy backend."
    Assert-True ($state.Posts -eq $(if ($scenario -eq 'None') {0} else {1})) "Unnamed $scenario changed the number of legacy mutations."
    Assert-True ($state.Resets -eq $(if ($scenario -in @('New','Move')) {1} else {0})) "Unnamed $scenario changed the local identity renewal boundary."
}
Write-Host 'PASS: unnamed New, no-op, Move and Repair preserve the legacy reconcile contract'

Reset-LegacyFixture ''
$initialized=Initialize-WindowsDeviceLink -BackendUri $backendUri -BackendApiKey $apiKey -TargetTenantId $tenantB -Associate -Confirm:$false
$state=Read-LegacyFixture
Assert-True ($initialized.AfterState -eq 'Associated' -and $state.Posts -eq 1 -and $state.Completions -eq 1) 'Unnamed initialization must register and complete against the old backend without a name result.'
$offboarded=& $module { param($Uri,$Key,$Tenant) Invoke-WindowsDeviceLinkBackendOffboard -BackendUri $Uri -BackendApiKey $Key -SerialNumber 'LEGACY-SERIAL' -SourceTenantId $Tenant } $backendUri $apiKey $tenantB
Assert-True ($offboarded.success -and $offboarded.decision -eq 'Remove' -and -not (Read-LegacyFixture).CloudTenant) 'Existing offboarding must remain usable against the old backend.'
Write-Host 'PASS: unnamed initialization/completion and offboarding remain supported'

foreach ($operation in @('NameOnly','TenantAssignment','Initialization','Webhook')) {
    Reset-LegacyFixture $tenantA
    $blocked=$false; $message=''
    try {
        switch ($operation) {
            'NameOnly' { $null=Set-WindowsDeviceLinkDeviceName -BackendUri $backendUri -BackendApiKey $secureKey -TargetTenantId $tenantB -AssociationId $associationId -SerialNumber 'LEGACY-SERIAL' -DeviceName 'DEVICE-NEW' -Confirm:$false }
            'TenantAssignment' { $null=Set-WindowsDeviceLinkTenant -BackendUri $backendUri -BackendApiKey $secureKey -TargetTenantId $tenantB -DeviceName 'DEVICE-NEW' -Confirm:$false }
            'Initialization' { $null=Initialize-WindowsDeviceLink -BackendUri $backendUri -BackendApiKey $apiKey -TargetTenantId $tenantB -DeviceName 'DEVICE-NEW' -Associate -Confirm:$false }
            'Webhook' { $null=Register-WindowsDeviceLink -InputObject $device -Method Webhook -WebhookUri "$($backendUri.AbsoluteUri)/preassociate" -WebhookApiKey $apiKey -TenantId $tenantB -DeviceName 'DEVICE-NEW' -Confirm:$false }
        }
    } catch { $blocked=$true; $message=$_.Exception.Message }
    $state=Read-LegacyFixture
    Assert-True ($blocked -and $message -like '*does not advertise AssignedDeviceName support*') "$operation must explain that only naming needs a newer backend."
    Assert-True ($state.Posts -eq 0 -and $state.Resets -eq 0 -and $state.Completions -eq 0) "$operation changed state before detecting unsupported naming."
    Assert-True (-not $message.Contains($apiKey)) "$operation exposed the backend credential."
}
Write-Host 'PASS: explicit names fail before any mutation on every legacy backend route'
Write-Host 'Legacy backend compatibility validation passed. No network or firmware changes were performed.'
