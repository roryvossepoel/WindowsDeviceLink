[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

function Assert-True {
    param(
        [Parameter(Mandatory)][bool]$Condition,
        [Parameter(Mandatory)][string]$Message
    )
    if (-not $Condition) { throw "FAIL: $Message" }
}

$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$functionRoot = Join-Path $root 'function-app'
$runPath = Join-Path $functionRoot 'Register-WindowsDeviceLink\run.ps1'
$functionJsonPath = Join-Path $functionRoot 'Register-WindowsDeviceLink\function.json'
$lookupRunPath = Join-Path $functionRoot 'Lookup-WindowsDeviceLink\run.ps1'
$lookupFunctionJsonPath = Join-Path $functionRoot 'Lookup-WindowsDeviceLink\function.json'
$reconcileRunPath = Join-Path $functionRoot 'Reconcile-WindowsDeviceLink\run.ps1'
$reconcileFunctionJsonPath = Join-Path $functionRoot 'Reconcile-WindowsDeviceLink\function.json'
$tenantCatalogRunPath = Join-Path $functionRoot 'Get-WindowsDeviceLinkTenants\run.ps1'
$tenantCatalogFunctionJsonPath = Join-Path $functionRoot 'Get-WindowsDeviceLinkTenants\function.json'
$offboardRunPath = Join-Path $functionRoot 'Offboard-WindowsDeviceLink\run.ps1'
$offboardFunctionJsonPath = Join-Path $functionRoot 'Offboard-WindowsDeviceLink\function.json'
$nameRunPath = Join-Path $functionRoot 'Set-WindowsDeviceLinkDeviceName\run.ps1'
$nameFunctionJsonPath = Join-Path $functionRoot 'Set-WindowsDeviceLinkDeviceName\function.json'
$associationOperationsPath = Join-Path $functionRoot 'shared\AssociationOperations.ps1'
$sharedBackendPath = Join-Path $functionRoot 'shared\BackendAuth.ps1'
$backendOffboardClientPath = Join-Path $root 'src\WindowsDeviceLink\Private\Invoke-WindowsDeviceLinkBackendOffboard.ps1'
$hostPath = Join-Path $functionRoot 'host.json'
$bicepPath = Join-Path $root 'infrastructure\function-app\main.bicep'
$armPath = Join-Path $root 'infrastructure\function-app\azuredeploy.json'

foreach ($path in @(
    $runPath,$functionJsonPath,
    $lookupRunPath,$lookupFunctionJsonPath,
    $reconcileRunPath,$reconcileFunctionJsonPath,
    $tenantCatalogRunPath,$tenantCatalogFunctionJsonPath,
    $offboardRunPath,$offboardFunctionJsonPath,
    $nameRunPath,$nameFunctionJsonPath,
    $associationOperationsPath,$sharedBackendPath,$backendOffboardClientPath,
    $hostPath,$bicepPath,$armPath
)) {
    Assert-True (Test-Path -LiteralPath $path -PathType Leaf) "Required Azure Function backend file is missing: $path"
}

foreach ($scriptPath in @($runPath,$lookupRunPath,$reconcileRunPath,$tenantCatalogRunPath,$offboardRunPath,$nameRunPath,$associationOperationsPath,$sharedBackendPath,$backendOffboardClientPath)) {
    $tokens = $null
    $errors = $null
    [void][Management.Automation.Language.Parser]::ParseFile($scriptPath,[ref]$tokens,[ref]$errors)
    Assert-True ($errors.Count -eq 0) ("PowerShell parse errors in '$scriptPath': " + (($errors | ForEach-Object Message) -join '; '))
}

# A clean ZIP deployment keeps reusable helpers under function-app/shared; it
# does not place copies beside each function's run.ps1.
foreach ($scriptPath in @($runPath,$lookupRunPath,$reconcileRunPath,$tenantCatalogRunPath,$offboardRunPath,$nameRunPath)) {
    $functionSource = Get-Content -LiteralPath $scriptPath -Raw
    Assert-True (
        $functionSource.Contains("Join-Path `$PSScriptRoot '..\shared\BackendAuth.ps1'")
    ) "$(Split-Path (Split-Path $scriptPath -Parent) -Leaf) must load BackendAuth.ps1 from function-app/shared."
}

foreach ($scriptPath in @($runPath,$reconcileRunPath,$offboardRunPath,$lookupRunPath,$nameRunPath)) {
    $functionSource = Get-Content -LiteralPath $scriptPath -Raw
    Assert-True (
        $functionSource.Contains("Join-Path `$PSScriptRoot '..\shared\AssociationOperations.ps1'")
    ) "$(Split-Path (Split-Path $scriptPath -Parent) -Leaf) must load AssociationOperations.ps1 from function-app/shared."
}

$functionJson = Get-Content -LiteralPath $functionJsonPath -Raw | ConvertFrom-Json
$trigger = @($functionJson.bindings | Where-Object type -eq 'httpTrigger')
Assert-True ($trigger.Count -eq 1) 'Preassociate Function must expose exactly one HTTP trigger.'
Assert-True ([string]$trigger[0].route -eq 'devicelink/preassociate') 'Unexpected preassociate Function route.'
Assert-True ([string]$trigger[0].authLevel -eq 'anonymous') 'Function uses custom X-WindowsDeviceLink-Key validation and must keep the declared authLevel consistent.'

$lookupFunctionJson = Get-Content -LiteralPath $lookupFunctionJsonPath -Raw | ConvertFrom-Json
$lookupTrigger = @($lookupFunctionJson.bindings | Where-Object type -eq 'httpTrigger')
Assert-True ($lookupTrigger.Count -eq 1) 'Lookup Function must expose exactly one HTTP trigger.'
Assert-True ([string]$lookupTrigger[0].route -eq 'devicelink/lookup') 'Unexpected lookup Function route.'
Assert-True ('get' -in @($lookupTrigger[0].methods)) 'Lookup Function must allow GET.'

$reconcileFunctionJson = Get-Content -LiteralPath $reconcileFunctionJsonPath -Raw | ConvertFrom-Json
$reconcileTrigger = @($reconcileFunctionJson.bindings | Where-Object type -eq 'httpTrigger')
Assert-True ($reconcileTrigger.Count -eq 1) 'Reconcile Function must expose exactly one HTTP trigger.'
Assert-True ([string]$reconcileTrigger[0].route -eq 'devicelink/reconcile') 'Unexpected reconcile Function route.'
Assert-True ('post' -in @($reconcileTrigger[0].methods)) 'Reconcile Function must allow POST.'
Assert-True ('delete' -notin @($reconcileTrigger[0].methods)) 'Reconcile Function must not expose DELETE.'

$tenantCatalogFunctionJson = Get-Content -LiteralPath $tenantCatalogFunctionJsonPath -Raw | ConvertFrom-Json
$tenantCatalogTrigger = @($tenantCatalogFunctionJson.bindings | Where-Object type -eq 'httpTrigger')
Assert-True ($tenantCatalogTrigger.Count -eq 1) 'Tenant catalog Function must expose exactly one HTTP trigger.'
Assert-True ([string]$tenantCatalogTrigger[0].route -eq 'devicelink/tenants') 'Unexpected tenant catalog Function route.'
Assert-True ('get' -in @($tenantCatalogTrigger[0].methods)) 'Tenant catalog Function must allow GET.'

$offboardFunctionJson = Get-Content -LiteralPath $offboardFunctionJsonPath -Raw | ConvertFrom-Json
$offboardTrigger = @($offboardFunctionJson.bindings | Where-Object type -eq 'httpTrigger')
Assert-True ($offboardTrigger.Count -eq 1) 'Offboarding Function must expose exactly one HTTP trigger.'
Assert-True ([string]$offboardTrigger[0].route -eq 'devicelink/offboard') 'Unexpected offboarding Function route.'
Assert-True ('post' -in @($offboardTrigger[0].methods)) 'Offboarding Function must allow POST.'
Assert-True ('delete' -notin @($offboardTrigger[0].methods)) 'Offboarding Function must not expose unauthenticated HTTP DELETE semantics.'
$nameFunctionJson = Get-Content -LiteralPath $nameFunctionJsonPath -Raw | ConvertFrom-Json
$nameTrigger = @($nameFunctionJson.bindings | Where-Object type -eq 'httpTrigger')
Assert-True ($nameTrigger.Count -eq 1 -and [string]$nameTrigger[0].route -eq 'devicelink/name') 'Assigned-name Function must expose exactly the name route.'
Assert-True (@($nameTrigger[0].methods).Count -eq 1 -and 'post' -in @($nameTrigger[0].methods)) 'Assigned-name Function must expose POST only.'
Assert-True ($nameTrigger[0].authLevel -eq 'anonymous') 'Assigned-name Function uses the same custom API-key authorization.'
$nameRun = Get-Content -LiteralPath $nameRunPath -Raw
foreach ($needle in @('X-WindowsDeviceLink-Key','X-WindowsDeviceLink-Schema','X-WindowsDeviceLink-RequestId','Test-WindowsDeviceLinkSharedSecret','DeviceLinkAssignedName','Get-WindowsDeviceLinkAllowedTenants','Assert-WindowsDeviceLinkBackendDeviceName','Set-WindowsDeviceLinkBackendAssignedName','nameUpdateResult')) {
    Assert-True ($nameRun.Contains($needle)) "Assigned-name Function is missing '$needle'."
}

$offboardRun = Get-Content -LiteralPath $offboardRunPath -Raw
foreach ($needle in @('DeviceLinkOffboard','Get-WindowsDeviceLinkAllowedTenants','Get-WindowsDeviceLinkTenantAssociation','Remove-WindowsDeviceLinkBackendAssociation','RemovalVerificationFailed','SourceStateMismatch')) {
    Assert-True ($offboardRun.IndexOf($needle,[StringComparison]::OrdinalIgnoreCase) -ge 0) "Offboarding Function is missing '$needle'."
}
$tenantCatalogRun = Get-Content -LiteralPath $tenantCatalogRunPath -Raw
foreach ($needle in @('X-WindowsDeviceLink-Key','Get-WindowsDeviceLinkAllowedTenants','Get-WindowsDeviceLinkTenantNames','Get-WindowsDeviceLinkBackendMetadata','apiVersion','minimumModuleVersion','capabilities','tenantCount','defaultTenantId')) {
    Assert-True ($tenantCatalogRun.IndexOf($needle,[StringComparison]::OrdinalIgnoreCase) -ge 0) "Tenant catalog Function is missing '$needle'."
}

$run = Get-Content -LiteralPath $runPath -Raw
$sharedBackendForPreassociate = Get-Content -LiteralPath $sharedBackendPath -Raw
$associationOperationsForPreassociate = Get-Content -LiteralPath $associationOperationsPath -Raw
$preassociateContract = $run + [Environment]::NewLine + $sharedBackendForPreassociate + [Environment]::NewLine + $associationOperationsForPreassociate

foreach ($needle in @(
    'X-WindowsDeviceLink-Key',
    'X-WindowsDeviceLink-Schema',
    'X-WindowsDeviceLink-RequestId',
    'WINDOWSDEVICELINK_CONFIGURATION_JSON',
    'authenticationProfiles',
    'https://graph.microsoft.com/.default',
    'importTenantAssociatedDevice',
    'FixedTimeEquals',
    'AssociationConflict'
)) {
    Assert-True ($preassociateContract.IndexOf($needle,[StringComparison]::OrdinalIgnoreCase) -ge 0) "Function preassociate/shared backend is missing expected contract text '$needle'."
}
Assert-True ($run.IndexOf('Write-Information $body',[StringComparison]::OrdinalIgnoreCase) -lt 0) 'Function must not log the request body.'
Assert-True ($run.IndexOf('Write-Host $body',[StringComparison]::OrdinalIgnoreCase) -lt 0) 'Function must not log the request body.'
Assert-True ($run.IndexOf('Write-Output $body',[StringComparison]::OrdinalIgnoreCase) -lt 0) 'Function must not log the request body.'

foreach ($needle in @(
    'BackendAuth.ps1',
    'AssociationOperations.ps1',
    'Get-WindowsDeviceLinkTenantAssociation',
    'New-WindowsDeviceLinkBackendAssociation',
    'VerificationFailed',
    'CreateUncertain'
)) {
    Assert-True ($run.IndexOf($needle,[StringComparison]::OrdinalIgnoreCase) -ge 0) "Preassociate Function is missing shared/verification contract text '$needle'."
}
Assert-True ($run.IndexOf('function Get-GraphToken',[StringComparison]::OrdinalIgnoreCase) -lt 0) 'Preassociate Function must not carry a private duplicate Graph-token implementation.'
Assert-True ($run.IndexOf('function Get-BackendCertificate',[StringComparison]::OrdinalIgnoreCase) -lt 0) 'Preassociate Function must use shared backend certificate/authentication helpers.'

$lookupRun = Get-Content -LiteralPath $lookupRunPath -Raw
$sharedBackend = Get-Content -LiteralPath $sharedBackendPath -Raw
$lookupContract = $lookupRun + [Environment]::NewLine + $sharedBackend
foreach ($needle in @(
    'serialNumber',
    'X-WindowsDeviceLink-Key',
    'WINDOWSDEVICELINK_CONFIGURATION_JSON',
    'credentialSetting',
    'tenantAssociatedDevices',
    'ServerFilter',
    'tenantErrors',
    'Get-WindowsDeviceLinkBackendGraphToken'
)) {
    Assert-True ($lookupContract.IndexOf($needle,[StringComparison]::OrdinalIgnoreCase) -ge 0) "Lookup Function/shared backend is missing expected contract text '$needle'."
}
Assert-True ($lookupRun.IndexOf('device.deviceLink',[StringComparison]::OrdinalIgnoreCase) -lt 0) 'Lookup Function must not retrieve or return DeviceLink payload data.'

foreach ($needle in @('assignedDeviceName','assignedDeviceNameKnown','managedDeviceName')) {
    Assert-True ($lookupRun.Contains($needle)) "Lookup Function is missing the separate name field '$needle'."
}
Assert-True ($sharedBackend.Contains("'AssignedDeviceName'")) 'Catalog must advertise optional AssignedDeviceName capability.'
foreach ($path in @($runPath,$reconcileRunPath)) {
    $source=Get-Content -LiteralPath $path -Raw
    Assert-True ($source.Contains('Assert-WindowsDeviceLinkBackendDeviceName') -and $source.Contains('Add-WindowsDeviceLinkBackendNameOutcome')) 'Each lifecycle receiver must validate and separately verify an optional name.'
}

$reconcileRun = Get-Content -LiteralPath $reconcileRunPath -Raw
$associationOperations = Get-Content -LiteralPath $associationOperationsPath -Raw
$reconcileContract = $reconcileRun + [Environment]::NewLine + $associationOperations
foreach ($needle in @(
    'DeviceLinkReconcile',
    'sourceTenantId',
    'targetTenantId',
    "decision = 'New'",
    "decision = 'Move'",
    "decision = 'Update'",
    'LookupIncomplete',
    'AmbiguousState',
    'SourceStateMismatch',
    'SourceTenantRequired',
    'SourceStateChanged',
    'SourceRemovalUncertain',
    'MoveIncomplete',
    'Remove-WindowsDeviceLinkBackendAssociation',
    'New-WindowsDeviceLinkBackendAssociation'
)) {
    Assert-True ($reconcileContract.IndexOf($needle,[StringComparison]::OrdinalIgnoreCase) -ge 0) "Reconcile Function/shared operations are missing expected contract text '$needle'."
}
Assert-True ($reconcileRun.IndexOf('Write-Information $deviceLink',[StringComparison]::OrdinalIgnoreCase) -lt 0) 'Reconcile Function must not log DeviceLink payload data.'
Assert-True ($reconcileRun.IndexOf('Write-Host $deviceLink',[StringComparison]::OrdinalIgnoreCase) -lt 0) 'Reconcile Function must not log DeviceLink payload data.'

$arm = Get-Content -LiteralPath $armPath -Raw | ConvertFrom-Json
Assert-True ($arm.parameters.webhookApiKey.type -eq 'secureString') 'ARM webhookApiKey must be secureString.'
Assert-True ($arm.parameters.graphCredential.type -eq 'secureString') 'ARM graphCredential must be secureString.'
Assert-True ($arm.parameters.graphCertificatePassword.type -eq 'secureString') 'ARM graphCertificatePassword must be secureString.'

foreach ($name in @('functionAppName','appServicePlanName','storageAccountName','keyVaultResourceName','applicationInsightsName')) {
    Assert-True ($arm.parameters.PSObject.Properties.Name -contains $name) "ARM template is missing optional explicit resource-name parameter '$name'."
    Assert-True ([string]$arm.parameters.$name.defaultValue -eq '') "ARM explicit resource-name parameter '$name' must default to empty so namePrefix fallback remains available."
}

$armText = Get-Content -LiteralPath $armPath -Raw
foreach ($needle in @(
    'Microsoft.KeyVault/vaults',
    'Microsoft.Web/sites/functions',
    'Microsoft.Insights/components',
    'WINDOWSDEVICELINK_API_KEY',
    'WINDOWSDEVICELINK_CONFIGURATION_JSON',
    'WINDOWSDEVICELINK_GRAPH_CREDENTIAL',
    'Lookup-WindowsDeviceLink',
    'devicelink/lookup',
    'Reconcile-WindowsDeviceLink',
    'devicelink/reconcile',
    'Get-WindowsDeviceLinkTenants',
    'devicelink/tenants',
    'Set-WindowsDeviceLinkDeviceName',
    'devicelink/name',
    '4633458b-17de-408a-b874-0445c86b69e6'
)) {
    Assert-True ($armText.IndexOf($needle,[StringComparison]::OrdinalIgnoreCase) -ge 0) "ARM template is missing expected resource/configuration '$needle'."
}

Assert-True ($armText.IndexOf('"methods": [\n            "delete"',[StringComparison]::OrdinalIgnoreCase) -lt 0) 'Function ARM template must not expose a standalone DELETE HTTP trigger.'

$bicep = Get-Content -LiteralPath $bicepPath -Raw
Assert-True ($bicep -match 'loadTextContent') 'Bicep deployment must source the committed Function receiver files.'
Assert-True ($bicep -match 'PowerShellVersion.*7\.4|powerShellVersion:\s*''7\.4''') 'Bicep deployment must target PowerShell 7.4.'
Assert-True ($bicep -match 'enableRbacAuthorization:\s*true') 'Key Vault must use Azure RBAC.'

foreach ($name in @('functionAppName','appServicePlanName','storageAccountName','keyVaultResourceName','applicationInsightsName')) {
    Assert-True ($bicep -match ("param\s+" + [regex]::Escape($name) + "\s+string\s*=\s*''")) "Bicep is missing optional explicit resource-name parameter '$name'."
}
Assert-True ($bicep -match 'empty\(functionAppName\).*generatedFunctionAppName') 'Function App naming must fall back to the generated prefix-based name.'
Assert-True ($bicep -match 'empty\(storageAccountName\).*generatedStorageName') 'Storage naming must fall back to the generated prefix-based name.'

Write-Host 'PASS: Azure Function backend, lookup/reconcile/name contracts, and deployment template satisfy static security/contract checks.'

