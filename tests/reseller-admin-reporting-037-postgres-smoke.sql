\set ON_ERROR_STOP on

-- Disposable PostgreSQL smoke: run existing native Coin baseline, then additive Reseller/reporting migration.
\i tests/stardesk-native-coin-036-postgres-smoke.sql
-- Runtime/login roles are created by the full deployment bootstrap; this compact
-- fixture recreates their identities so the privilege checks match production.
DO $fixture_roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='stardesk_v0_runtime') THEN
    CREATE ROLE stardesk_v0_runtime NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='stardesk_v0_login') THEN
    CREATE ROLE stardesk_v0_login NOLOGIN;
  END IF;
END;
$fixture_roles$;

-- The compact native-Coin fixture intentionally omits the existing Billing Control
-- identity family. Production has it via migrations 002/004; create a structural
-- test double here so 037 FK/function signatures can be compiled without loading
-- the unrelated legacy rental API or any real credential data.
CREATE TABLE IF NOT EXISTS public.billing_control_accounts(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id),
  username text NOT NULL DEFAULT 'fixture-reseller',
  display_name text,
  role text NOT NULL DEFAULT 'RESELLER_ADMIN',
  status text NOT NULL DEFAULT 'active',
  auth_user_id uuid
);
CREATE OR REPLACE FUNCTION private.billing_account_by_token(p_token text)
RETURNS public.billing_control_accounts
LANGUAGE sql
STABLE
AS $fixture$
  SELECT a FROM public.billing_control_accounts a WHERE false
$fixture$;

\echo 'Applying additive Reseller and Admin Reporting migration 037'
\i backend/android-db/migrations/037_reseller_admin_reporting.sql

DO $reseller_reporting_contract$
DECLARE
  t text;
  required_tables text[]:=ARRAY[
    'reseller_profiles','reseller_commission_tiers','reseller_member_attributions',
    'reseller_stock_wallets','reseller_stock_orders','reseller_stock_lots',
    'reseller_stock_ledger','reseller_sales','reseller_commission_ledger',
    'reseller_claim_requests','reseller_audit_events','report_export_audit'
  ];
BEGIN
  FOREACH t IN ARRAY required_tables LOOP
    IF to_regclass('androiddb_v0.'||t) IS NULL THEN
      RAISE EXCEPTION 'RESELLER_REPORTING_TABLE_MISSING: %',t;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM pg_class c
      JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE n.nspname='androiddb_v0' AND c.relname=t AND c.relrowsecurity
    ) THEN
      RAISE EXCEPTION 'RESELLER_REPORTING_RLS_NOT_ENABLED: %',t;
    END IF;
  END LOOP;

  IF to_regprocedure('api.androiddb_v0_reseller_context(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_reseller_create_member(text,text,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_reseller_create_stock_order(text,numeric,text,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_reseller_sell_coin(text,text,numeric,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_reseller_claim_create(text,bigint,text,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_reseller_profiles(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_reseller_claim_action(text,uuid,text,text,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_reporting_summary(text,timestamptz,timestamptz)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_report_export_audit(text,text,timestamptz,timestamptz,jsonb,jsonb,text,text)') IS NULL THEN
    RAISE EXCEPTION 'RESELLER_REPORTING_RPC_MISSING';
  END IF;

  IF NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_reseller_sell_coin(text,text,numeric,text)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'RESELLER_RUNTIME_RPC_GRANT_MISSING';
  END IF;

  IF has_table_privilege('stardesk_v0_runtime','androiddb_v0.reseller_stock_wallets','SELECT')
     OR has_table_privilege('stardesk_v0_login','androiddb_v0.reseller_stock_wallets','SELECT') THEN
    RAISE EXCEPTION 'RESELLER_TABLE_MUST_NOT_BE_DIRECTLY_EXPOSED';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint c
    JOIN pg_class r ON r.oid=c.conrelid
    JOIN pg_namespace n ON n.oid=r.relnamespace
    WHERE n.nspname='androiddb_v0' AND r.relname='coin_topup_orders'
      AND pg_get_constraintdef(c.oid) LIKE '%reseller_stock%'
  ) THEN
    RAISE EXCEPTION 'COIN_TOPUP_RESELLER_STOCK_CHANNEL_NOT_ALLOWED';
  END IF;

  IF (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton)
       <>'androiddb_v0_037_reseller_admin_reporting' THEN
    RAISE EXCEPTION 'RESELLER_REPORTING_SCHEMA_MARKER_NOT_UPDATED';
  END IF;

  IF (SELECT coin_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)<>1
     OR (SELECT coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)<>10 THEN
    RAISE EXCEPTION 'NATIVE_COIN_RP10_BASELINE_WAS_CHANGED';
  END IF;
END;
$reseller_reporting_contract$;

\echo 'PASS: migration 037 adds isolated reseller/reporting tables, RLS, APIs, privileges and leaves native Coin Rp10 baseline intact.'
