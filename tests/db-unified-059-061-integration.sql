\set ON_ERROR_STOP on

\echo 'Build complete isolated DB053 baseline (Coin, Owner, Partner, Remote WoL, Agent power guards)'
\i tests/owner-pro-053-remote-wol-partner-cap-postgres-smoke.sql

\echo 'Prepare the non-login owner role required by DB057/058 and production migrations'
DO $role$
BEGIN
  CREATE ROLE stardesk_v0_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
EXCEPTION WHEN duplicate_object THEN
  NULL;
END;
$role$;

\echo 'Install DB054 authorization-revocation durable STOP guards'
\i backend/android-db/migrations/054_agent_authorization_revocation_stop.sql

\echo 'Install DB056 multi-PC relay compatibility and current source marker'
\i backend/android-db/migrations/056_androiddb_v0_wol_multi_pc.sql

\echo 'Restore DB040/042/048 session safety on the DB056 baseline'
\i backend/android-db/migrations/055_session_safety_restore.sql

\echo 'Install DB057 stale Agent session-pointer reconciliation'
\i backend/android-db/migrations/057_agent_stop_session_reconciliation.sql

\echo 'Install DB057 Remote WoL queue recovery dependency required by Remote DB058'
\i backend/android-db/migrations/057_remote_wol_queue_recovery.sql

\echo 'Prove DB057 shared-Relay queue recovery, idempotency and no Coin debit'
\i tests/remote-wol-queue-recovery-057-postgres-smoke.sql

\echo 'Install DB058 Remote WoL multi-PC function-only update'
\i backend/android-db/migrations/058_remote_wol_multi_pc.sql

\echo 'Prove two PCs under one account share Relay FIFO without Coin debit'
\i tests/remote-wol-multipc-058-postgres-smoke.sql

\echo 'Install DB058 Admin archive function-only guards'
\i backend/android-db/migrations/058_admin_rental_archive_safe_delete.sql

\echo 'Install DB059 public Partner referral registration function'
\i backend/android-db/migrations/059_partner_public_referral_registration.sql

\echo 'Install DB061 FIFO lot projection on the current schema marker'
\i backend/android-db/migrations/061_coin_lot_continuity_fifo_projection.sql

\echo 'Prove FIFO rollover, no rental disconnect, no false STOP, and idempotent billing'
\i tests/coin-lot-continuity-061-postgres-smoke.sql

\echo 'PASS: DB053 baseline + DB054/055/056/057/058/059/061 integration and FIFO continuity regression.'
