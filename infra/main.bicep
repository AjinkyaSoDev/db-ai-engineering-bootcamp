// Shared lab environment for "From Database Operations to AI-Assisted Database Engineering".
// One deliberately slow workload per engine: Azure SQL Database, Azure Database for PostgreSQL
// flexible server and Azure Cosmos DB for NoSQL. Every data plane uses Microsoft Entra ID; no
// passwords or account keys are created.
targetScope = 'resourceGroup'

@description('Azure region. Must support Database Hub performance monitoring (for example westeurope or swedencentral).')
param location string = resourceGroup().location

@description('Region overrides per engine. Regional capacity restrictions are common, so each engine can be placed separately.')
param sqlLocation string = location
param postgresLocation string = location
param cosmosLocation string = location

@description('Short prefix for resource names.')
@maxLength(8)
param prefix string = 'dbai'

@description('Object ID of the facilitator (Entra admin on SQL and PostgreSQL, Cosmos DB data contributor).')
param adminObjectId string

@description('User principal name of the facilitator.')
param adminPrincipalName string

@description('Object ID of the Entra security group that contains participants. Grants Reader on the whole subscription. Leave empty to skip participant grants.')
param participantGroupObjectId string = ''

@description('Public IPv4 addresses or CIDR ranges allowed to reach the databases.')
param allowedIpRanges array = []

@description('Azure SQL Database compute. Serverless pauses itself when nobody is connected (only storage is billed) and resumes on the next login. Set false for always-on provisioned compute.')
param sqlServerless bool = true

@description('Azure SQL Database vCores: the maximum for serverless, the fixed size for provisioned.')
@allowed([
  2
  4
])
param sqlVCores int = 2

@description('Minutes without connections before a serverless database pauses (15-10080, or -1 to never pause).')
param sqlAutoPauseDelayMinutes int = 60

@description('PostgreSQL flexible server SKU and tier.')
param postgresSkuName string = 'Standard_D2ds_v5'
param postgresSkuTier string = 'GeneralPurpose'

@description('Manual throughput per Cosmos DB container (RU/s).')
@minValue(400)
param cosmosContainerThroughput int = 400

@description('Apply the Cosmos DB free tier (first 1,000 RU/s and 25 GB free). Only one account per subscription can use it, and it can only be set when the account is created.')
param cosmosFreeTier bool = false

@description('Tags applied to every resource, e.g. expiresOn for test environments.')
param tags object = {}

// Names include the engine's region so a failed attempt in a capacity-restricted region never blocks a retry elsewhere.
var sqlServerName = toLower('sql-${prefix}-${uniqueString(resourceGroup().id, sqlLocation)}')
var postgresServerName = toLower('psql-${prefix}-${uniqueString(resourceGroup().id, postgresLocation)}')
var cosmosAccountName = toLower('cosmos-${prefix}-${uniqueString(resourceGroup().id, cosmosLocation)}')
var allTags = union({ workload: 'db-ai-engineering-bootcamp' }, tags)

// IPv4 range helper: "a.b.c.d" or "a.b.c.d/nn" are both accepted for Cosmos DB; SQL and PostgreSQL need start/end.
var ipRules = [for (ip, i) in allowedIpRanges: {
  name: 'allow-${i}'
  start: contains(ip, '/') ? parseCidr(ip).firstUsable : ip
  end: contains(ip, '/') ? parseCidr(ip).lastUsable : ip
}]

// ---------------------------------------------------------------- Azure SQL Database
resource sqlServer 'Microsoft.Sql/servers@2023-08-01-preview' = {
  name: sqlServerName
  location: sqlLocation
  tags: allTags
  properties: {
    minimalTlsVersion: '1.2'
    publicNetworkAccess: 'Enabled'
    administrators: {
      administratorType: 'ActiveDirectory'
      azureADOnlyAuthentication: true
      login: adminPrincipalName
      sid: adminObjectId
      tenantId: tenant().tenantId
      principalType: 'User'
    }
  }
}

