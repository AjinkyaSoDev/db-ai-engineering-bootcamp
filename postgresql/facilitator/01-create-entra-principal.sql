-- PostgreSQL facilitator step 1: map the participant Entra group to a PostgreSQL role.
-- Run as the Entra admin against the "postgres" database:
--   python scripts/run_sql.py --engine pg --database postgres \
--     --file postgresql/facilitator/01-create-entra-principal.sql \
--     --var ParticipantGroup="DB AI Bootcamp Participants" --var ParticipantGroupObjectId=<object-id>
-- Participants then sign in with user name = the group display name and their own Entra token.

SELECT * FROM pgaadauth_create_principal_with_oid('$(ParticipantGroup)', '$(ParticipantGroupObjectId)', 'group', false, false);
