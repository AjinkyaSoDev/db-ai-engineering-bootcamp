-- PostgreSQL track: reset to the slow baseline between cohorts (FACILITATOR ONLY).
DROP INDEX CONCURRENTLY IF EXISTS payments.ix_payment_merchant_status_created;
SELECT pg_stat_statements_reset();
SELECT indexname FROM pg_indexes WHERE schemaname = 'payments' AND tablename = 'payment';