resource sqlFirewall 'Microsoft.Sql/servers/firewallRules@2023-08-01-preview' = [for rule in ipRules: {
  parent: sqlServer
  name: rule.name
  properties: {
    startIpAddress: rule.start
    endIpAddress: rule.end
  }
}]

resource sqlDatabase 'Microsoft.Sql/servers/databases@2023-08-01-preview' = {
  parent: sqlServer
  name: 'checkoutdb'
  location: sqlLocation
  tags: allTags
  sku: {
    name: sqlServerless ? 'GP_S_Gen5' : 'GP_Gen5'
    tier: 'GeneralPurpose'
    family: 'Gen5'
    capacity: sqlVCores
  }
  properties: union({
    maxSizeBytes: 5368709120
    requestedBackupStorageRedundancy: 'Local'
    zoneRedundant: false
  }, sqlServerless ? {
    autoPauseDelay: sqlAutoPauseDelayMinutes
    minCapacity: json('0.5')
  } : {})
}

// ---------------------------------------------------------------- Azure Database for PostgreSQL
resource postgres 'Microsoft.DBforPostgreSQL/flexibleServers@2024-08-01' = {
  name: postgresServerName
  location: postgresLocation
  tags: allTags
  sku: {
    name: postgresSkuName
    tier: postgresSkuTier
  }
  properties: {
    version: '16'
    storage: {
      storageSizeGB: 32
      autoGrow: 'Disabled'
    }
    authConfig: {
      activeDirectoryAuth: 'Enabled'
      passwordAuth: 'Disabled'
      tenantId: tenant().tenantId
    }
    network: {
      publicNetworkAccess: 'Enabled'
    }
    highAvailability: {
      mode: 'Disabled'
    }
    backup: {
      backupRetentionDays: 7
      geoRedundantBackup: 'Disabled'
    }
  }
}

resource postgresAdmin 'Microsoft.DBforPostgreSQL/flexibleServers/administrators@2024-08-01' = {
  parent: postgres
  name: adminObjectId
  properties: {
    principalType: 'User'
    principalName: adminPrincipalName
    tenantId: tenant().tenantId
  }
}

resource postgresFirewall 'Microsoft.DBforPostgreSQL/flexibleServers/firewallRules@2024-08-01' = [for rule in ipRules: {
  parent: postgres
  name: rule.name
  properties: {
    startIpAddress: rule.start
    endIpAddress: rule.end
  }
  dependsOn: [
    postgresAdmin
  ]
}]

// Server parameters are applied one at a time; PostgreSQL rejects concurrent configuration updates.
resource pgExtensions 'Microsoft.DBforPostgreSQL/flexibleServers/configurations@2024-08-01' = {
  parent: postgres
  name: 'azure.extensions'
  properties: {
    value: 'PG_STAT_STATEMENTS,HYPOPG'
    source: 'user-override'
  }
  dependsOn: [
    postgresFirewall
  ]
}

resource pgStatTrack 'Microsoft.DBforPostgreSQL/flexibleServers/configurations@2024-08-01' = {
  parent: postgres
  name: 'pg_stat_statements.track'
  properties: {
    value: 'top'
    source: 'user-override'
  }
  dependsOn: [
    pgExtensions
  ]
}

resource pgIoTiming 'Microsoft.DBforPostgreSQL/flexibleServers/configurations@2024-08-01' = {
  parent: postgres
  name: 'track_io_timing'
  properties: {
    value: 'on'
    source: 'user-override'
  }
  dependsOn: [
    pgStatTrack
  ]
}

resource pgQueryStore 'Microsoft.DBforPostgreSQL/flexibleServers/configurations@2024-08-01' = {
  parent: postgres
  name: 'pg_qs.query_capture_mode'
  properties: {
    value: 'top'
    source: 'user-override'
  }
  dependsOn: [
    pgIoTiming
  ]
}

resource pgDatabase 'Microsoft.DBforPostgreSQL/flexibleServers/databases@2024-08-01' = {
  parent: postgres
  name: 'checkout'
  properties: {
    charset: 'UTF8'
    collation: 'en_US.utf8'
  }
  dependsOn: [
    pgQueryStore
  ]
}

