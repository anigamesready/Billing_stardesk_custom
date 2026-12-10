-- Read-only production preflight for DB046/047. No data or schema changes.
DO $owner_pro_deploy_preflight$
DECLARE
  v_schema text; v_source text; v_scale integer; v_price integer;
  v_runtime boolean; v_owner_tables integer;
BEGIN
  SELECT schema_version,source_ref INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE;
  SELECT coin_scale,coin_price_rupiah INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;

  IF v_schema<>'androiddb_v0_044_admin_daily_rental_pc_schedule'
     OR v_source NOT IN ('ADMIN_DAILY_RENTAL_PC_SCHEDULE_044','REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045')
     OR v_scale<>1 OR v_price<>10 THEN
    RAISE EXCEPTION 'STOP: DB046/047 requires DB044/045 native Coin baseline; found schema %, source %, scale %, price %',
      v_schema,v_source,v_scale,v_price;
  END IF;

  IF to_regclass('androiddb_v0.partner_profiles') IS NULL
     OR to_regclass('androiddb_v0.coin_session_billing_events') IS NULL
     OR to_regclass('androiddb_v0.coin_lots') IS NULL
     OR to_regclass('androiddb_v0.coin_wallets') IS NULL
     OR to_regprocedure('private.androiddb_v0_require_partner(text)') IS NULL
     OR to_regprocedure('private.androiddb_v0_require_admin(text)') IS NULL
     OR to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NULL
     OR to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NULL THEN
    RAISE EXCEPTION 'STOP: required DB044/045 schema object or RPC missing';
  END IF;

  SELECT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='stardesk_v0_runtime') INTO v_runtime;
  IF NOT v_runtime THEN RAISE EXCEPTION 'STOP: runtime role stardesk_v0_runtime is missing'; END IF;

  SELECT count(*) INTO v_owner_tables
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='androiddb_v0' AND c.relkind IN ('r','p')
    AND c.relname IN ('owner_pc_assignments','owner_fee_policies','owner_pc_revenue_ledger','owner_claim_requests','owner_audit_events');

  IF v_owner_tables NOT IN (0,5) THEN
    RAISE EXCEPTION 'STOP: partial Owner Pro schema detected (% of 5 tables). Audit before retry.',v_owner_tables;
  END IF;
  IF v_owner_tables=5 THEN
    RAISE EXCEPTION 'STOP: all Owner Pro tables already exist. Run postflight; do not blindly reapply.';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname='androiddb_v0_owner_revenue_after_coin_billing' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'STOP: Owner Pro revenue trigger already exists but tables are absent';
  END IF;

  RAISE NOTICE 'PREFLIGHT PASS: DB044/045 native Coin baseline verified; Owner Pro schema not yet installed.';
END;
$owner_pro_deploy_preflight$;

SELECT current_database() AS database_name,current_user AS connected_role,
  (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE) AS schema_version,
  (SELECT source_ref FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE) AS source_ref,
  (SELECT coin_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE) AS coin_scale,
  (SELECT coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE) AS coin_price_rupiah,
  now() AS checked_at;
