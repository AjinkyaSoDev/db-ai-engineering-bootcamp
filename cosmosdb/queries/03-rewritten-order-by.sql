-- Cosmos DB track, query 3: rewrite the ORDER BY so it matches the composite index.
-- Run against "orders_tuned". The equality-filtered properties lead the ORDER BY, in index order.
-- Prove it: same 20 orders as query 1, and a lower request charge (python cosmosdb/measure.py).
SELECT TOP 20 c.id, c.customerId, c.total
FROM c
WHERE c.status = 'paid' AND c.orderDay = '2026-11-24'
ORDER BY c.status ASC, c.orderDay ASC, c.total DESC
