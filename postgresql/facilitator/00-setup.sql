-- PostgreSQL track: Contoso payments service
-- Run once as the Entra admin against database "checkout".
-- Creates ~2,000,000 synthetic payments. Deliberately missing the composite index the
-- merchant dashboard query needs; a single-column index on status exists as a distractor.

\set ON_ERROR_STOP on

DO $$
BEGIN
    IF to_regclass('payments.payment') IS NOT NULL THEN
        RAISE EXCEPTION 'payments.payment already exists. Inspect it before rerunning setup.';
    END IF;
END $$;

CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
CREATE EXTENSION IF NOT EXISTS hypopg;

CREATE SCHEMA payments;

CREATE TABLE payments.payment (
    payment_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    merchant_id  int          NOT NULL,
    customer_id  int          NOT NULL,
    status       text         NOT NULL,
    amount       numeric(10,2) NOT NULL,
    currency     char(3)      NOT NULL DEFAULT 'EUR',
    created_at   timestamptz  NOT NULL,
    provider_ref text         NOT NULL
);

-- 2,000 merchants, skewed: merchants 1-20 each hold ~30,000 payments; 21-2000 hold ~700 each.
-- About 180 days of history with unique timestamps.
INSERT INTO payments.payment (merchant_id, customer_id, status, amount, created_at, provider_ref)
SELECT
    CASE WHEN g % 10 < 3 THEN 1 + ((g / 10) % 20)
         ELSE 21 + ((g / 10) % 1980) END,
    100000 + (g % 250000),
    CASE WHEN g % 20 = 0 THEN 'failed'
         WHEN g % 20 = 1 THEN 'refunded'
         ELSE 'captured' END,
    round((5 + (g % 50000) / 100.0)::numeric, 2),
    now() - make_interval(secs => (g * 7.77)::double precision),
    md5(g::text)
FROM generate_series(1, 2000000) AS g;

-- Distractor index: low selectivity, helps almost nothing.
CREATE INDEX ix_payment_status ON payments.payment (status);

ANALYZE payments.payment;

-- A single-row table that makes the scenario reproducible for every participant.
CREATE TABLE payments.scenario (
    scenario_id int PRIMARY KEY CHECK (scenario_id = 1),
    merchant_id int NOT NULL
);
INSERT INTO payments.scenario VALUES (1, 7);

SELECT count(*) AS payments,
       count(*) FILTER (WHERE merchant_id = 7) AS merchant_7_payments,
       pg_size_pretty(pg_total_relation_size('payments.payment')) AS table_size
FROM payments.payment;
