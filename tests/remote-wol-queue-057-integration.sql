\set ON_ERROR_STOP on

\echo 'Build disposable DB053 baseline and apply Remote Power On 052'
\i tests/owner-pro-053-remote-wol-partner-cap-postgres-smoke.sql

\echo 'Prepare the non-login owner role required by the production migrations'
DO $role$
BEGIN
  CREATE ROLE stardesk_v0_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
EXCEPTION WHEN duplicate_object THEN
  NULL;
END;
$role$;

\echo 'Apply DB056 and DB057 as disposable-database superuser'
-- The disposable fixture owns its legacy baseline objects as postgres; production
-- Termux applies the exact same SQL after SET ROLE stardesk_v0_owner.
\i backend/android-db/migrations/056_androiddb_v0_wol_multi_pc.sql
\i backend/android-db/migrations/057_remote_wol_queue_recovery.sql

\echo 'Run Remote Client multi-PC queue, recovery, expiry, ACK and no-debit regression'
\i tests/remote-wol-queue-recovery-057-postgres-smoke.sql

\echo 'PASS: DB052 + DB056 + DB057 Remote Client → same Relay multi-PC queue recovery.'
