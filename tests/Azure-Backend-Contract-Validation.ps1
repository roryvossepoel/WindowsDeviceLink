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
foreach ($name in 'webhookApiKey','graphCredential','graphCertificatePassword','backendConfigurationJson') {
    Assert-True ($arm.parameters.$name.type -eq 'secureString') "$name must be a secure parameter."
    Assert-True (-not $arm.parameters.$name.defaultValue) "$name must not have a nonempty default."
}
foreach ($name in 'functionAppName','appServicePlanName','storageAccountName','keyVaultResourceName','applicationInsightsName','workspaceName') {
    Assert-True ($arm.parameters.PSObject.Properties.Name -contains $name -and $arm.parameters.$name.defaultValue -eq '') "Missing optional name override '$name'."
}

function Get-SingleResource([string]$Type) {
    $items = @($arm.resources | Where-Object type -eq $Type)
    Assert-True ($items.Count -eq 1) "Expected exactly one $Type."
    $items[0]
}

$site = Get-SingleResource 'Microsoft.Web/sites'
$settings = Get-SingleResource 'Microsoft.Web/sites/config'
$values = $settings.properties
$vault = Get-SingleResource 'Microsoft.KeyVault/vaults'
$role = Get-SingleResource 'Microsoft.Authorization/roleAssignments'
$insights = Get-SingleResource 'Microsoft.Insights/components'
$storage = Get-SingleResource 'Microsoft.Storage/storageAccounts'
$plan = Get-SingleResource 'Microsoft.Web/serverfarms'
Assert-True ($site.identity.type -eq 'SystemAssigned' -and $site.properties.httpsOnly -eq $true) 'Missing app-managed identity or HTTPS enforcement.'
Assert-True ($site.properties.siteConfig.powerShellVersion -eq '7.6' -and $site.properties.siteConfig.netFrameworkVersion -eq 'v10.0') 'Unexpected Windows PowerShell worker stack.'
Assert-True ($values.FUNCTIONS_WORKER_RUNTIME_VERSION -eq '7.6' -and $values.FUNCTIONS_WORKER_RUNTIME -eq 'powershell' -and $values.FUNCTIONS_EXTENSION_VERSION -eq '~4') 'Inconsistent PowerShell runtime settings.'
Assert-True ($plan.sku.name -eq 'Y1' -and $values.WEBSITE_RUN_FROM_PACKAGE -eq '1') 'Windows Consumption must mount the full ZIP.'
Assert-True ($storage.properties.allowBlobPublicAccess -eq $false -and $values.AzureWebJobsStorage -match 'listKeys' -and $values.WEBSITE_CONTENTAZUREFILECONNECTIONSTRING -eq $values.AzureWebJobsStorage) 'Missing private host or content storage configuration.'
Assert-True ($insights.properties.WorkspaceResourceId -match 'OperationalInsights/workspaces' -and $values.APPLICATIONINSIGHTS_CONNECTION_STRING -match 'ConnectionString') 'Missing workspace-based Application Insights.'
Assert-True ($vault.properties.enableRbacAuthorization -eq $true -and $role.scope -match 'Microsoft.KeyVault/vaults' -and $role.properties.principalId -match 'identity.principalId' -and $role.properties.roleDefinitionId -match '4633458b-17de-408a-b874-0445c86b69e6') 'Require Key Vault Secrets User at vault scope for the Function identity.'
Assert-True (($settings.dependsOn -match 'Microsoft.Authorization/roleAssignments').Count -eq 1) 'Apply settings after the vault role assignment.'
Assert-True ($arm.variables.keyVaultPrefix -match '@Microsoft\.KeyVault\(VaultName=' -and $values.WINDOWSDEVICELINK_CONFIGURATION_JSON -match 'backendConfigurationJson') 'Missing Key Vault reference or tenant catalog.'
foreach ($key in 'WINDOWSDEVICELINK_API_KEY','WINDOWSDEVICELINK_GRAPH_CREDENTIAL','WINDOWSDEVICELINK_GRAPH_CERTIFICATE_PASSWORD') {
    Assert-True ($values.$key -match 'keyVaultPrefix') "Setting $key must reference the vault."
}
Assert-True (@($arm.resources | Where-Object type -eq 'Microsoft.Web/sites/functions').Count -eq 0) 'Inline functions would conflict with the shared ZIP layout.'
$routes = @{
    functionEndpoint='preassociate'; lookupEndpoint='lookup'; reconcileEndpoint='reconcile'
    tenantCatalogEndpoint='tenants'; offboardEndpoint='offboard'; assignedNameEndpoint='name'
}
foreach ($key in $routes.Keys) {
    $uri = $arm.outputs.$key.value
    Assert-True ($uri -match 'https://' -and $uri -match '\.defaultHostName' -and $uri.Contains("/api/devicelink/$($routes[$key])'")) "Incorrect output URL for $key."
}
foreach ($output in $arm.outputs.PSObject.Properties) {
    Assert-True ($output.Value.value -notmatch 'listKeys|parameters\(|secretUri|connectionstring') 'ARM output must not expose deployment inputs or secret material.'
}
foreach ($file in Get-ChildItem -LiteralPath $functionRoot -Recurse -Filter function.json) {
    $binding = (Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json).bindings | Where-Object type -eq 'httpTrigger'
    Assert-True ('delete' -notin $binding.methods) "Unexpected HTTP DELETE trigger in $($file.Directory.Name)."
}

Write-Host 'PASS: Azure Function backend, lookup/reconcile/name contracts and deployment settings validated.'
