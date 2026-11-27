-- PostgreSQL track, step 3 (FACILITATOR ONLY): apply the reviewed change and prove it.
-- Participants have read-only access. The facilitator runs this live after the group agrees
-- on the index, so everyone can re-run 01-investigate.sql and see the new plan.
-- Rollback: postgresql/facilitator/11-reset.sql

\set ON_ERROR_STOP on

CREATE TEMP TABLE before_rows AS
SELECT payment_id, customer_id, amount, created_at
FROM payments.payment
WHERE merchant_id = (SELECT merchant_id FROM payments.scenario WHERE scenario_id = 1)
  AND status = 'captured'
ORDER BY created_at DESC
LIMIT 20;

-- CONCURRENTLY avoids blocking the workload and participants while the index builds.
CREATE INDEX CONCURRENTLY IF NOT EXISTS ix_payment_merchant_status_created
    ON payments.payment (merchant_id, status, created_at DESC);

EXPLAIN (ANALYZE, BUFFERS)
SELECT payment_id, customer_id, amount, created_at
FROM payments.payment
WHERE merchant_id = (SELECT merchant_id FROM payments.scenario WHERE scenario_id = 1)
  AND status = 'captured'
ORDER BY created_at DESC
LIMIT 20;

CREATE TEMP TABLE after_rows AS
SELECT payment_id, customer_id, amount, created_at
FROM payments.payment
WHERE merchant_id = (SELECT merchant_id FROM payments.scenario WHERE scenario_id = 1)
  AND status = 'captured'
ORDER BY created_at DESC
LIMIT 20;

SELECT CASE
         WHEN (SELECT count(*) FROM before_rows) = 20
          AND NOT EXISTS (SELECT * FROM before_rows EXCEPT SELECT * FROM after_rows)
          AND NOT EXISTS (SELECT * FROM after_rows EXCEPT SELECT * FROM before_rows)
         THEN 'PASS: the same 20 payments before and after'
         ELSE 'FAIL: the result set changed' END AS correctness_check;
