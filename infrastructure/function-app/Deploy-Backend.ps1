#requires -Version 7.4
<#
.SYNOPSIS
Bootstraps an empty resource group or publishes code to an existing WindowsDeviceLink test app.
.DESCRIPTION
Use a reviewed checkout. Provisioning is deliberately separate from subsequent ZIP updates.
Neither path changes Entra registrations, grants consent or performs device operations.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High', DefaultParameterSetName='Provision')]
param(
    [Parameter(Mandatory)][guid]$SubscriptionId,
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9._()-]{1,90}$')][string]$ResourceGroupName,

    [Parameter(Mandatory, ParameterSetName='Provision')][switch]$Provision,
    [Parameter(Mandatory, ParameterSetName='Provision')][string]$ConfigurationPath,
    [Parameter(Mandatory, ParameterSetName='Provision')][securestring]$ApiKey,
    [Parameter(Mandatory, ParameterSetName='Provision')][securestring]$GraphCredential,
    [Parameter(ParameterSetName='Provision')][securestring]$CertificatePassword,
    [Parameter(ParameterSetName='Provision')][string]$ParametersPath = (Join-Path $PSScriptRoot 'parameters.example.json'),

    [Parameter(Mandatory, ParameterSetName='Update')][switch]$UpdateCode,
    [Parameter(Mandatory, ParameterSetName='Update')][ValidatePattern('^[a-zA-Z0-9-]{2,60}$')][string]$FunctionAppName
)

$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '../..'
$initial = $PSCmdlet.ParameterSetName -eq 'Provision'
if (-not ($Provision -or $UpdateCode)) { throw 'Choose -Provision or -UpdateCode.' }
$context = Get-AzContext
if ($context.Subscription.Id -ne $SubscriptionId.ToString() -or $context.Environment.Name -ne 'AzureCloud') {
    throw 'Select the requested subscription in Azure public cloud before deploying.'
}
$target = "/subscriptions/$SubscriptionId/resourceGroups/$ResourceGroupName"
$action = 'Replace the Function App code with the ZIP from this checkout'
if ($initial) {
    $action = 'Create the WindowsDeviceLink resources, secrets and Function App code'
    # Never accept secrets, template overrides or additional arbitrary keys from disk.
    $names = (Get-Content -LiteralPath $ParametersPath -Raw | ConvertFrom-Json -AsHashtable).parameters
    if ($names -isnot [System.Collections.IDictionary]) { throw 'The names file requires a parameters object.' }
    $argsArm = @{}
    foreach ($name in $names.Keys) {
        if ($name -cnotin @('namePrefix','location','functionAppName','appServicePlanName','storageAccountName',
                'applicationInsightsName','keyVaultResourceName','workspaceName') -or $names[$name].value -isnot [string]) {
            throw 'The names file may contain only resource names, location and namePrefix.'
        }
        $argsArm[$name] = $names[$name].value
    }
    if ($argsArm.ContainsKey('namePrefix') -and $argsArm.namePrefix -notmatch '^[a-z][a-z0-9]{1,6}$') {
        throw 'Use a 2-7 character alphanumeric namePrefix beginning with a letter.'
    }
    if ($ApiKey.Length -lt 32 -or $GraphCredential.Length -eq 0) {
        throw 'Supply a random API key of at least 32 characters and a non-empty Graph credential.'
    }

    . (Join-Path $root 'function-app/shared/BackendAuth.ps1')
    $raw = Get-Content -LiteralPath $ConfigurationPath -Raw
    try { $catalog = ConvertFrom-WindowsDeviceLinkBackendConfiguration -Raw $raw }
    catch { throw 'The backend catalog is invalid. Check its schema, profiles and tenant mappings.' }
    $sharedProfile = @($catalog.AuthenticationProfiles.Values)[0]
    if ($catalog.AuthenticationProfiles.Count -ne 1 -or
        $sharedProfile.CredentialSetting -cne 'WINDOWSDEVICELINK_GRAPH_CREDENTIAL' -or
        ($sharedProfile.CertificatePasswordSetting -and $sharedProfile.CertificatePasswordSetting -cne 'WINDOWSDEVICELINK_GRAPH_CERTIFICATE_PASSWORD')) {
        throw 'Provisioning requires one shared authentication profile using the template setting names.'
    }
    if ($CertificatePassword) {
        if ($sharedProfile.Method -ne 'Certificate' -or -not $sharedProfile.CertificatePasswordSetting) {
            throw 'A PFX password requires a Certificate profile and certificatePasswordSetting.'
        }
        $argsArm.graphCertificatePassword = $CertificatePassword
    }
    $argsArm.graphCredentialType = $sharedProfile.Method
    $argsArm.graphCredential = $GraphCredential
    $argsArm.webhookApiKey = $ApiKey
    $argsArm.backendConfigurationJson = ConvertTo-SecureString $raw -AsPlainText -Force
    if (@(Get-AzResource -ResourceGroupName $ResourceGroupName -DefaultProfile $context).Count) {
        throw 'Provision requires an empty resource group. Use -UpdateCode for an existing deployment.'
    }
}
else { $target += "/providers/Microsoft.Web/sites/$FunctionAppName" }

