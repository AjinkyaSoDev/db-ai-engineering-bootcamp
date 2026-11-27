-- Azure SQL facilitator step 2: least-privilege access for participants.
-- Run in the user database as the Entra admin:
--   python scripts/run_sql.py --engine sql --file sql/facilitator/02-grant-participants.sql \
--     --var ParticipantGroup="DB AI Bootcamp Participants"
-- Participants can read the lab tables, Query Store and DMVs, and view execution plans.
-- They cannot change data, schema or Query Store settings.

IF DATABASE_PRINCIPAL_ID(N'lab_participant') IS NULL
    CREATE ROLE lab_participant;
GO

GRANT SELECT ON SCHEMA::bootcamp TO lab_participant;
GRANT VIEW DATABASE STATE TO lab_participant;   -- Query Store views and DMVs
GRANT SHOWPLAN TO lab_participant;              -- estimated and actual execution plans
GO

-- Probe user for rehearsals: python scripts/run_sql.py ... --as-participant
IF DATABASE_PRINCIPAL_ID(N'lab_probe') IS NULL
    CREATE USER lab_probe WITHOUT LOGIN;
ALTER ROLE lab_participant ADD MEMBER lab_probe;
GO

IF DATABASE_PRINCIPAL_ID(N'$(ParticipantGroup)') IS NULL
    CREATE USER [$(ParticipantGroup)] FROM EXTERNAL PROVIDER;
ALTER ROLE lab_participant ADD MEMBER [$(ParticipantGroup)];
GO

SELECT r.name AS role_name, m.name AS member_name, m.type_desc
FROM sys.database_role_members AS rm
JOIN sys.database_principals AS r ON r.principal_id = rm.role_principal_id
JOIN sys.database_principals AS m ON m.principal_id = rm.member_principal_id
WHERE r.name = N'lab_participant';
