// Azure-level access for the participant group. Database permissions (SQL and PostgreSQL roles)
// are granted separately by the facilitator scripts in sql/facilitator and postgresql/facilitator.
// Can be deployed on its own once the group exists:
//   az deployment group create -g <rg> --template-file infra/modules/participant-access.bicep \
//     --parameters participantGroupObjectId=<object-id> cosmosAccountName=<account>
targetScope = 'resourceGroup'

@description('Object ID of the Entra security group that contains participants.')
param participantGroupObjectId string

@description('Name of the lab Azure Cosmos DB account in this resource group.')
param cosmosAccountName string

resource cosmos 'Microsoft.DocumentDB/databaseAccounts@2024-11-15' existing = {
  name: cosmosAccountName
}

// Built-in Cosmos DB Data Reader: read items and run queries, no writes.
var cosmosDataReader = '00000000-0000-0000-0000-000000000001'

resource cosmosParticipantRole 'Microsoft.DocumentDB/databaseAccounts/sqlRoleAssignments@2024-11-15' = {
  parent: cosmos
  name: guid(cosmos.id, participantGroupObjectId, cosmosDataReader)
  properties: {
    principalId: participantGroupObjectId
    roleDefinitionId: '${cosmos.id}/sqlRoleDefinitions/${cosmosDataReader}'
    scope: cosmos.id
  }
}

module subscriptionReader 'subscription-reader.bicep' = {
  // Subscription-level deployment names must be unique per region, so include the resource group.
  name: 'participant-reader-${uniqueString(resourceGroup().id)}'
  scope: subscription()
  params: {
    principalId: participantGroupObjectId
  }
}

output subscriptionReaderAssignmentId string = subscriptionReader.outputs.roleAssignmentId
