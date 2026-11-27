-- PostgreSQL track, step 2: test an index idea WITHOUT building it (read-only for the table).
-- hypopg creates hypothetical indexes that exist only in your session's planner.
-- Nothing is written to disk, nothing affects other participants.

-- 1. Copilot's (or your) candidate index. Try at least two variants and compare plans.
SELECT * FROM hypopg_create_index(
    'CREATE INDEX ON payments.payment (merchant_id, status, created_at DESC)');

-- 2. Plain EXPLAIN (no ANALYZE): hypothetical indexes are only visible to the planner.
EXPLAIN
SELECT payment_id, customer_id, amount, created_at
FROM payments.payment
WHERE merchant_id = (SELECT merchant_id FROM payments.scenario WHERE scenario_id = 1)
  AND status = 'captured'
ORDER BY created_at DESC
LIMIT 20;

-- 3. Inspect and estimate the size of what you created.
SELECT index_name, pg_size_pretty(hypopg_relation_size(indexrelid)) AS estimated_size
FROM hypopg_list_indexes;

-- 4. Clean up your session before trying another variant.
SELECT hypopg_reset();

-- Variant to compare: does a narrower index on (merchant_id, created_at) also win? Why or why not?
-- SELECT * FROM hypopg_create_index('CREATE INDEX ON payments.payment (merchant_id, created_at DESC)');
