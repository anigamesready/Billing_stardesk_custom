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
-- The older focused Coin fixture has a smaller organizations table than the full Termux install.
-- Add the production organization hierarchy columns so Reseller tenancy can be exercised.
ALTER TABLE public.organizations
  ADD COLUMN IF NOT EXISTS parent_org_id uuid,
  ADD COLUMN IF NOT EXISTS name text NOT NULL DEFAULT 'Fixture Owner',
  ADD COLUMN IF NOT EXISTS slug text NOT NULL DEFAULT 'fixture-owner',
  ADD COLUMN IF NOT EXISTS kind text NOT NULL DEFAULT 'owner',
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'active';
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


-- The focused Coin fixture omits the optional creator audit reference from rental_accounts.
ALTER TABLE androiddb_v0.rental_accounts ADD COLUMN IF NOT EXISTS created_by uuid;
ALTER TABLE androiddb_v0.rental_accounts ALTER COLUMN id SET DEFAULT gen_random_uuid();
ALTER TABLE androiddb_v0.rental_accounts ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT clock_timestamp();
ALTER TABLE androiddb_v0.rental_accounts ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT clock_timestamp();
-- The isolated 031–036 fixture omits the operational Coin audit table used by production RPCs.
CREATE TABLE IF NOT EXISTS androiddb_v0.audit_events(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  actor_family text NOT NULL,
  actor_id text,
  event_name text NOT NULL,
  target_id text,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
-- End-to-end transaction fixture: exercise the same Owner/Admin and RESELLER_ADMIN RPCs
-- used by the two Android screens. Authentication is scoped by fixture tokens, not bypassed
-- inside the actual Reseller business functions.
ALTER TABLE public.billing_control_accounts
  ADD COLUMN IF NOT EXISTS password_hash text,
  ADD COLUMN IF NOT EXISTS failed_attempts integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS locked_until timestamptz,
  ADD COLUMN IF NOT EXISTS must_change_password boolean NOT NULL DEFAULT false;
CREATE TABLE IF NOT EXISTS public.billing_control_sessions(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  billing_account_id uuid NOT NULL REFERENCES public.billing_control_accounts(id),
  token_hash text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  revoked_at timestamptz,
  refresh_token_hash text UNIQUE,
  refresh_expires_at timestamptz
);
CREATE OR REPLACE FUNCTION private.billing_account_by_token(p_token text)
RETURNS public.billing_control_accounts
LANGUAGE sql STABLE
AS $fixture$
  SELECT a FROM public.billing_control_accounts a WHERE a.username=p_token
$fixture$;

DO $reseller_e2e$
DECLARE
  admin_row public.admin_accounts%ROWTYPE;
  owner_org uuid;
  reseller_org uuid:=gen_random_uuid();
  reseller_account uuid:=gen_random_uuid();
  reseller_user uuid:=gen_random_uuid();
  member_result jsonb;
  stock_result jsonb;
  approve_result jsonb;
  sale_result jsonb;
  topup_result jsonb;
  context_result jsonb;
  claim_result jsonb;
  claim_action jsonb;
  summary_result jsonb;
  rows_result jsonb;
  history_result jsonb;
  admin_token text;
  reseller_token text:='fixture-reseller-token';
  report_id uuid;
  member_id uuid;
  topup_id uuid;
  stock_order_id uuid;
  claim_id uuid;
  bal numeric;
  stock_bal numeric;
  cnt integer;
BEGIN
  SELECT * INTO admin_row FROM public.admin_accounts ORDER BY id LIMIT 1;
  IF NOT FOUND OR admin_row.org_id IS NULL THEN
    RAISE EXCEPTION 'RESELLER_E2E_ADMIN_FIXTURE_MISSING';
  END IF;
  owner_org:=admin_row.org_id;
  admin_token:=admin_row.id::text;

  INSERT INTO public.organizations(id,parent_org_id,name,slug,kind,status)
  VALUES(reseller_org,owner_org,'Fixture Reseller','fixture-reseller-'||substr(reseller_org::text,1,8),'reseller','active');

  INSERT INTO public.billing_control_accounts(
    id,auth_user_id,username,role,org_id,status,display_name,password_hash,must_change_password
  ) VALUES(
    reseller_account,reseller_user,reseller_token,'RESELLER_ADMIN',reseller_org,
    'active','Fixture Reseller',extensions.crypt('Reseller-Password-2026',extensions.gen_salt('bf')),false
  );

  -- Verify Owner configuration flow from the new Admin "Reseller & Stok" menu.
  PERFORM api.androiddb_v0_admin_reseller_update_policy(
    admin_token,reseller_org,'FIXTURE-RS-01',20,7,1000,
    '[20,15,15,15,10,10,10,5,5,5]'::jsonb
  );

  context_result:=api.androiddb_v0_reseller_context(reseller_token);
  IF context_result->>'referral_code'<>'FIXTURE-RS-01'
     OR (context_result->>'stock_coin_balance')::numeric<>0 THEN
    RAISE EXCEPTION 'RESELLER_E2E_CONTEXT_FAILED:%',context_result;
  END IF;

  -- Verify the reseller creates a customer with immutable server-side attribution.
  member_result:=api.androiddb_v0_reseller_create_member(reseller_token,'RS-E2E-001','E2E Member');
  member_id:=(member_result->>'rental_account_id')::uuid;
  IF NOT EXISTS(
    SELECT 1 FROM androiddb_v0.reseller_member_attributions
    WHERE rental_account_id=member_id AND reseller_org_id=reseller_org AND owner_org_id=owner_org
  ) THEN RAISE EXCEPTION 'RESELLER_E2E_MEMBER_ATTRIBUTION_FAILED'; END IF;

  -- Verify stock order -> Admin approval -> FIFO stock lot credit.
  stock_result:=api.androiddb_v0_reseller_create_stock_order(
    reseller_token,500,'fixture-stock-order-001','BANK-REF-E2E-001'
  );
  stock_order_id:=(stock_result->>'order_id')::uuid;
  IF (stock_result->>'payable_rp')::bigint<>4000 OR stock_result->>'status'<>'pending' THEN
    RAISE EXCEPTION 'RESELLER_E2E_STOCK_ORDER_CALCULATION_FAILED:%',stock_result;
  END IF;
  approve_result:=api.androiddb_v0_admin_reseller_review_stock_order(
    admin_token,stock_order_id,true,'Fixture payment verified'
  );
  IF approve_result->>'status'<>'approved' THEN
    RAISE EXCEPTION 'RESELLER_E2E_STOCK_APPROVAL_FAILED:%',approve_result;
  END IF;

  -- Verify stock sale credits the existing Coin wallet/lot/ledger, deducts FIFO stock,
  -- records margin, and does not also generate referral commission.
  sale_result:=api.androiddb_v0_reseller_sell_coin(
    reseller_token,'RS-E2E-001',100,'fixture-reseller-sale-001'
  );
  IF (sale_result->>'retail_value_rp')::bigint<>1000
     OR (sale_result->>'stock_cost_rp')::bigint<>800
     OR (sale_result->>'gross_margin_rp')::bigint<>200 THEN
    RAISE EXCEPTION 'RESELLER_E2E_SALE_MARGIN_FAILED:%',sale_result;
  END IF;
  SELECT balance INTO bal FROM androiddb_v0.coin_wallets WHERE rental_account_id=member_id;
  SELECT balance INTO stock_bal FROM androiddb_v0.reseller_stock_wallets WHERE reseller_org_id=reseller_org;
  IF bal<>100 OR stock_bal<>400 THEN
    RAISE EXCEPTION 'RESELLER_E2E_STOCK_OR_CUSTOMER_WALLET_MISMATCH: customer %, stock %',bal,stock_bal;
  END IF;
  SELECT count(*) INTO cnt FROM androiddb_v0.reseller_commission_ledger WHERE reseller_org_id=reseller_org;
  IF cnt<>0 THEN RAISE EXCEPTION 'RESELLER_E2E_STOCK_SALE_DOUBLE_COMMISSION'; END IF;

  -- Verify a separate direct QRIS top-up earns the configured #1 referral commission.
  INSERT INTO androiddb_v0.coin_topup_orders(
    rental_account_id,amount_rupiah,coin_amount,expiry_days,payment_method,status,
    idempotency_key,expires_at
  ) VALUES(
    member_id,5000,500,7,'qris_static','pending','fixture-direct-topup-001',
    clock_timestamp()+interval '1 day'
  ) RETURNING id INTO topup_id;
  topup_result:=api.androiddb_v0_admin_approve_topup(admin_token,topup_id);
  IF topup_result->>'status'<>'approved' THEN
    RAISE EXCEPTION 'RESELLER_E2E_DIRECT_TOPUP_APPROVAL_FAILED:%',topup_result;
  END IF;
  SELECT count(*) INTO cnt FROM androiddb_v0.reseller_commission_ledger
  WHERE reseller_org_id=reseller_org AND source_order_id=topup_id
    AND topup_no=1 AND rate_percent=20 AND commission_amount_rp=1000;
  IF cnt<>1 THEN RAISE EXCEPTION 'RESELLER_E2E_DIRECT_TOPUP_COMMISSION_FAILED'; END IF;

  -- Mature the 24-hour hold in the fixture, then verify the claim workflow from both apps.
  UPDATE androiddb_v0.reseller_commission_ledger
  SET available_at=clock_timestamp()-interval '1 minute'
  WHERE source_order_id=topup_id;
  context_result:=api.androiddb_v0_reseller_context(reseller_token);
  IF (context_result->>'commission_available_rp')::bigint<>1000 THEN
    RAISE EXCEPTION 'RESELLER_E2E_COMMISSION_AVAILABLE_FAILED:%',context_result;
  END IF;
  claim_result:=api.androiddb_v0_reseller_claim_create(
    reseller_token,1000,'bank','BANK-TEST-123456'
  );
  claim_id:=(claim_result->>'claim_id')::uuid;
  IF claim_result->>'status'<>'pending' THEN
    RAISE EXCEPTION 'RESELLER_E2E_CLAIM_CREATE_FAILED:%',claim_result;
  END IF;
  claim_action:=api.androiddb_v0_admin_reseller_claim_action(
    admin_token,claim_id,'approve','Fixture approval',NULL
  );
  IF claim_action->>'status'<>'approved' THEN
    RAISE EXCEPTION 'RESELLER_E2E_CLAIM_APPROVAL_FAILED:%',claim_action;
  END IF;
  claim_action:=api.androiddb_v0_admin_reseller_claim_action(
    admin_token,claim_id,'paid','Fixture paid','BANK-TRANSFER-E2E-001'
  );
  IF claim_action->>'status'<>'paid' THEN
    RAISE EXCEPTION 'RESELLER_E2E_CLAIM_PAID_FAILED:%',claim_action;
  END IF;

  -- Verify every new report sheet returns the expected rows and owner-scoped totals.
  summary_result:=api.androiddb_v0_admin_reporting_summary(
    admin_token,clock_timestamp()-interval '1 day',clock_timestamp()+interval '1 day'
  );
  IF (summary_result->>'gross_collected_rp')::bigint<>5000
     OR (summary_result->>'reseller_stock_collected_rp')::bigint<>4000
     OR (summary_result->>'total_cash_collected_rp')::bigint<>9000
     OR (summary_result->>'coin_sold')::numeric<>600
     OR (summary_result->>'reseller_retail_sales_rp')::bigint<>1000
     OR (summary_result->>'reseller_gross_margin_rp')::bigint<>200 THEN
    RAISE EXCEPTION 'RESELLER_E2E_REPORT_SUMMARY_RECONCILIATION_FAILED:%',summary_result;
  END IF;

  FOR rows_result IN
    SELECT api.androiddb_v0_admin_reporting_rows(admin_token,sheet,
      clock_timestamp()-interval '1 day',clock_timestamp()+interval '1 day',500,0)
    FROM unnest(ARRAY[
      'users','sales','ledger','resellers','reseller_stock_orders',
      'reseller_commissions','claims','reseller_sales'
    ]) AS sheet
  LOOP
    IF rows_result->>'ok'<>'true' OR jsonb_typeof(rows_result->'rows')<>'array' THEN
      RAISE EXCEPTION 'RESELLER_E2E_REPORT_SHEET_FAILED:%',rows_result;
    END IF;
  END LOOP;

  history_result:=api.androiddb_v0_reseller_history(reseller_token,100);
  IF jsonb_array_length(history_result->'stock_orders')<>1
     OR jsonb_array_length(history_result->'sales')<>1
     OR jsonb_array_length(history_result->'commissions')<>1
     OR jsonb_array_length(history_result->'claims')<>1 THEN
    RAISE EXCEPTION 'RESELLER_E2E_RESELLER_HISTORY_FAILED:%',history_result;
  END IF;

  PERFORM api.androiddb_v0_admin_report_export_audit(
    admin_token,'reseller-e2e-fixture',
    clock_timestamp()-interval '1 day',clock_timestamp()+interval '1 day',
    '{"timezone":"Asia/Jakarta"}'::jsonb,
    '{"Data Reseller":1,"Penjualan Reseller":1,"Komisi Referral Reseller":1}'::jsonb,
    'reseller-e2e-fixture.xlsx',
    repeat('a',64)
  );
  SELECT id INTO report_id FROM androiddb_v0.report_export_audit
  WHERE report_scope='reseller-e2e-fixture' AND file_name='reseller-e2e-fixture.xlsx'
  ORDER BY created_at DESC LIMIT 1;
  IF report_id IS NULL THEN RAISE EXCEPTION 'RESELLER_E2E_EXPORT_AUDIT_FAILED'; END IF;

  RAISE NOTICE 'PASS: Reseller member, stock purchase/approval, FIFO transfer, direct referral commission, claim payout, Admin reports and export audit.';
END;
$reseller_e2e$;

\echo 'PASS: migration 037 adds isolated reseller/reporting tables, RLS, APIs, privileges and leaves native Coin Rp10 baseline intact.'
