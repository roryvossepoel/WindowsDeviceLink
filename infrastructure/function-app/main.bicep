// Bootstrap only. Deploy-Backend.ps1 checks the target before provisioning.
// Updates publish the complete Function ZIP without replaying this template.
@description('Short prefix used for generated Azure resource names.')
@minLength(2)
@maxLength(7)
param namePrefix string = 'wdl'

@description('Azure region for all resources.')
param location string = resourceGroup().location

@description('Optional explicit Function App name. When empty, a name is generated from namePrefix.')
param functionAppName string = ''

@description('Optional explicit App Service Plan name. When empty, a name is generated from namePrefix.')
param appServicePlanName string = ''

@description('Optional explicit Storage Account name. When empty, a name is generated from namePrefix.')
param storageAccountName string = ''

@description('Optional explicit Key Vault name. When empty, a name is generated from namePrefix.')
param keyVaultResourceName string = ''

@description('Optional explicit Application Insights name. When empty, a name is generated from namePrefix.')
param applicationInsightsName string = ''

@description('Optional explicit Log Analytics workspace name.')
param workspaceName string = ''

@description('Backend configuration JSON containing tenants and authentication profiles. Credential values are referenced by app-setting name and are never included in this JSON.')
@minLength(2)
@secure()
param backendConfigurationJson string

@description('Credential type used by the Function App for Microsoft Graph app-only authentication.')
@allowed([
  'Certificate'
  'ClientSecret'
])
param graphCredentialType string = 'Certificate'

@secure()
@description('Certificate: base64-encoded PFX. ClientSecret: application client secret. Stored in Key Vault.')
@minLength(1)
param graphCredential string

@secure()
@description('PFX password when graphCredentialType is Certificate. Leave empty for an unprotected PFX.')
param graphCertificatePassword string = ''

@secure()
@description('Shared webhook API key expected in X-WindowsDeviceLink-Key. Stored in Key Vault.')
@minLength(32)
param webhookApiKey string

var suffix = uniqueString(resourceGroup().id)
var generatedStorageName = take(toLower(replace('${namePrefix}${suffix}', '-', '')), 24)
var generatedFunctionAppName = take('${namePrefix}-func-${suffix}', 60)
var generatedPlanName = take('${namePrefix}-plan-${suffix}', 40)
var generatedAppInsightsName = take('${namePrefix}-appi-${suffix}', 260)
var generatedWorkspaceName = '${namePrefix}-logs-${suffix}'
var generatedKeyVaultName = take(toLower(replace('${namePrefix}-kv-${suffix}', '_', '-')), 24)

var effectiveStorageName = empty(storageAccountName) ? generatedStorageName : storageAccountName
var effectiveFunctionAppName = empty(functionAppName) ? generatedFunctionAppName : functionAppName
var effectivePlanName = empty(appServicePlanName) ? generatedPlanName : appServicePlanName
var effectiveAppInsightsName = empty(applicationInsightsName) ? generatedAppInsightsName : applicationInsightsName
var effectiveWorkspaceName = empty(workspaceName) ? generatedWorkspaceName : workspaceName
var effectiveKeyVaultName = empty(keyVaultResourceName) ? generatedKeyVaultName : keyVaultResourceName

var hasPassword = graphCredentialType == 'Certificate' && !empty(graphCertificatePassword)
var apiKeySecretName = 'windowsdevicelink-api-key'
var graphCredentialSecretName = graphCredentialType == 'Certificate'
  ? 'windowsdevicelink-graph-certificate-pfx'
  : 'windowsdevicelink-graph-client-secret'
var graphCertificatePasswordSecretName = 'windowsdevicelink-graph-certificate-password'

resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: effectiveStorageName
  location: location
  sku: {
    name: 'Standard_LRS'
  }
  kind: 'StorageV2'
  properties: {
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    allowBlobPublicAccess: false
    allowSharedKeyAccess: true
  }
}

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: effectiveWorkspaceName
  location: location
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: effectiveAppInsightsName
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: workspace.id
  }
}

resource plan 'Microsoft.Web/serverfarms@2024-04-01' = {
  name: effectivePlanName
  location: location
  sku: {
    name: 'Y1'
    tier: 'Dynamic'
  }
  properties: {
    reserved: false
  }
}