if (-not $PSCmdlet.ShouldProcess($target, $action)) { return }
$staging = Join-Path ([IO.Path]::GetTempPath()) ('wdl-deployment-' + [guid]::NewGuid().ToString('N'))
try {
    # Check that all required Az modules are installed before creating billable resources.
    $null = Get-Command Get-AzResource, Invoke-AzRestMethod, Publish-AzWebApp -ErrorAction Stop
    $package = & (Join-Path $root 'tools/New-FunctionAppPackage.ps1') -OutputRoot $staging
    if ($initial) {
        $deployment = New-AzResourceGroupDeployment -ResourceGroupName $ResourceGroupName -Mode Incremental `
            -TemplateFile (Join-Path $PSScriptRoot 'azuredeploy.json') -TemplateParameterObject $argsArm `
            -DefaultProfile $context -Verbose:$false -Debug:$false
        $FunctionAppName = $deployment.Outputs['functionAppName'].Value
        if ($deployment.ProvisioningState -ne 'Succeeded' -or -not $FunctionAppName) {
            throw 'Provisioning did not return a successful deployment and Function App name. Inspect the resource group.'
        }
        Write-Host "Provisioned $FunctionAppName. Use -UpdateCode for subsequent ZIP publications."
        $target += "/providers/Microsoft.Web/sites/$FunctionAppName"
    }

    $app = Get-AzResource -ResourceId $target -ExpandProperties -DefaultProfile $context
    if ($app.ResourceId -ne $target -or -not $app.Tags -or $app.Tags['windowsdevicelink-deployment'] -ne 'zip-v1' -or
        $app.Kind -notmatch '(^|,)functionapp(,|$)' -or -not $app.Properties.defaultHostName) {
        throw 'The target is not a WindowsDeviceLink Function App created by this template.'
    }

    # Inspect reference status only. Do not list app settings or read Key Vault secret values.
    $refs = Invoke-AzRestMethod -Method GET -Path "$target/config/configreferences/appsettings?api-version=2024-11-01" `
        -DefaultProfile $context -Verbose:$false -Debug:$false
    if ($refs.StatusCode -ne 200) { throw 'Unable to verify Key Vault reference status.' }
    $references = ($refs.Content | ConvertFrom-Json).value
    $resolved = @($references | Where-Object { $_.properties.status -eq 'Resolved' } | ForEach-Object { ($_.id -split '/')[-1] })
    if ('WINDOWSDEVICELINK_API_KEY' -notin $resolved -or 'WINDOWSDEVICELINK_GRAPH_CREDENTIAL' -notin $resolved -or
        @($references | Where-Object { $_.properties.status -ne 'Resolved' }).Count) {
        throw 'Key Vault references are missing or pending. Verify RBAC and reference resolution, then retry with -UpdateCode.'
    }
    if ((Get-FileHash -LiteralPath $package.PackagePath -Algorithm SHA256).Hash -ne $package.Sha256) {
        throw 'The deployment ZIP changed after the build.'
    }
    $null = Publish-AzWebApp -ResourceGroupName $ResourceGroupName -Name $FunctionAppName -ArchivePath $package.PackagePath `
        -DefaultProfile $context -Force -Verbose:$false -Debug:$false
    [pscustomobject]@{
        FunctionAppName = $FunctionAppName
        BackendUri = "https://$($app.Properties.defaultHostName)/api/devicelink"
        PackageSha256 = $package.Sha256
    }
}
finally {
    if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
}
