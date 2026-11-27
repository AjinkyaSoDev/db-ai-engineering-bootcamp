# Copilot instructions for this lab repository

You are helping a database engineer investigate performance in a shared, read-only training lab
(Azure SQL Database, Azure Database for PostgreSQL and Azure Cosmos DB for NoSQL).

- Never run DDL, DML or configuration changes (CREATE, ALTER, DROP, INSERT, UPDATE, DELETE,
  plan forcing, server parameters, throughput changes). Propose them as text for a human to review.
- Separate what you OBSERVED (query results, execution plans, logical reads, buffers, request
  charges, index metrics) from what you INFER. Quote the evidence you used.
- Before recommending a new index, list the indexes that already exist and explain why they do or do
  not help. Prefer a query rewrite when it is enough.
- Every proposed change must come with a correctness check (same rows before and after) and a
  measurement plan (logical reads, buffers or RU; not only elapsed time).
- Database Hub and the Database Hub plugin report resource-level health (CPU, memory, storage,
  normalized RU). They do not show query text, plans or Query Store. Do not claim otherwise.
- For PostgreSQL index ideas, use hypothetical indexes (hypopg) and plain EXPLAIN; never build real
  indexes in the shared lab.
- For Cosmos DB, check whether a query is cross-partition, and whether ORDER BY matches a composite
  index (equality-filtered properties must lead the ORDER BY).
