function Get-WindowsDeviceLinkBackendStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateNotNull()][uri]$BackendUri,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BackendApiKey,
        [ValidateNotNullOrEmpty()][string]$WindowsManagementServicePath,
        [ValidateRange(5,600)][int]$TimeoutSeconds = 120,
        [scriptblock]$RequestScript
    )

    $localParameters = @{ TimeoutSeconds = $TimeoutSeconds }
    if ($PSBoundParameters.ContainsKey('WindowsManagementServicePath')) {
        $localParameters.WindowsManagementServicePath = $WindowsManagementServicePath
    }
    $local = Get-WindowsDeviceLinkStatus @localParameters

    $values = [ordered]@{}
    foreach ($property in $local.PSObject.Properties) {
        $values[$property.Name] = $property.Value
    }

    $values.CloudChecked = $true
    $values.AssociationPresent = $null
    $values.AssociationState = 'Unknown'
    $values.AssociationId = $null
    $values.TenantId = $null
    $values.ManagedDeviceId = $null
    $values.ManagedDeviceName = $null
    $values.AssignedDeviceName = $null
    $values.AssignedDeviceNameKnown = $false
    $values.CanUpdateAssociatedName = $false
    $values.PreassociationDateTime = $null
    $values.AssociationDateTime = $null
    $values.EnrolledDateTime = $null
    $values.LastContactedDateTime = $null
    $values.DevicePreparationPolicyId = $null
    $values.AssociationError = $null

    if ([string]::IsNullOrWhiteSpace([string]$local.SerialNumber)) {
        $values.AssociationError = 'The local serial number is unavailable, so the Function lookup could not be performed.'
    }
    else {
        try {
            $catalog = Invoke-WindowsDeviceLinkBackendTenantCatalog -BackendUri $BackendUri -BackendApiKey $BackendApiKey -TimeoutSeconds $TimeoutSeconds
            $lookupParameters = @{
                BackendUri = $BackendUri
                BackendApiKey = $BackendApiKey
                SerialNumber = [string]$local.SerialNumber
                TimeoutSeconds = $TimeoutSeconds
            }
            if ($PSBoundParameters.ContainsKey('RequestScript')) { $lookupParameters.RequestScript = $RequestScript }
            $lookup = Invoke-WindowsDeviceLinkBackendLookup @lookupParameters
            Assert-WindowsDeviceLinkBackendLookupResponse -Response $lookup -SerialNumber ([string]$local.SerialNumber) -Catalog $catalog

            $matches = @($lookup.matches)
            if ($matches.Count -eq 1) {
                $match = $matches[0]
                $values.AssociationPresent = $true
                $values.AssociationState = [string]$match.associationState
                $values.AssociationId = [string]$match.associationId
                $values.TenantId = [string]$match.tenantId
                $values.ManagedDeviceId = [string]$match.managedDeviceId
                if ($values.ManagedDeviceId -eq [guid]::Empty.ToString()) { $values.ManagedDeviceId=$null }
                $values.ManagedDeviceName = [string]$match.managedDeviceName
                $values.EnrolledDateTime = $match.enrolledDateTime
                $values.CanUpdateAssociatedName = 'AssignedDeviceName' -in @($catalog.capabilities) -and
                    'AssociatedDeviceName' -in @($catalog.capabilities) -and
                    $match.canUpdateAssociatedName -is [bool] -and $match.canUpdateAssociatedName -and
                    (Test-WindowsDeviceLinkNameTargetState -Record $match -ExpectedAssociationState associated)
                $values.AssignedDeviceNameKnown = $match.assignedDeviceNameKnown -is [bool] -and $match.assignedDeviceNameKnown -eq $true -and ($null -eq $match.assignedDeviceName -or $match.assignedDeviceName -is [string])
                if ($values.AssignedDeviceNameKnown) { $values.AssignedDeviceName = $match.assignedDeviceName }
                $values.PreassociationDateTime = $match.preassociationDateTime
            }
            else {
                $values.AssociationPresent = $false
                $values.AssociationState = 'NotAssociated'
            }
        }
        catch {
            $values.AssociationError = $_.Exception.Message
        }
    }

    $status = [pscustomobject]$values
    $status.PSObject.TypeNames.Insert(0,'Windows.DeviceLink.Status')
    $status
}

