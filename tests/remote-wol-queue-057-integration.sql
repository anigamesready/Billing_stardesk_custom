\set ON_ERROR_STOP on

\echo 'Build disposable DB053 baseline and apply Remote Power On 052'
\i tests/owner-pro-053-remote-wol-partner-cap-postgres-smoke.sql

\echo 'Apply DB056 one-Relay-many-PC migration under database owner'
SET ROLE stardesk_v0_owner;
\i backend/android-db/migrations/056_androiddb_v0_wol_multi_pc.sql

\echo 'Apply DB057 queue recovery under database owner'
\i backend/android-db/migrations/057_remote_wol_queue_recovery.sql
RESET ROLE;

\echo 'Run Remote Client multi-PC queue, recovery, expiry, ACK and no-debit regression'
\i tests/remote-wol-queue-recovery-057-postgres-smoke.sql

\echo 'PASS: DB052 + DB056 + DB057 Remote Client → same Relay multi-PC queue recovery.'