resource keyVault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: effectiveKeyVaultName
  location: location
  properties: {
    tenantId: subscription().tenantId
    sku: {
      family: 'A'
      name: 'standard'
    }
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 7
    publicNetworkAccess: 'Enabled'
  }
}

resource apiKeySecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: keyVault
  name: apiKeySecretName
  properties: {
    value: webhookApiKey
  }
}

resource graphCredentialSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: keyVault
  name: graphCredentialSecretName
  properties: {
    value: graphCredential
  }
}

resource graphCertificatePasswordSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = if (hasPassword) {
  parent: keyVault
  name: graphCertificatePasswordSecretName
  properties: {
    value: graphCertificatePassword
  }
}

var storageConnectionString = 'DefaultEndpointsProtocol=https;AccountName=${storage.name};EndpointSuffix=${environment().suffixes.storage};AccountKey=${storage.listKeys().keys[0].value}'

// The vault is dedicated to this app. Versionless references follow vault rotations.
var keyVaultPrefix = '@Microsoft.KeyVault(VaultName=${keyVault.name};SecretName='

resource functionApp 'Microsoft.Web/sites@2024-04-01' = {
  name: effectiveFunctionAppName
  location: location
  kind: 'functionapp'
  tags: {
    'windowsdevicelink-deployment': 'zip-v1'
  }
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    serverFarmId: plan.id
    httpsOnly: true
    siteConfig: {
      powerShellVersion: '7.6'
      netFrameworkVersion: 'v10.0'
      use32BitWorkerProcess: false
      scmMinTlsVersion: '1.2'
      minTlsVersion: '1.2'
      ftpsState: 'Disabled'
    }
  }
}

resource keyVaultSecretsUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(keyVault.id, functionApp.id, 'Key Vault Secrets User')
  scope: keyVault
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4633458b-17de-408a-b874-0445c86b69e6')
    principalId: functionApp.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

// Configure the complete initial settings collection once, after assigning vault access.
// Windows Consumption generates a unique WEBSITE_CONTENTSHARE on initial setup.
resource settings 'Microsoft.Web/sites/config@2024-04-01' = {
  parent: functionApp
  name: 'appsettings'
  properties: {
    FUNCTIONS_EXTENSION_VERSION: '~4'
    FUNCTIONS_WORKER_RUNTIME: 'powershell'
    FUNCTIONS_WORKER_RUNTIME_VERSION: '7.6'
    WEBSITE_RUN_FROM_PACKAGE: '1'
    AzureWebJobsStorage: storageConnectionString
    WEBSITE_CONTENTAZUREFILECONNECTIONSTRING: storageConnectionString
    APPLICATIONINSIGHTS_CONNECTION_STRING: appInsights.properties.ConnectionString
    WINDOWSDEVICELINK_CONFIGURATION_JSON: backendConfigurationJson
    WINDOWSDEVICELINK_API_KEY: '${keyVaultPrefix}${apiKeySecretName})'
    WINDOWSDEVICELINK_GRAPH_CREDENTIAL: '${keyVaultPrefix}${graphCredentialSecretName})'
    WINDOWSDEVICELINK_GRAPH_CERTIFICATE_PASSWORD: hasPassword ? '${keyVaultPrefix}${graphCertificatePasswordSecretName})' : ''
  }
  dependsOn: [
    keyVaultSecretsUser
    apiKeySecret
    graphCredentialSecret
    graphCertificatePasswordSecret
  ]
}

output backendUri string = 'https://${functionApp.properties.defaultHostName}/api/devicelink'
output functionAppName string = functionApp.name
output functionEndpoint string = 'https://${functionApp.properties.defaultHostName}/api/devicelink/preassociate'
output lookupEndpoint string = 'https://${functionApp.properties.defaultHostName}/api/devicelink/lookup'
output reconcileEndpoint string = 'https://${functionApp.properties.defaultHostName}/api/devicelink/reconcile'
output tenantCatalogEndpoint string = 'https://${functionApp.properties.defaultHostName}/api/devicelink/tenants'
output offboardEndpoint string = 'https://${functionApp.properties.defaultHostName}/api/devicelink/offboard'
output assignedNameEndpoint string = 'https://${functionApp.properties.defaultHostName}/api/devicelink/name'
output keyVaultName string = keyVault.name
output applicationInsightsName string = appInsights.name
