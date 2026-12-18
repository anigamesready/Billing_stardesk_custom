\\set ON_ERROR_STOP on

\\echo 'Prepare the disposable DB053 baseline'
\\i tests/owner-pro-053-remote-wol-partner-cap-postgres-smoke.sql

DO $role$
BEGIN
  CREATE ROLE stardesk_v0_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
EXCEPTION WHEN duplicate_object THEN NULL;
END;
$role$;

\\echo 'Apply DB056, DB057 and DB058'
\\i backend/android-db/migrations/056_androiddb_v0_wol_multi_pc.sql
\\i backend/android-db/migrations/057_remote_wol_queue_recovery.sql
\\i backend/android-db/migrations/058_remote_wol_multi_pc.sql

\\echo 'Run same-account, same-Relay multi-PC regression first'
\\i tests/remote-wol-multipc-058-postgres-smoke.sql

\\echo 'Run existing DB057 two-account FIFO, recovery, ACK and no-debit regression'
\\i tests/remote-wol-queue-recovery-057-postgres-smoke.sql

\\echo 'PASS: DB052 + DB056 + DB057 + DB058 same-account multi-PC Power On, independent requests, FIFO and Coin no-debit.'
