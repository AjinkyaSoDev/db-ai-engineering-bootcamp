#Requires -Version 7.0
<#
.SYNOPSIS
  Deploys (or updates) the shared bootcamp environment into one resource group.

.DESCRIPTION
  Creates Azure SQL Database (serverless, auto-pause), Azure Database for PostgreSQL flexible
  server and Azure Cosmos DB for NoSQL with Microsoft Entra-only data access. The signed-in
  Azure CLI user becomes the facilitator/admin. Safe to re-run, for example to change the
  allowed IP ranges.

  With -ParticipantGroupName (or -ParticipantGroupObjectId) the group also gets Cosmos DB Data
  Reader and Reader on the whole subscription, which Database Hub requires. That needs Owner or
  User Access Administrator on the subscription; scripts/teardown.ps1 removes it again.

  Writes two gitignored files:
    .env.lab          facilitator connection settings used by every script
    .env.participant  host names to share with participants (no secrets)

.EXAMPLE
  ./scripts/deploy.ps1 -ResourceGroup rg-dbai-bootcamp -ParticipantGroupName 'DB AI Bootcamp Participants' `
      -AllowedIpRanges 203.0.113.0/24 -ExpiresOn 2027-01-31
#>
param(
    [Parameter(Mandatory)] [string] $ResourceGroup,
    [string] $Location = 'westeurope',
    [string] $SqlLocation = '',
    [string] $PostgresLocation = '',
    [string] $CosmosLocation = '',
    [string] $Prefix = 'dbai',
    [string[]] $AllowedIpRanges = @(),
    [string] $ParticipantGroupName = '',
    [string] $ParticipantGroupObjectId = '',
    [ValidateSet(2, 4)] [int] $SqlVCores = 2,
    [switch] $SqlProvisioned,
    [ValidateSet('Auto', 'On', 'Off')] [string] $CosmosFreeTier = 'Auto',
    [string] $ExpiresOn = (Get-Date).AddDays(14).ToString('yyyy-MM-dd'),
    [switch] $WhatIf
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

$me = az ad signed-in-user show --query '{id:id, upn:userPrincipalName}' -o json | ConvertFrom-Json
if (-not $me.id) { throw 'Could not read the signed-in user from Microsoft Graph (see the error above). Run "az login" again.' }

if ($ParticipantGroupName -and -not $ParticipantGroupObjectId) {
    $ParticipantGroupObjectId = az ad group list --display-name $ParticipantGroupName --query '[0].id' -o tsv
    if (-not $ParticipantGroupObjectId) { throw "Group '$ParticipantGroupName' not found. Run scripts/participants.ps1 first." }
} elseif ($ParticipantGroupObjectId -and -not $ParticipantGroupName) {
    $ParticipantGroupName = az ad group show --group $ParticipantGroupObjectId --query displayName -o tsv
}
if (-not $ParticipantGroupObjectId) {
    Write-Warning 'No participant group supplied: participants will get no Azure access. Re-run with -ParticipantGroupName later.'
}

if ($AllowedIpRanges.Count -eq 0) {
    $myIp = (Invoke-RestMethod -Uri 'https://api.ipify.org?format=json' -TimeoutSec 15).ip
    Write-Host "No IP ranges supplied; allowing only this machine: $myIp"
    $AllowedIpRanges = @($myIp)
}

$tags = @{ purpose = 'db-ai-engineering-bootcamp'; owner = $me.upn; expiresOn = $ExpiresOn }
if ($WhatIf) {
    if ((az group exists --name $ResourceGroup) -ne 'true') { throw "-WhatIf needs an existing resource group; '$ResourceGroup' does not exist yet." }
} else {
    az group create --name $ResourceGroup --location $Location --tags purpose=db-ai-engineering-bootcamp "owner=$($me.upn)" "expiresOn=$ExpiresOn" -o none
    if ($LASTEXITCODE -ne 0) { throw "Could not create resource group '$ResourceGroup'." }
}

# The free tier can only be chosen when the account is created and only one account per subscription may use it.
$freeTier = switch ($CosmosFreeTier) {
    'On' { $true }
    'Off' { $false }
    default {
        $existing = az cosmosdb list -g $ResourceGroup --query "[?tags.workload=='db-ai-engineering-bootcamp'] | [0].enableFreeTier" -o tsv
        if ($existing) { $existing -eq 'true' }
        else { [int](az cosmosdb list --query 'length([?enableFreeTier])' -o tsv) -eq 0 }
    }
}
Write-Host "Cosmos DB free tier: $freeTier"

# A parameters file avoids fragile JSON quoting on the Windows command line.
$paramFile = Join-Path ([IO.Path]::GetTempPath()) "bootcamp-params-$([guid]::NewGuid()).json"
@{
    '$schema'      = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
    contentVersion = '1.0.0.0'
    parameters     = @{
        location                 = @{ value = $Location }
        sqlLocation              = @{ value = $(if ($SqlLocation) { $SqlLocation } else { $Location }) }
        postgresLocation         = @{ value = $(if ($PostgresLocation) { $PostgresLocation } else { $Location }) }
        cosmosLocation           = @{ value = $(if ($CosmosLocation) { $CosmosLocation } else { $Location }) }
        prefix                   = @{ value = $Prefix }
        adminObjectId            = @{ value = $me.id }
        adminPrincipalName       = @{ value = $me.upn }
        participantGroupObjectId = @{ value = $ParticipantGroupObjectId }
        allowedIpRanges          = @{ value = @($AllowedIpRanges) }
        sqlServerless            = @{ value = (-not $SqlProvisioned) }
        sqlVCores                = @{ value = $SqlVCores }
        cosmosFreeTier           = @{ value = $freeTier }
        tags                     = @{ value = $tags }
    }
} | ConvertTo-Json -Depth 6 | Set-Content -Path $paramFile -Encoding utf8

$params = @(
    '--resource-group', $ResourceGroup,
    '--template-file', (Join-Path $repoRoot 'infra/main.bicep'),
    '--parameters', "@$paramFile"
)

try {
    if ($WhatIf) {
        az deployment group what-if @params
        return
    }
    $deployment = az deployment group create @params --name "bootcamp-$(Get-Date -Format yyyyMMddHHmm)" --query properties.outputs -o json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or -not $deployment) { throw 'Deployment failed; see the Azure CLI error above.' }
}
finally {
    Remove-Item $paramFile -ErrorAction SilentlyContinue
}

$common = @"
TENANT_ID=$($deployment.tenantId.value)
SQL_SERVER=$($deployment.sqlServerFqdn.value)
SQL_DATABASE=$($deployment.sqlDatabaseName.value)
PG_HOST=$($deployment.postgresServerFqdn.value)
PG_DATABASE=checkout
COSMOS_ENDPOINT=$($deployment.cosmosEndpoint.value)
COSMOS_DATABASE=checkout
"@

@"
RESOURCE_GROUP=$ResourceGroup
SQL_SERVER_NAME=$($deployment.sqlServerName.value)
PG_SERVER_NAME=$($deployment.postgresServerName.value)
COSMOS_ACCOUNT=$($deployment.cosmosAccountName.value)
PARTICIPANT_GROUP_ID=$ParticipantGroupObjectId
PARTICIPANT_GROUP_NAME=$ParticipantGroupName
PG_USER=$($me.upn)
$common
"@ | Set-Content -Path (Join-Path $repoRoot '.env.lab') -Encoding utf8

@"
# Save this file as .env.lab in your clone of the lab repository and set PG_USER to your lab account.
PG_USER=<your lab account, e.g. dbai-user07@contoso.onmicrosoft.com>
$common
"@ | Set-Content -Path (Join-Path $repoRoot '.env.participant') -Encoding utf8

Write-Host "Deployment complete. Facilitator settings: .env.lab. Share .env.participant with participants."
Get-Content (Join-Path $repoRoot '.env.lab')
