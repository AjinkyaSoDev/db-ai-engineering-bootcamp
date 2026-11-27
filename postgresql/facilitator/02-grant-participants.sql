-- PostgreSQL facilitator step 2: least-privilege permissions for participants.
-- Run as the Entra admin against the "checkout" database:
--   python scripts/run_sql.py --engine pg --file postgresql/facilitator/02-grant-participants.sql \
--     --var ParticipantGroup="DB AI Bootcamp Participants"
-- Participants can read data, plans and statement statistics, and create hypothetical (hypopg)
-- indexes in their own session. They cannot change schema or data.

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lab_participant') THEN
        CREATE ROLE lab_participant NOLOGIN;
    END IF;
END $$;

GRANT CONNECT ON DATABASE checkout TO lab_participant;
GRANT USAGE ON SCHEMA payments TO lab_participant;
GRANT SELECT ON ALL TABLES IN SCHEMA payments TO lab_participant;
GRANT pg_read_all_stats TO lab_participant;

-- The facilitator can rehearse participant scripts with: run_sql.py --as-participant
GRANT lab_participant TO CURRENT_USER;

GRANT lab_participant TO "$(ParticipantGroup)";

SELECT r.rolname AS role, m.rolname AS member
FROM pg_auth_members am
JOIN pg_roles r ON r.oid = am.roleid
JOIN pg_roles m ON m.oid = am.member
WHERE r.rolname IN ('lab_participant', 'pg_read_all_stats');
