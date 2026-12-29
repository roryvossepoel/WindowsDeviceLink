#requires -Version 7.4
# Exercise the real parameter handling, catalog parser and ZIP builder. Azure
# commands are local test doubles, even on a runner with Az already installed.
$ErrorActionPreference = 'Stop'
Import-Module Microsoft.PowerShell.Management, Microsoft.PowerShell.Utility, Microsoft.PowerShell.Security
$PSModuleAutoLoadingPreference = 'None'
$repo = Split-Path $PSScriptRoot
$deploy = Join-Path $repo 'infrastructure/function-app/Deploy-Backend.ps1'
$subscription = '11111111-2222-3333-4444-555555555555'
$azContext = @{ Subscription = @{ Id = $subscription }; Environment = @{ Name = 'AzureCloud' } }
$group = 'wdl-test'
$appName = 'wdl-unit-tests'
$site = "/subscriptions/$subscription/resourceGroups/$group/providers/Microsoft.Web/sites/$appName"
$hostname = "$appName-random.westeurope-01.azurewebsites.net"
$trace = [Collections.Generic.List[string]]::new()
$observed = @{}
$scenario = 'success'

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "FAIL: $Message" }
}

function Get-AzContext { $azContext }

function Get-AzResource {
    [CmdletBinding()]
    param($ResourceGroupName, $ResourceId, [switch]$ExpandProperties, $DefaultProfile)
    Assert-True ($DefaultProfile -eq $azContext) 'Wrong context for resource read.'
    if ($ResourceGroupName) {
        $trace.Add('check')
        Assert-True ($ResourceGroupName -eq $group) 'Wrong resource group.'
        if ($scenario -eq 'occupied') { @{ ResourceType = 'Microsoft.Storage/storageAccounts' } }
        return
    }
    $trace.Add('inspect')
    Assert-True ($ResourceId -eq $site -and $ExpandProperties) 'Wrong app target.'
    @{
        ResourceId = $site
        Kind = 'functionapp'
        Tags = if ($scenario -eq 'untagged') { @{} } else { @{ 'windowsdevicelink-deployment' = 'zip-v1' } }
        Properties = @{ defaultHostName = $hostname }
    }
}

function New-AzResourceGroupDeployment {
    [CmdletBinding()]
    param($ResourceGroupName, $Mode, $TemplateFile, $TemplateParameterObject, $DefaultProfile)
    $trace.Add('deploy')
    Assert-True ($DefaultProfile -eq $azContext -and $ResourceGroupName -eq $group -and $Mode -eq 'Incremental') 'Unexpected ARM target or mode.'
    Assert-True ((Resolve-Path $TemplateFile).Path -eq (Join-Path $repo 'infrastructure/function-app/azuredeploy.json')) 'Unexpected template.'
    $observed.Parameters = $TemplateParameterObject
    @{ ProvisioningState = 'Succeeded'; Outputs = @{ functionAppName = @{ Value = $appName } } }
}

function Invoke-AzRestMethod {
    [CmdletBinding()]
    param($Method, $Path, $DefaultProfile)
    $trace.Add('refs')
    Assert-True ($DefaultProfile -eq $azContext -and $Method -eq 'GET' -and
        $Path.StartsWith("$site/config/configreferences/appsettings?api-version=")) 'Only reference status may be read.'
    $refs = foreach ($setting in 'API_KEY','GRAPH_CREDENTIAL') {
        if ($scenario -eq 'missing' -and $setting -eq 'GRAPH_CREDENTIAL') { continue }
        $status = if ($scenario -eq 'pending' -and $setting -eq 'API_KEY') { 'AccessToKeyVaultDenied' } else { 'Resolved' }
        @{ id = "$site/config/configreferences/appsettings/WINDOWSDEVICELINK_$setting"; properties = @{ status = $status } }
    }
    @{ StatusCode = 200; Content = (@{ value = @($refs) } | ConvertTo-Json -Depth 5) }
}

function Publish-AzWebApp {
    [CmdletBinding()]
    param($ResourceGroupName, $Name, $ArchivePath, [switch]$Force, $DefaultProfile)
    $trace.Add('publish')
    Assert-True ($DefaultProfile -eq $azContext -and $ResourceGroupName -eq $group -and $Name -eq $appName) 'Unexpected ZIP target.'
    $expected = @('host.json','profile.ps1','requirements.psd1','shared/BackendAuth.ps1','shared/AssociationOperations.ps1')
    foreach ($trigger in Get-ChildItem (Join-Path $repo 'function-app') -Recurse -Filter function.json) {
        $expected += "$($trigger.Directory.Name)/function.json", "$($trigger.Directory.Name)/run.ps1"
    }
    $zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
    try {
        Assert-True ($zip.Entries.Count -eq 17 -and -not (Compare-Object $expected $zip.Entries.FullName -CaseSensitive)) 'Wrong ZIP root, helper layout or route set.'
    }
    finally { $zip.Dispose() }
    $observed.Archive = $ArchivePath
    $observed.Hash = (Get-FileHash $ArchivePath -Algorithm SHA256).Hash
}

