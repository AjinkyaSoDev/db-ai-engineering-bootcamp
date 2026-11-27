-- PostgreSQL track, step 1: observe the slow query (read-only).
-- In VS Code: open this file, connect to "checkout", run the EXPLAIN with
-- "Visualize Query Plan (PostgreSQL)" and enable ANALYZE + BUFFERS in "Configure Query Plan".

-- The merchant dashboard: latest 20 captured payments for one merchant.
EXPLAIN (ANALYZE, BUFFERS, COSTS, TIMING)
SELECT /* checkout-lab: pg baseline */
       payment_id, customer_id, amount, created_at
FROM payments.payment
WHERE merchant_id = (SELECT merchant_id FROM payments.scenario WHERE scenario_id = 1)
  AND status = 'captured'
ORDER BY created_at DESC
LIMIT 20;

-- Which statements consume the most time? (requires pg_read_all_stats for other users' text)
SELECT left(query, 90) AS query_start,
       calls,
       round(mean_exec_time::numeric, 2)  AS mean_ms,
       round(total_exec_time::numeric, 0) AS total_ms,
       shared_blks_hit + shared_blks_read AS buffers
FROM pg_stat_statements
WHERE query ILIKE '%payments.payment%'
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY total_exec_time DESC
LIMIT 10;

-- What indexes exist today?
SELECT indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'payments' AND tablename = 'payment';
