-- Cosmos DB track, query 1: the order-operations dashboard (baseline).
-- Open the "orders" container in VS Code (Azure Cosmos DB extension) > New Query, paste, Run.
-- Read the request charge (RU) and the Index Advisor / index metrics in Query Insights.
-- Replace @day with '2026-11-24' if your editor does not support parameters.
SELECT TOP 20 c.id, c.customerId, c.total
FROM c
WHERE c.status = 'paid' AND c.orderDay = '2026-11-24'
ORDER BY c.total DESC
