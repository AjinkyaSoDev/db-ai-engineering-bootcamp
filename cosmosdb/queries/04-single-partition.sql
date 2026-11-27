-- Cosmos DB track, query 4 (contrast): one customer's order history.
-- The filter includes the partition key (/customerId), so only one partition is read.
-- Compare its request charge with query 1, which must fan out across all partitions.
SELECT TOP 20 c.id, c.orderDay, c.total
FROM c
WHERE c.customerId = 'cust-00042'
ORDER BY c.orderedAt DESC
