#Requires -Version 7.0
<#
.SYNOPSIS
  Deletes the bootcamp resource group, removes the participants' subscription Reader role and,
  optionally, the lab accounts.
.DESCRIPTION
  Participants hold Reader on the whole subscription (a Database Hub requirement). That role
  assignment lives outside the resource group, so deleting the resource group alone leaves it in place.
.EXAMPLE
  ./scripts/teardown.ps1 -ResourceGroup rg-dbai-bootcamp -RemoveParticipants -Count 40
#>
param(
    [Parameter(Mandatory)] [string] $ResourceGroup,
    [string] $ParticipantGroupName = 'DB AI Bootcamp Participants',
    [switch] $RemoveParticipants,
    [int] $Count = 40
)
$ErrorActionPreference = 'Stop'

$tags = az group show -n $ResourceGroup --query tags -o json | ConvertFrom-Json
if ($tags.purpose -ne 'db-ai-engineering-bootcamp') {
    throw "Refusing to delete '$ResourceGroup': it is not tagged purpose=db-ai-engineering-bootcamp."
}

$subscriptionScope = '/subscriptions/' + (az account show --query id -o tsv)
$groupId = az ad group list --display-name $ParticipantGroupName --query '[0].id' -o tsv
if ($groupId) {
    $assignmentIds = az role assignment list --assignee $groupId --role Reader --scope $subscriptionScope `
        --query "[?scope=='$subscriptionScope'].id" -o tsv
    foreach ($id in $assignmentIds) {
        az role assignment delete --ids $id -o none
        if ($LASTEXITCODE -ne 0) { throw "Could not remove role assignment $id." }
        Write-Host "Removed Reader on $subscriptionScope from '$ParticipantGroupName'."
    }
} else {
    Write-Warning "Group '$ParticipantGroupName' not found. Check $subscriptionScope for a leftover Reader assignment."
}

az group delete -n $ResourceGroup --yes --no-wait
Write-Host "Deletion of $ResourceGroup started."

if ($RemoveParticipants) {
    & (Join-Path $PSScriptRoot 'participants.ps1') -Count $Count -GroupName $ParticipantGroupName -Remove -RemoveGroup
}