function Assert-Blocked($Options, $Reason) {
    $trace.Clear()
    $failure = $null
    try { $null = & $deploy @Options }
    catch { $failure = $_.Exception.Message }
    Assert-True ($failure -match $Reason -and 'deploy' -notin $trace -and 'publish' -notin $trace) "Unsafe or unexpected failure for $Reason."
}

$certificateCatalog = Join-Path $repo 'examples/backend-configuration-shared-app.example.json'
$provision = @{
    SubscriptionId = $subscription; ResourceGroupName = $group; Provision = $true; Confirm = $false
    ConfigurationPath = $certificateCatalog
    ApiKey = ConvertTo-SecureString ('synthetic-' * 4) -AsPlainText -Force
    GraphCredential = ConvertTo-SecureString 'synthetic-credential' -AsPlainText -Force
    CertificatePassword = ConvertTo-SecureString 'synthetic-password' -AsPlainText -Force
}
$update = @{ SubscriptionId = $subscription; ResourceGroupName = $group; FunctionAppName = $appName; UpdateCode = $true; Confirm = $false }
$fixture = New-TemporaryFile
try {
    $client = Get-Content $certificateCatalog -Raw | ConvertFrom-Json -AsHashtable
    $profile = $client.authenticationProfiles['shared-multitenant-app']
    $profile.method = 'ClientSecret'
    $profile.Remove('certificatePasswordSetting')
    $client | ConvertTo-Json -Depth 8 | Set-Content $fixture.FullName
    $fallback = $provision.Clone()
    $fallback.ConfigurationPath = $fixture.FullName
    $fallback.Remove('CertificatePassword')

    foreach ($options in $provision, $fallback) {
        $trace.Clear()
        $result = & $deploy @options
        Assert-True (($trace -join ',') -eq 'check,deploy,inspect,refs,publish') 'Unexpected provisioning order.'
        $parameters = $observed.Parameters
        foreach ($field in 'webhookApiKey','graphCredential','backendConfigurationJson') {
            Assert-True ($parameters[$field] -is [securestring]) "Unprotected $field."
        }
        if ($options.CertificatePassword) {
            Assert-True ($parameters.graphCredentialType -eq 'Certificate' -and $parameters.graphCertificatePassword -is [securestring]) 'Wrong certificate parameters.'
        } else {
            Assert-True ($parameters.graphCredentialType -eq 'ClientSecret' -and -not $parameters.ContainsKey('graphCertificatePassword')) 'Wrong secret parameters.'
        }
        Assert-True ($result.BackendUri -eq "https://$hostname/api/devicelink" -and $result.PackageSha256 -eq $observed.Hash) 'Unexpected deployment outputs.'
        Assert-True (-not (Test-Path $observed.Archive)) 'Staging ZIP not cleaned up.'
    }

    $trace.Clear()
    foreach ($attempt in 1, 2) {
        $refresh = & $deploy @update
        Assert-True ($refresh.PackageSha256 -eq $result.PackageSha256) 'ZIP changed between updates.'
    }
    Assert-True (($trace -join ',') -eq 'inspect,refs,publish,inspect,refs,publish') 'Update did more than verify the target and publish code.'

    $trace.Clear()
    & $deploy @provision -WhatIf
    & $deploy @update -WhatIf
    Assert-True (($trace -join ',') -eq 'check') 'WhatIf must skip deployment and publishing.'
    $wrong = $update.Clone()
    $wrong.SubscriptionId = [guid]::NewGuid()
    Assert-Blocked $wrong 'subscription'
    $scenario = 'occupied'
    Assert-Blocked $provision 'empty resource group'
    $scenario = 'untagged'
    Assert-Blocked $update 'WindowsDeviceLink Function App'
    foreach ($scenario in 'pending','missing') { Assert-Blocked $update 'Key Vault references' }

    $scenario = 'success'
    Assert-Blocked ($fallback + @{ CertificatePassword = $provision.CertificatePassword }) 'PFX password'
    $invalid = $provision.Clone()
    $invalid.ConfigurationPath = Join-Path $repo 'examples/backend-configuration-tenant-apps.example.json'
    Assert-Blocked $invalid 'one shared authentication profile'
    $profile.credentialSetting = 'WINDOWSDEVICELINK_GRAPH_OTHER'
    $client | ConvertTo-Json -Depth 8 | Set-Content $fixture.FullName
    Assert-Blocked $fallback 'one shared authentication profile'
    $profile.method = 'unsupported'
    $client | ConvertTo-Json -Depth 8 | Set-Content $fixture.FullName
    Assert-Blocked $fallback 'catalog is invalid'
    $weak = $provision.Clone()
    $weak.ApiKey = ConvertTo-SecureString 'too-short' -AsPlainText -Force
    Assert-Blocked $weak 'at least 32'
    '{"parameters":{"webhookApiKey":{"value":"forbidden"}}}' | Set-Content $fixture.FullName
    Assert-Blocked ($provision + @{ ParametersPath = $fixture.FullName }) 'names file'
    Write-Host 'PASS: deployment wrapper verified both profiles, package layout, repeat code updates and preflight guards offline.'
}
finally { Remove-Item -LiteralPath $fixture.FullName -Force }
