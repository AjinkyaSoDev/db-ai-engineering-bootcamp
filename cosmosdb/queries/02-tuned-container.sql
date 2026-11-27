-- Cosmos DB track, query 2: the SAME query against "orders_tuned".
-- orders_tuned holds identical data and has a composite index on
-- (status ASC, orderDay ASC, total DESC). Does the index alone change the RU charge?
-- Check which indexes the engine reports as utilized versus potential.
SELECT TOP 20 c.id, c.customerId, c.total
FROM c
WHERE c.status = 'paid' AND c.orderDay = '2026-11-24'
ORDER BY c.total DESC
