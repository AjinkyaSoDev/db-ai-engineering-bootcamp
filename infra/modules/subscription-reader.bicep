// Reader on the whole subscription for the participant group.
// Database Hub documents Reader on each subscription that contains the monitored resources;
// resource-group Reader is not a documented configuration.
// https://learn.microsoft.com/fabric/database/hub/overview#prerequisites
// Deleting the lab resource group does NOT remove this assignment: scripts/teardown.ps1 does.
targetScope = 'subscription'

@description('Object ID of the participant security group.')
param principalId string

@allowed([
  'Group'
  'User'
  'ServicePrincipal'
])
param principalType string = 'Group'

var readerRoleId = 'acdd72a7-3385-48ef-bd42-f606fba81ae7'

resource reader 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(subscription().id, principalId, readerRoleId)
  properties: {
    principalId: principalId
    principalType: principalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', readerRoleId)
    description: 'DB AI bootcamp: Database Hub discovery and monitoring. Removed by scripts/teardown.ps1.'
  }
}

output roleAssignmentId string = reader.id
