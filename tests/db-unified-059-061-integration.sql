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

\echo 'Shape DB060 fixture like the live Redmi dashboard Agent join'
DO $remote_pc_inventory_live_shape_fixture$
DECLARE
  v_oid oid:=to_regprocedure('api.androiddb_v0_remote_dashboard(text)');
  v_definition text;
  v_rewritten text;
  v_old text;
  v_direct text:=$direct$LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id$direct$;
BEGIN
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_FIXTURE_DASHBOARD_MISSING';
  END IF;
  v_definition:=pg_get_functiondef(v_oid);
  v_old:=$old$LEFT JOIN LATERAL (
      SELECT ad.*
      FROM androiddb_v0.agent_devices ad
      WHERE ad.rental_pc_id=pc.id AND ad.org_id=pc.org_id
      ORDER BY (ad.revoked_at IS NULL AND ad.status IS DISTINCT FROM 'revoked') DESC,
               ad.updated_at DESC NULLS LAST,ad.id DESC
      LIMIT 1
    ) d ON TRUE$old$;
  IF position(v_old IN v_definition)>0 THEN
    v_rewritten:=replace(v_definition,v_old,v_direct);
    EXECUTE v_rewritten;
  ELSIF position(v_direct IN v_definition)=0 THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_FIXTURE_AGENT_JOIN_SHAPE_UNKNOWN';
  END IF;
END;
$remote_pc_inventory_live_shape_fixture$;

\echo 'Apply DB060 Remote PC inventory: revoked/unpaired Agents must disappear from Remote Play list'
\i backend/android-db/migrations/060_remote_pc_inventory_active_agent.sql

DO $remote_pc_inventory_060_smoke$
DECLARE v_def text;
BEGIN
  SELECT pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure) INTO v_def;
  IF position('JOIN LATERAL (' IN v_def)=0
     OR position('LEFT JOIN androiddb_v0.agent_devices d' IN v_def)>0
     OR position('FROM androiddb_v0.agent_devices ad' IN v_def)=0
     OR position('ad.revoked_at IS NULL' IN v_def)=0
     OR position($q$ad.status IS DISTINCT FROM 'revoked'$q$ IN v_def)=0
     OR position('LIMIT 1' IN v_def)=0
     OR position('ON pc.enabled IS TRUE' IN v_def)=0 THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_POSTGRES_SMOKE_FAILED';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_index i
    JOIN pg_class x ON x.oid=i.indexrelid
    WHERE x.relname='androiddb_v0_agent_devices_active_pc_uidx' AND i.indisunique AND i.indisvalid
  ) THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_ACTIVE_AGENT_PER_PC_INDEX_MISSING';
  END IF;
END;
$remote_pc_inventory_060_smoke$;

\echo 'Re-run DB060 to prove the live-shape migration is idempotent'
\i backend/android-db/migrations/060_remote_pc_inventory_active_agent.sql

\echo 'Apply DB062 per-Partner commission rate and Partner-only top-up privacy'
\i backend/android-db/migrations/062_partner_manual_rate_privacy.sql

DO $partner_rate_privacy_062_smoke$
DECLARE
  v_context text;
  v_members text;
  v_history text;
  v_admin_report text;
  v_trigger text;
BEGIN
  SELECT pg_get_functiondef('api.androiddb_v0_partner_context(text)'::regprocedure) INTO v_context;
  SELECT pg_get_functiondef('api.androiddb_v0_partner_members(text,integer)'::regprocedure) INTO v_members;
  SELECT pg_get_functiondef('api.androiddb_v0_partner_history(text,integer)'::regprocedure) INTO v_history;
  SELECT pg_get_functiondef('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)'::regprocedure) INTO v_admin_report;
  SELECT pg_get_functiondef('private.androiddb_v0_partner_commission_on_topup()'::regprocedure) INTO v_trigger;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='partner_profiles'
      AND column_name='commission_rate_percent'
  ) OR position('topup_volume_rp' IN v_context)>0
    OR position('commission_rate_percent' IN v_context)=0
    OR position('least(5,count(*)::integer)' IN v_members)=0
    OR position('c.topup_no BETWEEN 1 AND 5' IN v_history)=0
    OR position('v_rate' IN v_trigger)=0
    OR position('PARTNER_COMMISSION_RATE_062' IN coalesce(obj_description(
      'private.androiddb_v0_partner_commission_on_topup()'::regprocedure,'pg_proc'),''))=0 THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_POSTGRES_SMOKE_FAILED';
  END IF;
  IF position('ranked_owner_partner_topups' IN v_admin_report)>0
     OR position('sum(o.amount_rupiah)' IN v_admin_report)=0 THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_ADMIN_FULL_TURNOVER_FAILED';
  END IF;
  IF NOT has_function_privilege('stardesk_v0_runtime',
       'api.androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric)','EXECUTE') THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_ADMIN_RPC_GRANT_MISSING';
  END IF;
  IF (SELECT source_ref FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)<>'WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_METADATA_CHANGED';
  END IF;
END;
$partner_rate_privacy_062_smoke$;

\echo 'PASS: DB057/058 WoL + DB058 Admin + DB059 + DB060 PC inventory + DB061 FIFO + DB062 per-Partner rate/privacy.';

-- The compact DB043 CI fixture omits the production Owner role column.
-- Restore the required Owner schema on the disposable test database before DB063 preflight.
ALTER TABLE public.admin_accounts
  ADD COLUMN IF NOT EXISTS role text NOT NULL DEFAULT 'SUPER_ADMIN';

-- The compact DB053 fixture omits the production public.org_members table.
-- Create only the minimal Owner membership shape in disposable PostgreSQL CI.
CREATE TABLE IF NOT EXISTS public.org_members (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  auth_user_id uuid NOT NULL,
  role text NOT NULL
);

\echo 'Apply DB063 Owner-editable Coin expiry tiers (existing top-ups/lots stay untouched)'
\i backend/android-db/migrations/063_coin_expiry_policy_settings.sql

\echo 'Prove nominal thresholds, authoritative top-up expiry_days, idempotency and Owner API controls'
\i tests/coin-expiry-policy-063-postgres-smoke.sql

\echo 'Install DB064 Remote completed-session Coin usage history payload'
\i backend/android-db/migrations/064_remote_coin_session_usage_history.sql

\echo 'Prove one final usage total per confirmed session and exclude pending STOP'
\i tests/coin-session-usage-history-064-postgres-smoke.sql

\echo 'PASS: DB053 baseline + DB054/055/056/057/058/059/061/062/063/064 integration; FIFO continuity and completed-session Coin usage summaries.'