// ---------------------------------------------------------------- Azure Cosmos DB for NoSQL
resource cosmos 'Microsoft.DocumentDB/databaseAccounts@2024-11-15' = {
  name: cosmosAccountName
  location: cosmosLocation
  tags: allTags
  kind: 'GlobalDocumentDB'
  properties: {
    databaseAccountOfferType: 'Standard'
    enableFreeTier: cosmosFreeTier
    disableLocalAuth: true
    publicNetworkAccess: 'Enabled'
    ipRules: [for ip in allowedIpRanges: {
      ipAddressOrRange: ip
    }]
    consistencyPolicy: {
      defaultConsistencyLevel: 'Session'
    }
    locations: [
      {
        locationName: cosmosLocation
        failoverPriority: 0
        isZoneRedundant: false
      }
    ]
  }
}

resource cosmosDb 'Microsoft.DocumentDB/databaseAccounts/sqlDatabases@2024-11-15' = {
  parent: cosmos
  name: 'checkout'
  properties: {
    resource: {
      id: 'checkout'
    }
  }
}

// Baseline container: default (all-paths) indexing, no composite indexes.
resource ordersContainer 'Microsoft.DocumentDB/databaseAccounts/sqlDatabases/containers@2024-11-15' = {
  parent: cosmosDb
  name: 'orders'
  properties: {
    resource: {
      id: 'orders'
      partitionKey: {
        paths: [
          '/customerId'
        ]
        kind: 'Hash'
        version: 2
      }
    }
    options: {
      throughput: cosmosContainerThroughput
    }
  }
}

// "Staged change" container: same data, composite index for the dashboard query.
resource ordersTunedContainer 'Microsoft.DocumentDB/databaseAccounts/sqlDatabases/containers@2024-11-15' = {
  parent: cosmosDb
  name: 'orders_tuned'
  properties: {
    resource: {
      id: 'orders_tuned'
      partitionKey: {
        paths: [
          '/customerId'
        ]
        kind: 'Hash'
        version: 2
      }
      indexingPolicy: {
        indexingMode: 'consistent'
        automatic: true
        includedPaths: [
          {
            path: '/*'
          }
        ]
        excludedPaths: [
          {
            path: '/"_etag"/?'
          }
        ]
        compositeIndexes: [
          [
            {
              path: '/status'
              order: 'ascending'
            }
            {
              path: '/orderDay'
              order: 'ascending'
            }
            {
              path: '/total'
              order: 'descending'
            }
          ]
        ]
      }
    }
    options: {
      throughput: cosmosContainerThroughput
    }
  }
}

var cosmosDataContributor = '00000000-0000-0000-0000-000000000002'

resource cosmosAdminRole 'Microsoft.DocumentDB/databaseAccounts/sqlRoleAssignments@2024-11-15' = {
  parent: cosmos
  name: guid(cosmos.id, adminObjectId, cosmosDataContributor)
  properties: {
    principalId: adminObjectId
    roleDefinitionId: '${cosmos.id}/sqlRoleDefinitions/${cosmosDataContributor}'
    scope: cosmos.id
  }
}

// Participants: Cosmos DB Data Reader on the account, plus Reader on the SUBSCRIPTION, which
// Database Hub documents for discovery and performance monitoring. The subscription-scope
// assignment needs Owner or User Access Administrator on the subscription and outlives the
// resource group; scripts/teardown.ps1 removes it.
module participantAccess 'modules/participant-access.bicep' = if (!empty(participantGroupObjectId)) {
  name: 'participant-access'
  params: {
    participantGroupObjectId: participantGroupObjectId
    cosmosAccountName: cosmos.name
  }
}

output tenantId string = tenant().tenantId
output sqlServerFqdn string = sqlServer.properties.fullyQualifiedDomainName
output sqlServerName string = sqlServer.name
output sqlDatabaseName string = sqlDatabase.name
output postgresServerFqdn string = postgres.properties.fullyQualifiedDomainName
output postgresServerName string = postgres.name
output cosmosEndpoint string = cosmos.properties.documentEndpoint
output cosmosAccountName string = cosmos.name
