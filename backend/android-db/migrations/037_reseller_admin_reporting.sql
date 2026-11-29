-- StarDesk Custom 037: Reseller Coin stock, sales margin, referral commission and Admin reporting.
-- Additive to the native Coin (1 Coin = Rp10) baseline. Does not touch legacy public rental timer data.
BEGIN;

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_profiles (
  reseller_org_id uuid PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  referral_code text NOT NULL UNIQUE CHECK (referral_code ~ '^[A-Z0-9_-]{4,24}$'),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','suspended','closed')),
  stock_discount_percent numeric(5,2) NOT NULL DEFAULT 0 CHECK (stock_discount_percent BETWEEN 0 AND 40),
  customer_coin_expiry_days integer NOT NULL DEFAULT 30 CHECK (customer_coin_expiry_days BETWEEN 3 AND 30),
  minimum_claim_rp bigint NOT NULL DEFAULT 50000 CHECK (minimum_claim_rp >= 0),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  created_by uuid
);
CREATE INDEX IF NOT EXISTS androiddb_v0_reseller_profiles_owner_idx
  ON androiddb_v0.reseller_profiles(owner_org_id,status);

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_commission_tiers (
  reseller_org_id uuid NOT NULL REFERENCES androiddb_v0.reseller_profiles(reseller_org_id) ON DELETE CASCADE,
  topup_no smallint NOT NULL CHECK (topup_no BETWEEN 1 AND 10),
  rate_percent numeric(5,2) NOT NULL DEFAULT 0 CHECK (rate_percent BETWEEN 0 AND 50),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(reseller_org_id,topup_no)
);

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_member_attributions (
  rental_account_id uuid PRIMARY KEY REFERENCES androiddb_v0.rental_accounts(id) ON DELETE RESTRICT,
  reseller_org_id uuid NOT NULL REFERENCES androiddb_v0.reseller_profiles(reseller_org_id) ON DELETE RESTRICT,
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  referral_code_snapshot text NOT NULL,
  created_by_billing_account_id uuid NOT NULL REFERENCES public.billing_control_accounts(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_reseller_attribution_org_idx
  ON androiddb_v0.reseller_member_attributions(reseller_org_id,created_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_stock_wallets (
  reseller_org_id uuid PRIMARY KEY REFERENCES androiddb_v0.reseller_profiles(reseller_org_id) ON DELETE CASCADE,
  balance numeric(18,8) NOT NULL DEFAULT 0 CHECK (balance >= 0),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_stock_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reseller_org_id uuid NOT NULL REFERENCES androiddb_v0.reseller_profiles(reseller_org_id) ON DELETE RESTRICT,
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  coin_amount numeric(18,8) NOT NULL CHECK (coin_amount > 0 AND coin_amount <= 10000000),
  retail_value_rp bigint NOT NULL CHECK (retail_value_rp > 0),
  discount_percent numeric(5,2) NOT NULL CHECK (discount_percent BETWEEN 0 AND 40),
  payable_rp bigint NOT NULL CHECK (payable_rp > 0),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected','cancelled')),
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 8 AND 128),
  payment_reference text,
  created_by_billing_account_id uuid NOT NULL REFERENCES public.billing_control_accounts(id) ON DELETE RESTRICT,
  reviewed_by uuid,
  reviewed_at timestamptz,
  review_note text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(reseller_org_id,idempotency_key)
);
CREATE INDEX IF NOT EXISTS androiddb_v0_reseller_stock_orders_queue_idx
  ON androiddb_v0.reseller_stock_orders(owner_org_id,status,created_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_stock_lots (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reseller_org_id uuid NOT NULL REFERENCES androiddb_v0.reseller_profiles(reseller_org_id) ON DELETE RESTRICT,
  source_order_id uuid NOT NULL UNIQUE REFERENCES androiddb_v0.reseller_stock_orders(id) ON DELETE RESTRICT,
  original_coin numeric(18,8) NOT NULL CHECK (original_coin > 0),
  remaining_coin numeric(18,8) NOT NULL CHECK (remaining_coin >= 0 AND remaining_coin <= original_coin),
  unit_cost_rp_per_coin numeric(18,8) NOT NULL CHECK (unit_cost_rp_per_coin >= 0),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_reseller_stock_lots_fifo_idx
  ON androiddb_v0.reseller_stock_lots(reseller_org_id,created_at,id)
  WHERE remaining_coin > 0;

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_stock_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reseller_org_id uuid NOT NULL REFERENCES androiddb_v0.reseller_profiles(reseller_org_id) ON DELETE RESTRICT,
  event_type text NOT NULL CHECK (event_type IN ('stock_credit','sale_debit','admin_adjustment','reversal')),
  amount_coin numeric(18,8) NOT NULL CHECK (amount_coin > 0),
  balance_after numeric(18,8) NOT NULL CHECK (balance_after >= 0),
  value_rp bigint NOT NULL DEFAULT 0 CHECK (value_rp >= 0),
  reference_type text NOT NULL,
  reference_id text NOT NULL,
  idempotency_key text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_reseller_stock_ledger_recent_idx
  ON androiddb_v0.reseller_stock_ledger(reseller_org_id,created_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_sales (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reseller_org_id uuid NOT NULL REFERENCES androiddb_v0.reseller_profiles(reseller_org_id) ON DELETE RESTRICT,
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id) ON DELETE RESTRICT,
  coin_topup_order_id uuid NOT NULL UNIQUE REFERENCES androiddb_v0.coin_topup_orders(id) ON DELETE RESTRICT,
  coin_amount numeric(18,8) NOT NULL CHECK (coin_amount > 0),
  retail_value_rp bigint NOT NULL CHECK (retail_value_rp > 0),
  allocated_stock_cost_rp bigint NOT NULL CHECK (allocated_stock_cost_rp >= 0),
  gross_margin_rp bigint NOT NULL,
  idempotency_key text NOT NULL UNIQUE,
  created_by_billing_account_id uuid NOT NULL REFERENCES public.billing_control_accounts(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK (gross_margin_rp = retail_value_rp - allocated_stock_cost_rp)
);
CREATE INDEX IF NOT EXISTS androiddb_v0_reseller_sales_recent_idx
  ON androiddb_v0.reseller_sales(reseller_org_id,created_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_commission_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reseller_org_id uuid NOT NULL REFERENCES androiddb_v0.reseller_profiles(reseller_org_id) ON DELETE RESTRICT,
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id) ON DELETE RESTRICT,
  source_order_id uuid NOT NULL UNIQUE REFERENCES androiddb_v0.coin_topup_orders(id) ON DELETE RESTRICT,
  topup_no smallint NOT NULL CHECK (topup_no BETWEEN 1 AND 10),
  base_amount_rp bigint NOT NULL CHECK (base_amount_rp > 0),
  rate_percent numeric(5,2) NOT NULL CHECK (rate_percent BETWEEN 0 AND 50),
  commission_amount_rp bigint NOT NULL CHECK (commission_amount_rp >= 0),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','available','reversed')),
  available_at timestamptz NOT NULL,
  reversal_of uuid REFERENCES androiddb_v0.reseller_commission_ledger(id) ON DELETE RESTRICT,
  reversal_reason text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(reseller_org_id,rental_account_id,topup_no)
);
CREATE INDEX IF NOT EXISTS androiddb_v0_reseller_commission_recent_idx
  ON androiddb_v0.reseller_commission_ledger(reseller_org_id,created_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_claim_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reseller_org_id uuid NOT NULL REFERENCES androiddb_v0.reseller_profiles(reseller_org_id) ON DELETE RESTRICT,
  amount_rp bigint NOT NULL CHECK (amount_rp > 0),
  payout_method text NOT NULL CHECK (payout_method IN ('bank','ewallet')),
  payout_destination text NOT NULL CHECK (length(btrim(payout_destination)) BETWEEN 4 AND 120),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','paid','rejected','cancelled')),
  requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  reviewed_by uuid,
  reviewed_at timestamptz,
  paid_at timestamptz,
  payout_reference text,
  admin_note text
);
CREATE INDEX IF NOT EXISTS androiddb_v0_reseller_claim_queue_idx
  ON androiddb_v0.reseller_claim_requests(status,requested_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_reseller_claim_owner_idx
  ON androiddb_v0.reseller_claim_requests(reseller_org_id,requested_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.reseller_audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reseller_org_id uuid NOT NULL REFERENCES androiddb_v0.reseller_profiles(reseller_org_id) ON DELETE RESTRICT,
  actor_type text NOT NULL CHECK (actor_type IN ('reseller','admin','system')),
  actor_id uuid,
  action text NOT NULL,
  target_type text,
  target_id text,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_reseller_audit_recent_idx
  ON androiddb_v0.reseller_audit_events(reseller_org_id,created_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.report_export_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  generated_by uuid NOT NULL,
  report_scope text NOT NULL,
  period_from timestamptz,
  period_to timestamptz,
  timezone text NOT NULL DEFAULT 'Asia/Jakarta',
  filters jsonb NOT NULL DEFAULT '{}'::jsonb,
  row_counts jsonb NOT NULL DEFAULT '{}'::jsonb,
  file_name text NOT NULL,
  sha256 text CHECK (sha256 IS NULL OR sha256 ~ '^[0-9a-f]{64}$'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_report_export_audit_recent_idx
  ON androiddb_v0.report_export_audit(owner_org_id,created_at DESC);

ALTER TABLE androiddb_v0.reseller_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.reseller_commission_tiers ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.reseller_member_attributions ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.reseller_stock_wallets ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.reseller_stock_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.reseller_stock_lots ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.reseller_stock_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.reseller_sales ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.reseller_commission_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.reseller_claim_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.reseller_audit_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.report_export_audit ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
  androiddb_v0.reseller_profiles,
  androiddb_v0.reseller_commission_tiers,
  androiddb_v0.reseller_member_attributions,
  androiddb_v0.reseller_stock_wallets,
  androiddb_v0.reseller_stock_orders,
  androiddb_v0.reseller_stock_lots,
  androiddb_v0.reseller_stock_ledger,
  androiddb_v0.reseller_sales,
  androiddb_v0.reseller_commission_ledger,
  androiddb_v0.reseller_claim_requests,
  androiddb_v0.reseller_audit_events,
  androiddb_v0.report_export_audit
FROM PUBLIC,stardesk_v0_runtime,stardesk_v0_login;

-- Migration 036 stores Coin natively (1 Coin = Rp10). Keep the old Qris path
-- and add a distinct internal stock-transfer marker for reseller-originated orders.
ALTER TABLE androiddb_v0.coin_topup_orders
  DROP CONSTRAINT IF EXISTS coin_topup_orders_payment_method_check;
ALTER TABLE androiddb_v0.coin_topup_orders
  ADD CONSTRAINT coin_topup_orders_payment_method_check
  CHECK (payment_method IN ('qris_static','reseller_stock'));

CREATE OR REPLACE FUNCTION private.androiddb_v0_require_reseller(p_session_token text)
RETURNS public.billing_control_accounts
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','private','androiddb_v0','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  o public.organizations%ROWTYPE;
  p androiddb_v0.reseller_profiles%ROWTYPE;
BEGIN
  a:=private.billing_account_by_token(p_session_token);
  IF a.role<>'RESELLER_ADMIN' THEN RAISE EXCEPTION 'RESELLER_ROLE_REQUIRED'; END IF;
  SELECT * INTO o FROM public.organizations WHERE id=a.org_id AND status='active';
  IF NOT FOUND OR o.kind<>'reseller' OR o.parent_org_id IS NULL THEN
    RAISE EXCEPTION 'RESELLER_ORGANIZATION_INVALID';
  END IF;
  SELECT * INTO p FROM androiddb_v0.reseller_profiles
    WHERE reseller_org_id=a.org_id AND owner_org_id=o.parent_org_id AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'RESELLER_NOT_CONFIGURED_BY_ADMIN'; END IF;
  RETURN a;
END;
$function$;

CREATE OR REPLACE FUNCTION private.androiddb_v0_reseller_seed_tiers()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
BEGIN
  INSERT INTO androiddb_v0.reseller_commission_tiers(reseller_org_id,topup_no,rate_percent)
  SELECT NEW.reseller_org_id,n,
    CASE WHEN n=1 THEN 20 WHEN n BETWEEN 2 AND 4 THEN 15
         WHEN n BETWEEN 5 AND 7 THEN 10 ELSE 5 END
  FROM generate_series(1,10) n
  ON CONFLICT(reseller_org_id,topup_no) DO NOTHING;
  INSERT INTO androiddb_v0.reseller_stock_wallets(reseller_org_id,balance)
  VALUES(NEW.reseller_org_id,0)
  ON CONFLICT(reseller_org_id) DO NOTHING;
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS androiddb_v0_reseller_profile_seed ON androiddb_v0.reseller_profiles;
CREATE TRIGGER androiddb_v0_reseller_profile_seed
AFTER INSERT ON androiddb_v0.reseller_profiles
FOR EACH ROW EXECUTE FUNCTION private.androiddb_v0_reseller_seed_tiers();

CREATE OR REPLACE FUNCTION private.androiddb_v0_reseller_commission_on_topup()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  attribution androiddb_v0.reseller_member_attributions%ROWTYPE;
  v_topup_no integer;
  v_rate numeric(5,2);
  v_commission bigint;
BEGIN
  IF NEW.status<>'approved' OR OLD.status='approved'
     OR NEW.payment_method<>'qris_static' THEN
    RETURN NEW;
  END IF;

  SELECT * INTO attribution FROM androiddb_v0.reseller_member_attributions
  WHERE rental_account_id=NEW.rental_account_id;
  IF NOT FOUND THEN RETURN NEW; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.rental_account_id::text,0));
  SELECT count(*) INTO v_topup_no
  FROM androiddb_v0.coin_topup_orders
  WHERE rental_account_id=NEW.rental_account_id
    AND payment_method='qris_static' AND status='approved';

  IF v_topup_no>10 THEN RETURN NEW; END IF;
  SELECT coalesce(rate_percent,0) INTO v_rate
  FROM androiddb_v0.reseller_commission_tiers
  WHERE reseller_org_id=attribution.reseller_org_id AND topup_no=v_topup_no;

  v_commission:=round(NEW.amount_rupiah::numeric*coalesce(v_rate,0)/100)::bigint;
  INSERT INTO androiddb_v0.reseller_commission_ledger(
    reseller_org_id,rental_account_id,source_order_id,topup_no,
    base_amount_rp,rate_percent,commission_amount_rp,status,available_at
  ) VALUES (
    attribution.reseller_org_id,NEW.rental_account_id,NEW.id,v_topup_no,
    NEW.amount_rupiah,v_rate,v_commission,'pending',clock_timestamp()+interval '24 hours'
  )
  ON CONFLICT(source_order_id) DO NOTHING;

  INSERT INTO androiddb_v0.reseller_audit_events(
    reseller_org_id,actor_type,action,target_type,target_id,payload
  ) VALUES (
    attribution.reseller_org_id,'system','commission_created','coin_topup_order',NEW.id::text,
    jsonb_build_object('topup_no',v_topup_no,'rate_percent',v_rate,'commission_rp',v_commission)
  );
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS androiddb_v0_reseller_commission_after_topup ON androiddb_v0.coin_topup_orders;
CREATE TRIGGER androiddb_v0_reseller_commission_after_topup
AFTER UPDATE OF status ON androiddb_v0.coin_topup_orders
FOR EACH ROW EXECUTE FUNCTION private.androiddb_v0_reseller_commission_on_topup();

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_reseller_profiles(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  RETURN jsonb_build_object(
    'ok',true,
    'profiles',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'reseller_org_id',p.reseller_org_id,'owner_org_id',p.owner_org_id,
        'reseller_name',o.name,'reseller_slug',o.slug,'referral_code',p.referral_code,
        'status',p.status,'stock_discount_percent',p.stock_discount_percent,
        'customer_coin_expiry_days',p.customer_coin_expiry_days,
        'minimum_claim_rp',p.minimum_claim_rp,
        'stock_balance',coalesce(w.balance,0),
        'rates',coalesce((SELECT jsonb_agg(t.rate_percent ORDER BY t.topup_no)
                          FROM androiddb_v0.reseller_commission_tiers t
                          WHERE t.reseller_org_id=p.reseller_org_id),'[]'::jsonb)
      ) ORDER BY o.name)
      FROM androiddb_v0.reseller_profiles p
      JOIN public.organizations o ON o.id=p.reseller_org_id
      LEFT JOIN androiddb_v0.reseller_stock_wallets w ON w.reseller_org_id=p.reseller_org_id
      WHERE p.owner_org_id=a.org_id
    ),'[]'::jsonb),
    'available_organizations',coalesce((
      SELECT jsonb_agg(jsonb_build_object('id',o.id,'name',o.name,'slug',o.slug)
                       ORDER BY o.name)
      FROM public.organizations o
      WHERE o.parent_org_id=a.org_id AND o.kind='reseller' AND o.status='active'
        AND NOT EXISTS(SELECT 1 FROM androiddb_v0.reseller_profiles p WHERE p.reseller_org_id=o.id)
    ),'[]'::jsonb)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_reseller_update_policy(
  p_session_token text,p_reseller_org_id uuid,p_referral_code text,
  p_stock_discount_percent numeric,p_customer_coin_expiry_days integer,
  p_minimum_claim_rp bigint,p_tier_rates jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  org_row public.organizations%ROWTYPE;
  code text:=upper(trim(coalesce(p_referral_code,'')));
  v_rate numeric;
  i integer:=0;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO org_row FROM public.organizations
    WHERE id=p_reseller_org_id AND parent_org_id=a.org_id AND kind='reseller' AND status='active'
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'RESELLER_ORG_NOT_FOUND'; END IF;
  IF code='' THEN
    code:='AGR-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
  END IF;
  IF code !~ '^[A-Z0-9_-]{4,24}$' THEN RAISE EXCEPTION 'RESELLER_CODE_INVALID'; END IF;
  IF coalesce(p_stock_discount_percent,0)<0 OR p_stock_discount_percent>40 THEN
    RAISE EXCEPTION 'RESELLER_DISCOUNT_INVALID';
  END IF;
  IF p_customer_coin_expiry_days NOT BETWEEN 3 AND 30 THEN
    RAISE EXCEPTION 'RESELLER_COIN_EXPIRY_INVALID';
  END IF;
  IF coalesce(p_minimum_claim_rp,0)<0 THEN RAISE EXCEPTION 'RESELLER_MIN_CLAIM_INVALID'; END IF;
  IF jsonb_typeof(p_tier_rates)<>'array' OR jsonb_array_length(p_tier_rates)<>10 THEN
    RAISE EXCEPTION 'RESELLER_TIER_RATES_REQUIRE_TEN_ITEMS';
  END IF;

  INSERT INTO androiddb_v0.reseller_profiles(
    reseller_org_id,owner_org_id,referral_code,stock_discount_percent,
    customer_coin_expiry_days,minimum_claim_rp,created_by
  ) VALUES (
    p_reseller_org_id,a.org_id,code,coalesce(p_stock_discount_percent,0),
    p_customer_coin_expiry_days,coalesce(p_minimum_claim_rp,50000),a.auth_user_id
  )
  ON CONFLICT(reseller_org_id) DO UPDATE SET
    referral_code=EXCLUDED.referral_code,
    stock_discount_percent=EXCLUDED.stock_discount_percent,
    customer_coin_expiry_days=EXCLUDED.customer_coin_expiry_days,
    minimum_claim_rp=EXCLUDED.minimum_claim_rp,
    updated_at=clock_timestamp();

  FOR v_rate IN SELECT value::text::numeric FROM jsonb_array_elements(p_tier_rates)
  LOOP
    i:=i+1;
    IF v_rate<0 OR v_rate>50 THEN RAISE EXCEPTION 'RESELLER_TIER_RATE_INVALID'; END IF;
    UPDATE androiddb_v0.reseller_commission_tiers
      SET rate_percent=v_rate,updated_at=clock_timestamp()
      WHERE reseller_org_id=p_reseller_org_id AND topup_no=i;
  END LOOP;

  INSERT INTO androiddb_v0.reseller_audit_events(
    reseller_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES (
    p_reseller_org_id,'admin',a.auth_user_id,'reseller_policy_updated',
    'reseller_profile',p_reseller_org_id::text,
    jsonb_build_object('referral_code',code,'stock_discount_percent',p_stock_discount_percent,
      'customer_coin_expiry_days',p_customer_coin_expiry_days,'minimum_claim_rp',p_minimum_claim_rp,
      'tier_rates',p_tier_rates)
  );
  RETURN jsonb_build_object('ok',true,'reseller_org_id',p_reseller_org_id,'referral_code',code);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_reseller_context(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  p androiddb_v0.reseller_profiles%ROWTYPE;
  stock numeric(18,8);
  total_commission bigint;
  pending_commission bigint;
  available_commission bigint;
  reserved_claim bigint;
  paid_claim bigint;
  sales_margin bigint;
BEGIN
  a:=private.androiddb_v0_require_reseller(p_session_token);
  SELECT * INTO p FROM androiddb_v0.reseller_profiles WHERE reseller_org_id=a.org_id;
  INSERT INTO androiddb_v0.reseller_stock_wallets(reseller_org_id,balance)
    VALUES(a.org_id,0) ON CONFLICT(reseller_org_id) DO NOTHING;
  UPDATE androiddb_v0.reseller_commission_ledger
    SET status='available'
    WHERE reseller_org_id=a.org_id AND status='pending' AND available_at<=clock_timestamp();

  SELECT balance INTO stock FROM androiddb_v0.reseller_stock_wallets WHERE reseller_org_id=a.org_id;
  SELECT coalesce(sum(commission_amount_rp) FILTER(WHERE status<>'reversed'),0),
         coalesce(sum(commission_amount_rp) FILTER(WHERE status='pending'),0),
         coalesce(sum(commission_amount_rp) FILTER(WHERE status='available'),0)
    INTO total_commission,pending_commission,available_commission
  FROM androiddb_v0.reseller_commission_ledger
  WHERE reseller_org_id=a.org_id AND reversal_of IS NULL;
  SELECT coalesce(sum(amount_rp),0) INTO reserved_claim
  FROM androiddb_v0.reseller_claim_requests
  WHERE reseller_org_id=a.org_id AND status IN ('pending','approved');
  SELECT coalesce(sum(amount_rp),0) INTO paid_claim
  FROM androiddb_v0.reseller_claim_requests
  WHERE reseller_org_id=a.org_id AND status='paid';
  SELECT coalesce(sum(gross_margin_rp),0) INTO sales_margin
  FROM androiddb_v0.reseller_sales WHERE reseller_org_id=a.org_id;

  RETURN jsonb_build_object('ok',true,'username',a.username,'display_name',a.display_name,
    'reseller_org_id',a.org_id,'owner_org_id',p.owner_org_id,'referral_code',p.referral_code,
    'stock_discount_percent',p.stock_discount_percent,'customer_coin_expiry_days',p.customer_coin_expiry_days,
    'stock_coin_balance',coalesce(stock,0),
    'commission_total_rp',total_commission,'commission_pending_rp',pending_commission,
    'commission_available_rp',greatest(0,available_commission-reserved_claim-paid_claim),
    'claim_reserved_rp',reserved_claim,'commission_paid_rp',paid_claim,
    'stock_sales_margin_rp',sales_margin,'minimum_claim_rp',p.minimum_claim_rp);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_reseller_create_member(
  p_session_token text,p_code text,p_client_label text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  p androiddb_v0.reseller_profiles%ROWTYPE;
  v_code text:=upper(trim(coalesce(p_code,'')));
  v_label text:=trim(coalesce(p_client_label,''));
  member_id uuid;
BEGIN
  a:=private.androiddb_v0_require_reseller(p_session_token);
  SELECT * INTO p FROM androiddb_v0.reseller_profiles WHERE reseller_org_id=a.org_id;
  IF v_code !~ '^[A-Z0-9_-]{3,40}$' THEN RAISE EXCEPTION 'RENTAL_CODE_INVALID'; END IF;
  IF length(v_label)>120 THEN RAISE EXCEPTION 'MEMBER_LABEL_TOO_LONG'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_code,0));
  INSERT INTO androiddb_v0.rental_accounts(org_id,code,client_label,status,created_by)
  VALUES(p.owner_org_id,v_code,coalesce(nullif(v_label,''),v_code),'active',a.id)
  RETURNING id INTO member_id;
  INSERT INTO androiddb_v0.reseller_member_attributions(
    rental_account_id,reseller_org_id,owner_org_id,referral_code_snapshot,created_by_billing_account_id
  ) VALUES(member_id,a.org_id,p.owner_org_id,p.referral_code,a.id);
  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
  VALUES(member_id) ON CONFLICT(rental_account_id) DO NOTHING;
  INSERT INTO androiddb_v0.reseller_audit_events(
    reseller_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(a.org_id,'reseller',a.id,'member_created','rental_account',member_id::text,
    jsonb_build_object('member_code',v_code,'referral_code',p.referral_code));
  RETURN jsonb_build_object('ok',true,'rental_account_id',member_id,'code',v_code,
    'client_label',coalesce(nullif(v_label,''),v_code),'referral_code',p.referral_code,'status','active');
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'RENTAL_CODE_ALREADY_EXISTS';
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_reseller_members(p_session_token text,p_limit integer DEFAULT 200)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.billing_control_accounts%ROWTYPE; v_rows jsonb;
BEGIN
  a:=private.androiddb_v0_require_reseller(p_session_token);
  UPDATE androiddb_v0.reseller_commission_ledger SET status='available'
  WHERE reseller_org_id=a.org_id AND status='pending' AND available_at<=clock_timestamp();
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO v_rows
  FROM (
    SELECT r.id,r.code,r.client_label,r.status,r.created_at,
      coalesce(w.balance,0) AS coin_balance,
      count(c.id)::integer AS fee_transactions_used,
      greatest(0,10-count(c.id))::integer AS fee_transactions_remaining,
      coalesce(sum(c.commission_amount_rp),0)::bigint AS commission_earned_rp
    FROM androiddb_v0.reseller_member_attributions m
    JOIN androiddb_v0.rental_accounts r ON r.id=m.rental_account_id
    LEFT JOIN androiddb_v0.coin_wallets w ON w.rental_account_id=r.id
    LEFT JOIN androiddb_v0.reseller_commission_ledger c
      ON c.rental_account_id=r.id AND c.reversal_of IS NULL
    WHERE m.reseller_org_id=a.org_id
    GROUP BY r.id,r.code,r.client_label,r.status,r.created_at,w.balance
    ORDER BY r.created_at DESC LIMIT least(greatest(coalesce(p_limit,200),1),500)
  ) x;
  RETURN jsonb_build_object('ok',true,'members',v_rows);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_reseller_create_stock_order(
  p_session_token text,p_coin_amount numeric,p_idempotency_key text,p_payment_reference text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  p androiddb_v0.reseller_profiles%ROWTYPE;
  cfg androiddb_v0.coin_unit_config%ROWTYPE;
  existing androiddb_v0.reseller_stock_orders%ROWTYPE;
  retail bigint;
  payable bigint;
  order_id uuid;
BEGIN
  a:=private.androiddb_v0_require_reseller(p_session_token);
  IF p_coin_amount IS NULL OR p_coin_amount<=0 OR trunc(p_coin_amount)<>p_coin_amount OR p_coin_amount>10000000
     OR length(coalesce(p_idempotency_key,'')) NOT BETWEEN 8 AND 128
     OR length(coalesce(p_payment_reference,''))>120 THEN
    RAISE EXCEPTION 'RESELLER_STOCK_ORDER_INVALID';
  END IF;
  SELECT * INTO p FROM androiddb_v0.reseller_profiles WHERE reseller_org_id=a.org_id;
  SELECT * INTO cfg FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF cfg.coin_scale<>1 OR cfg.coin_price_rupiah<>10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_NATIVE_COIN_CONFIG_MISMATCH';
  END IF;
  SELECT * INTO existing FROM androiddb_v0.reseller_stock_orders
    WHERE reseller_org_id=a.org_id AND idempotency_key=p_idempotency_key;
  IF FOUND THEN
    IF existing.coin_amount<>p_coin_amount THEN RAISE EXCEPTION 'IDEMPOTENCY_KEY_REUSED_WITH_DIFFERENT_AMOUNT'; END IF;
    RETURN jsonb_build_object('ok',true,'idempotent',true,'order_id',existing.id,
      'coin_amount',existing.coin_amount,'retail_value_rp',existing.retail_value_rp,
      'payable_rp',existing.payable_rp,'status',existing.status);
  END IF;
  retail:=round(p_coin_amount*cfg.coin_price_rupiah)::bigint;
  payable:=round(retail*(100-p.stock_discount_percent)/100)::bigint;
  IF payable<=0 THEN RAISE EXCEPTION 'RESELLER_STOCK_PAYABLE_INVALID'; END IF;
  INSERT INTO androiddb_v0.reseller_stock_orders(
    reseller_org_id,owner_org_id,coin_amount,retail_value_rp,discount_percent,
    payable_rp,idempotency_key,payment_reference,created_by_billing_account_id
  ) VALUES(a.org_id,p.owner_org_id,p_coin_amount,retail,p.stock_discount_percent,
    payable,p_idempotency_key,nullif(trim(coalesce(p_payment_reference,'')),''),a.id)
  RETURNING id INTO order_id;
  INSERT INTO androiddb_v0.reseller_audit_events(
    reseller_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(a.org_id,'reseller',a.id,'stock_order_created','reseller_stock_order',order_id::text,
    jsonb_build_object('coin_amount',p_coin_amount,'payable_rp',payable,'discount_percent',p.stock_discount_percent));
  RETURN jsonb_build_object('ok',true,'order_id',order_id,'coin_amount',p_coin_amount,
    'retail_value_rp',retail,'discount_percent',p.stock_discount_percent,'payable_rp',payable,
    'status','pending','message','Menunggu verifikasi pembayaran oleh Admin.');
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_reseller_review_stock_order(
  p_session_token text,p_order_id uuid,p_approve boolean,p_note text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  o androiddb_v0.reseller_stock_orders%ROWTYPE;
  w androiddb_v0.reseller_stock_wallets%ROWTYPE;
  lot_id uuid;
  new_balance numeric(18,8);
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO o FROM androiddb_v0.reseller_stock_orders
    WHERE id=p_order_id AND owner_org_id=a.org_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'RESELLER_STOCK_ORDER_NOT_FOUND'; END IF;
  IF o.status='approved' THEN
    RETURN jsonb_build_object('ok',true,'idempotent',true,'status','approved','order_id',o.id);
  END IF;
  IF o.status<>'pending' THEN RAISE EXCEPTION 'RESELLER_STOCK_ORDER_NOT_PENDING'; END IF;
  IF p_approve THEN
    INSERT INTO androiddb_v0.reseller_stock_wallets(reseller_org_id,balance)
      VALUES(o.reseller_org_id,0) ON CONFLICT(reseller_org_id) DO NOTHING;
    SELECT * INTO w FROM androiddb_v0.reseller_stock_wallets
      WHERE reseller_org_id=o.reseller_org_id FOR UPDATE;
    new_balance:=w.balance+o.coin_amount;
    UPDATE androiddb_v0.reseller_stock_wallets SET balance=new_balance,updated_at=clock_timestamp()
      WHERE reseller_org_id=o.reseller_org_id;
    INSERT INTO androiddb_v0.reseller_stock_lots(
      reseller_org_id,source_order_id,original_coin,remaining_coin,unit_cost_rp_per_coin
    ) VALUES(o.reseller_org_id,o.id,o.coin_amount,o.coin_amount,
      o.payable_rp::numeric/o.coin_amount) RETURNING id INTO lot_id;
    INSERT INTO androiddb_v0.reseller_stock_ledger(
      reseller_org_id,event_type,amount_coin,balance_after,value_rp,reference_type,reference_id,idempotency_key
    ) VALUES(o.reseller_org_id,'stock_credit',o.coin_amount,new_balance,o.payable_rp,
      'reseller_stock_order',o.id::text,'reseller-stock-credit:'||o.id::text);
    UPDATE androiddb_v0.reseller_stock_orders
      SET status='approved',reviewed_by=a.auth_user_id,reviewed_at=clock_timestamp(),
          review_note=left(coalesce(p_note,''),500),updated_at=clock_timestamp()
    WHERE id=o.id;
  ELSE
    IF length(trim(coalesce(p_note,'')))<3 THEN RAISE EXCEPTION 'REJECTION_REASON_REQUIRED'; END IF;
    UPDATE androiddb_v0.reseller_stock_orders
      SET status='rejected',reviewed_by=a.auth_user_id,reviewed_at=clock_timestamp(),
          review_note=left(p_note,500),updated_at=clock_timestamp()
    WHERE id=o.id;
    new_balance:=coalesce((SELECT balance FROM androiddb_v0.reseller_stock_wallets
      WHERE reseller_org_id=o.reseller_org_id),0);
  END IF;
  INSERT INTO androiddb_v0.reseller_audit_events(
    reseller_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(o.reseller_org_id,'admin',a.auth_user_id,
    CASE WHEN p_approve THEN 'stock_order_approved' ELSE 'stock_order_rejected' END,
    'reseller_stock_order',o.id::text,jsonb_build_object('note',p_note,'payable_rp',o.payable_rp));
  RETURN jsonb_build_object('ok',true,'order_id',o.id,
    'status',CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
    'coin_balance',new_balance);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_reseller_sell_coin(
  p_session_token text,p_member_code text,p_coin_amount numeric,p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  p androiddb_v0.reseller_profiles%ROWTYPE;
  member androiddb_v0.rental_accounts%ROWTYPE;
  w androiddb_v0.reseller_stock_wallets%ROWTYPE;
  customer_wallet androiddb_v0.coin_wallets%ROWTYPE;
  lot androiddb_v0.reseller_stock_lots%ROWTYPE;
  cfg androiddb_v0.coin_unit_config%ROWTYPE;
  expiry_days integer;
  sale_id uuid;
  order_id uuid;
  stock_balance numeric(18,8);
  remaining numeric(18,8);
  take_coin numeric(18,8);
  cost numeric(18,8):=0;
  new_balance numeric(18,8);
  retail bigint;
  cost_rp bigint;
  v_code text:=upper(trim(coalesce(p_member_code,'')));
  old_sale androiddb_v0.reseller_sales%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_reseller(p_session_token);
  IF p_coin_amount IS NULL OR p_coin_amount<=0 OR trunc(p_coin_amount)<>p_coin_amount OR p_coin_amount>1000000
     OR length(coalesce(p_idempotency_key,'')) NOT BETWEEN 8 AND 128 THEN
    RAISE EXCEPTION 'RESELLER_SALE_INVALID';
  END IF;
  SELECT * INTO old_sale FROM androiddb_v0.reseller_sales
    WHERE reseller_org_id=a.org_id AND idempotency_key=p_idempotency_key;
  IF FOUND THEN
    IF old_sale.coin_amount<>p_coin_amount THEN RAISE EXCEPTION 'IDEMPOTENCY_KEY_REUSED_WITH_DIFFERENT_AMOUNT'; END IF;
    RETURN jsonb_build_object('ok',true,'idempotent',true,'sale_id',old_sale.id,
      'coin_amount',old_sale.coin_amount,'retail_value_rp',old_sale.retail_value_rp,
      'gross_margin_rp',old_sale.gross_margin_rp);
  END IF;
  SELECT * INTO p FROM androiddb_v0.reseller_profiles WHERE reseller_org_id=a.org_id;
  SELECT * INTO cfg FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF cfg.coin_scale<>1 OR cfg.coin_price_rupiah<>10 THEN RAISE EXCEPTION 'ANDROIDDB_V0_NATIVE_COIN_CONFIG_MISMATCH'; END IF;
  SELECT * INTO member FROM androiddb_v0.rental_accounts
    WHERE org_id=p.owner_org_id AND code=v_code AND status='active';
  IF NOT FOUND OR NOT EXISTS(
    SELECT 1 FROM androiddb_v0.reseller_member_attributions
    WHERE rental_account_id=member.id AND reseller_org_id=a.org_id
  ) THEN RAISE EXCEPTION 'RESELLER_MEMBER_NOT_FOUND_OR_NOT_OWNED'; END IF;

  INSERT INTO androiddb_v0.reseller_stock_wallets(reseller_org_id,balance)
    VALUES(a.org_id,0) ON CONFLICT(reseller_org_id) DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.reseller_stock_wallets
    WHERE reseller_org_id=a.org_id FOR UPDATE;
  IF w.balance<p_coin_amount THEN RAISE EXCEPTION 'RESELLER_STOCK_INSUFFICIENT'; END IF;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
    VALUES(member.id) ON CONFLICT(rental_account_id) DO NOTHING;
  SELECT * INTO customer_wallet FROM androiddb_v0.coin_wallets
    WHERE rental_account_id=member.id FOR UPDATE;
  PERFORM private.androiddb_v0_expire_wallet(customer_wallet.id);
  SELECT * INTO customer_wallet FROM androiddb_v0.coin_wallets
    WHERE id=customer_wallet.id FOR UPDATE;

  remaining:=p_coin_amount;
  FOR lot IN
    SELECT * FROM androiddb_v0.reseller_stock_lots
    WHERE reseller_org_id=a.org_id AND remaining_coin>0
    ORDER BY created_at,id FOR UPDATE
  LOOP
    EXIT WHEN remaining<=0;
    take_coin:=least(lot.remaining_coin,remaining);
    UPDATE androiddb_v0.reseller_stock_lots SET remaining_coin=remaining_coin-take_coin
      WHERE id=lot.id;
    cost:=cost+(take_coin*lot.unit_cost_rp_per_coin);
    remaining:=remaining-take_coin;
  END LOOP;
  IF remaining>0.00000001 THEN RAISE EXCEPTION 'RESELLER_STOCK_LOT_BALANCE_MISMATCH'; END IF;

  stock_balance:=w.balance-p_coin_amount;
  UPDATE androiddb_v0.reseller_stock_wallets SET balance=stock_balance,updated_at=clock_timestamp()
    WHERE reseller_org_id=a.org_id;
  retail:=round(p_coin_amount*cfg.coin_price_rupiah)::bigint;
  cost_rp:=round(cost)::bigint;
  IF cost_rp>retail THEN RAISE EXCEPTION 'RESELLER_STOCK_COST_EXCEEDS_RETAIL'; END IF;

  INSERT INTO androiddb_v0.coin_topup_orders(
    rental_account_id,amount_rupiah,coin_amount,expiry_days,payment_method,status,
    idempotency_key,expires_at,approved_by,approved_at,reviewed_by,reviewed_at
  ) VALUES(
    member.id,retail,p_coin_amount,p.customer_coin_expiry_days,'reseller_stock','approved',
    'reseller:'||p_idempotency_key,clock_timestamp()+interval '30 days',
    a.id,clock_timestamp(),a.id,clock_timestamp()
  ) RETURNING id INTO order_id;

  INSERT INTO androiddb_v0.coin_lots(
    wallet_id,source_order_id,original_coins,remaining_coins,expires_at
  ) VALUES(
    customer_wallet.id,order_id,p_coin_amount,p_coin_amount,
    clock_timestamp()+make_interval(days=>p.customer_coin_expiry_days)
  );
  new_balance:=customer_wallet.balance+p_coin_amount;
  UPDATE androiddb_v0.coin_wallets SET balance=new_balance,updated_at=clock_timestamp()
    WHERE id=customer_wallet.id;
  INSERT INTO androiddb_v0.coin_ledger(
    wallet_id,event_type,amount_coins,balance_after,reference_type,reference_id,idempotency_key
  ) VALUES(
    customer_wallet.id,'topup_credit',p_coin_amount,new_balance,
    'reseller_sale',order_id::text,'reseller-sale-credit:'||order_id::text
  );

  INSERT INTO androiddb_v0.reseller_sales(
    reseller_org_id,owner_org_id,rental_account_id,coin_topup_order_id,coin_amount,
    retail_value_rp,allocated_stock_cost_rp,gross_margin_rp,idempotency_key,created_by_billing_account_id
  ) VALUES(
    a.org_id,p.owner_org_id,member.id,order_id,p_coin_amount,retail,cost_rp,retail-cost_rp,
    p_idempotency_key,a.id
  ) RETURNING id INTO sale_id;

  INSERT INTO androiddb_v0.reseller_stock_ledger(
    reseller_org_id,event_type,amount_coin,balance_after,value_rp,reference_type,reference_id,idempotency_key
  ) VALUES(
    a.org_id,'sale_debit',p_coin_amount,stock_balance,cost_rp,
    'reseller_sale',sale_id::text,'reseller-stock-sale:'||sale_id::text
  );
  INSERT INTO androiddb_v0.reseller_audit_events(
    reseller_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(a.org_id,'reseller',a.id,'coin_sold','reseller_sale',sale_id::text,
    jsonb_build_object('member_code',member.code,'coin_amount',p_coin_amount,
      'retail_value_rp',retail,'stock_cost_rp',cost_rp,'gross_margin_rp',retail-cost_rp));
  RETURN jsonb_build_object('ok',true,'sale_id',sale_id,'member_code',member.code,
    'coin_amount',p_coin_amount,'retail_value_rp',retail,'stock_cost_rp',cost_rp,
    'gross_margin_rp',retail-cost_rp,'stock_balance',stock_balance,
    'customer_balance',new_balance,'customer_lot_expiry_days',p.customer_coin_expiry_days);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_reseller_claim_create(
  p_session_token text,p_amount_rp bigint,payout_method text,payout_destination text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  p androiddb_v0.reseller_profiles%ROWTYPE;
  earned bigint;
  reserved bigint;
  claim_id uuid;
BEGIN
  a:=private.androiddb_v0_require_reseller(p_session_token);
  -- Serialize claims for this Reseller so concurrent requests cannot reserve the same fee balance.
  PERFORM pg_advisory_xact_lock(hashtextextended(a.org_id::text,0));
  SELECT * INTO p FROM androiddb_v0.reseller_profiles WHERE reseller_org_id=a.org_id;
  UPDATE androiddb_v0.reseller_commission_ledger SET status='available'
    WHERE reseller_org_id=a.org_id AND status='pending' AND available_at<=clock_timestamp();
  IF p_amount_rp IS NULL OR p_amount_rp<p.minimum_claim_rp THEN
    RAISE EXCEPTION 'RESELLER_CLAIM_BELOW_MINIMUM';
  END IF;
  IF payout_method NOT IN ('bank','ewallet') OR length(trim(coalesce(payout_destination,''))) NOT BETWEEN 4 AND 120 THEN
    RAISE EXCEPTION 'RESELLER_PAYOUT_DESTINATION_INVALID';
  END IF;
  SELECT coalesce(sum(commission_amount_rp),0) INTO earned
    FROM androiddb_v0.reseller_commission_ledger
    WHERE reseller_org_id=a.org_id AND status='available' AND reversal_of IS NULL;
  SELECT coalesce(sum(amount_rp),0) INTO reserved
    FROM androiddb_v0.reseller_claim_requests
    WHERE reseller_org_id=a.org_id AND status IN ('pending','approved','paid');
  IF p_amount_rp>earned-reserved THEN RAISE EXCEPTION 'RESELLER_CLAIM_EXCEEDS_AVAILABLE_BALANCE'; END IF;

  INSERT INTO androiddb_v0.reseller_claim_requests(
    reseller_org_id,amount_rp,payout_method,payout_destination
  ) VALUES(a.org_id,p_amount_rp,payout_method,trim(payout_destination))
  RETURNING id INTO claim_id;
  INSERT INTO androiddb_v0.reseller_audit_events(
    reseller_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(a.org_id,'reseller',a.id,'claim_requested','reseller_claim',claim_id::text,
    jsonb_build_object('amount_rp',p_amount_rp,'payout_method',payout_method));
  RETURN jsonb_build_object('ok',true,'claim_id',claim_id,'amount_rp',p_amount_rp,
    'status','pending','message','Claim masuk antrean Admin.');
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_reseller_claims(p_session_token text,p_limit integer DEFAULT 200)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; v_rows jsonb;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.requested_at DESC),'[]'::jsonb) INTO v_rows
  FROM (
    SELECT c.id,c.reseller_org_id,o.name AS reseller_name,c.amount_rp,c.payout_method,
      c.payout_destination,c.status,c.requested_at,c.reviewed_at,c.paid_at,
      c.payout_reference,c.admin_note
    FROM androiddb_v0.reseller_claim_requests c
    JOIN public.organizations o ON o.id=c.reseller_org_id
    WHERE o.parent_org_id=a.org_id
    ORDER BY c.requested_at DESC LIMIT least(greatest(coalesce(p_limit,200),1),500)
  ) x;
  RETURN jsonb_build_object('ok',true,'claims',v_rows);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_reseller_claim_action(
  p_session_token text,p_claim_id uuid,p_action text,p_note text DEFAULT NULL,p_payout_reference text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; c androiddb_v0.reseller_claim_requests%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO c FROM androiddb_v0.reseller_claim_requests
  WHERE id=p_claim_id AND EXISTS(
    SELECT 1 FROM public.organizations o WHERE o.id=reseller_org_id AND o.parent_org_id=a.org_id
  ) FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'RESELLER_CLAIM_NOT_FOUND'; END IF;
  IF p_action='approve' AND c.status='pending' THEN
    UPDATE androiddb_v0.reseller_claim_requests SET status='approved',reviewed_by=a.auth_user_id,
      reviewed_at=clock_timestamp(),admin_note=left(coalesce(p_note,''),500) WHERE id=c.id;
  ELSIF p_action='reject' AND c.status='pending' THEN
    IF length(trim(coalesce(p_note,'')))<3 THEN RAISE EXCEPTION 'REJECTION_REASON_REQUIRED'; END IF;
    UPDATE androiddb_v0.reseller_claim_requests SET status='rejected',reviewed_by=a.auth_user_id,
      reviewed_at=clock_timestamp(),admin_note=left(p_note,500) WHERE id=c.id;
  ELSIF p_action='paid' AND c.status='approved' THEN
    IF length(trim(coalesce(p_payout_reference,'')))<3 THEN RAISE EXCEPTION 'PAYOUT_REFERENCE_REQUIRED'; END IF;
    UPDATE androiddb_v0.reseller_claim_requests SET status='paid',paid_at=clock_timestamp(),
      payout_reference=left(p_payout_reference,120),admin_note=left(coalesce(p_note,''),500) WHERE id=c.id;
  ELSE
    RAISE EXCEPTION 'RESELLER_CLAIM_STATE_TRANSITION_INVALID';
  END IF;
  INSERT INTO androiddb_v0.reseller_audit_events(
    reseller_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(c.reseller_org_id,'admin',a.auth_user_id,'claim_'||p_action,
    'reseller_claim',c.id::text,jsonb_build_object('note',p_note,'payout_reference',p_payout_reference));
  RETURN jsonb_build_object('ok',true,'claim_id',c.id,'status',
    CASE WHEN p_action='approve' THEN 'approved' WHEN p_action='reject' THEN 'rejected' ELSE 'paid' END);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_reseller_stock_orders(p_session_token text,p_limit integer DEFAULT 200)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; v_rows jsonb;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO v_rows
  FROM (
    SELECT so.id,so.reseller_org_id,o.name AS reseller_name,so.coin_amount,so.retail_value_rp,
      so.discount_percent,so.payable_rp,so.status,so.payment_reference,so.created_at,so.review_note
    FROM androiddb_v0.reseller_stock_orders so
    JOIN public.organizations o ON o.id=so.reseller_org_id
    WHERE so.owner_org_id=a.org_id
    ORDER BY so.created_at DESC LIMIT least(greatest(coalesce(p_limit,200),1),500)
  ) x;
  RETURN jsonb_build_object('ok',true,'orders',v_rows);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_reseller_history(p_session_token text,p_limit integer DEFAULT 200)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.billing_control_accounts%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_reseller(p_session_token);
  RETURN jsonb_build_object('ok',true,
    'stock_orders',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC) FROM (
      SELECT id,coin_amount,retail_value_rp,discount_percent,payable_rp,status,payment_reference,created_at,review_note
      FROM androiddb_v0.reseller_stock_orders WHERE reseller_org_id=a.org_id
      ORDER BY created_at DESC LIMIT least(greatest(coalesce(p_limit,200),1),500)
    ) x),'[]'::jsonb),
    'sales',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC) FROM (
      SELECT s.id,r.code AS member_code,s.coin_amount,s.retail_value_rp,
        s.allocated_stock_cost_rp,s.gross_margin_rp,s.created_at
      FROM androiddb_v0.reseller_sales s JOIN androiddb_v0.rental_accounts r ON r.id=s.rental_account_id
      WHERE s.reseller_org_id=a.org_id ORDER BY s.created_at DESC
      LIMIT least(greatest(coalesce(p_limit,200),1),500)
    ) x),'[]'::jsonb),
    'commissions',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC) FROM (
      SELECT c.id,r.code AS member_code,c.topup_no,c.base_amount_rp,c.rate_percent,
        c.commission_amount_rp,c.status,c.available_at,c.created_at
      FROM androiddb_v0.reseller_commission_ledger c JOIN androiddb_v0.rental_accounts r ON r.id=c.rental_account_id
      WHERE c.reseller_org_id=a.org_id ORDER BY c.created_at DESC
      LIMIT least(greatest(coalesce(p_limit,200),1),500)
    ) x),'[]'::jsonb),
    'claims',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.requested_at DESC) FROM (
      SELECT id,amount_rp,payout_method,status,requested_at,reviewed_at,paid_at,payout_reference,admin_note
      FROM androiddb_v0.reseller_claim_requests WHERE reseller_org_id=a.org_id
      ORDER BY requested_at DESC LIMIT least(greatest(coalesce(p_limit,200),1),500)
    ) x),'[]'::jsonb)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_reporting_summary(
  p_session_token text,p_from timestamptz,p_to timestamptz
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  v_from timestamptz:=coalesce(p_from,date_trunc('month',clock_timestamp()));
  v_to timestamptz:=coalesce(p_to,clock_timestamp());
  coin_sold numeric;
  gross_collected bigint;
  coin_spent numeric;
  coin_expired numeric;
  circulation numeric;
  ready numeric;
  rental_hours numeric;
  member_count bigint;
  pc_count bigint;
  online_pc_count bigint;
  reseller_margin bigint;
  reseller_retail_sales bigint;
  reseller_stock_cash bigint;
  total_cash_collected bigint;
  reseller_stock numeric;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF v_to<v_from THEN RAISE EXCEPTION 'REPORT_DATE_RANGE_INVALID'; END IF;

  SELECT coalesce(sum(coin_amount),0),
         coalesce(sum(amount_rupiah) FILTER(WHERE payment_method='qris_static'),0)
    INTO coin_sold,gross_collected
  FROM androiddb_v0.coin_topup_orders
  WHERE status='approved'
    AND approved_at>=v_from AND approved_at<v_to+interval '1 microsecond'
    AND rental_account_id IN (SELECT id FROM androiddb_v0.rental_accounts WHERE org_id=a.org_id);

  SELECT coalesce(sum(l.balance),0) INTO circulation
  FROM androiddb_v0.coin_wallets l
  JOIN androiddb_v0.rental_accounts r ON r.id=l.rental_account_id
  WHERE r.org_id=a.org_id;

  SELECT coalesce(sum(l.remaining_coins),0) INTO ready
  FROM androiddb_v0.coin_lots l
  JOIN androiddb_v0.coin_wallets w ON w.id=l.wallet_id
  JOIN androiddb_v0.rental_accounts r ON r.id=w.rental_account_id
  WHERE r.org_id=a.org_id AND l.remaining_coins>0 AND l.expires_at>clock_timestamp();

  SELECT coalesce(sum(amount_coins),0) INTO coin_spent
  FROM androiddb_v0.coin_ledger le
  JOIN androiddb_v0.coin_wallets w ON w.id=le.wallet_id
  JOIN androiddb_v0.rental_accounts r ON r.id=w.rental_account_id
  WHERE r.org_id=a.org_id AND le.event_type='session_debit'
    AND le.created_at>=v_from AND le.created_at<v_to+interval '1 microsecond';

  SELECT coalesce(sum(amount_coins),0) INTO coin_expired
  FROM androiddb_v0.coin_ledger le
  JOIN androiddb_v0.coin_wallets w ON w.id=le.wallet_id
  JOIN androiddb_v0.rental_accounts r ON r.id=w.rental_account_id
  WHERE r.org_id=a.org_id AND le.event_type='lot_expired'
    AND le.created_at>=v_from AND le.created_at<v_to+interval '1 microsecond';

  SELECT count(*) INTO member_count FROM androiddb_v0.rental_accounts
    WHERE org_id=a.org_id AND status<>'deleted';
  SELECT count(*) INTO pc_count FROM androiddb_v0.rental_pcs WHERE org_id=a.org_id;
  SELECT count(*) INTO online_pc_count FROM androiddb_v0.agent_devices
    WHERE org_id=a.org_id AND status='online' AND last_heartbeat_at>=clock_timestamp()-interval '45 seconds';

  SELECT coalesce(sum(greatest(0,extract(epoch FROM (coalesce(ended_at,clock_timestamp())-connected_at))/3600)),0)
    INTO rental_hours
  FROM androiddb_v0.coin_rental_sessions
  WHERE org_id=a.org_id AND connected_at IS NOT NULL
    AND connected_at>=v_from AND connected_at<v_to+interval '1 microsecond'
    AND status IN ('connected','ended');

  SELECT coalesce(sum(gross_margin_rp),0),coalesce(sum(retail_value_rp),0)
    INTO reseller_margin,reseller_retail_sales
  FROM androiddb_v0.reseller_sales WHERE owner_org_id=a.org_id
    AND created_at>=v_from AND created_at<v_to+interval '1 microsecond';
  SELECT coalesce(sum(payable_rp),0) INTO reseller_stock_cash
  FROM androiddb_v0.reseller_stock_orders
  WHERE owner_org_id=a.org_id AND status='approved'
    AND reviewed_at>=v_from AND reviewed_at<v_to+interval '1 microsecond';
  total_cash_collected:=coalesce(gross_collected,0)+coalesce(reseller_stock_cash,0);
  SELECT coalesce(sum(w.balance),0) INTO reseller_stock
  FROM androiddb_v0.reseller_stock_wallets w
  JOIN androiddb_v0.reseller_profiles p ON p.reseller_org_id=w.reseller_org_id
  WHERE p.owner_org_id=a.org_id;

  RETURN jsonb_build_object('ok',true,'period_from',v_from,'period_to',v_to,'timezone','Asia/Jakarta',
    'gross_collected_rp',gross_collected,'reseller_stock_collected_rp',reseller_stock_cash,
    'total_cash_collected_rp',total_cash_collected,'coin_sold',coin_sold,'coin_in_circulation',circulation,
    'coin_ready_for_rental',ready,'coin_spent_for_rental',coin_spent,'coin_expired_in_period',coin_expired,
    'rental_hours',round(rental_hours,2),'member_count',member_count,'pc_count',pc_count,
    'pc_online_now',online_pc_count,'reseller_gross_margin_rp',reseller_margin,
    'reseller_retail_sales_rp',reseller_retail_sales,'reseller_stock_coin',reseller_stock,
    'refunds_tracked',false,
    'note','Snapshot balances are current; sales, spending and expiry are period flows. Refund totals are not tracked by the current Coin schema.');
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_reporting_rows(
  p_session_token text,p_sheet text,p_from timestamptz,p_to timestamptz,
  p_limit integer DEFAULT 500,p_offset integer DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  v_from timestamptz:=coalesce(p_from,date_trunc('month',clock_timestamp()));
  v_to timestamptz:=coalesce(p_to,clock_timestamp());
  v_rows jsonb:='[]'::jsonb;
  lim integer:=least(greatest(coalesce(p_limit,500),1),500);
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF v_to<v_from THEN RAISE EXCEPTION 'REPORT_DATE_RANGE_INVALID'; END IF;

  IF p_sheet='users' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO v_rows
    FROM (
      SELECT r.id,r.code,r.client_label,r.status,r.created_at,coalesce(w.balance,0) AS coin_balance,
        coalesce((SELECT sum(l.remaining_coins) FROM androiddb_v0.coin_lots l
          WHERE l.wallet_id=w.id AND l.expires_at>clock_timestamp()),0) AS coin_ready,
        rp.referral_code AS reseller_referral_code
      FROM androiddb_v0.rental_accounts r
      LEFT JOIN androiddb_v0.coin_wallets w ON w.rental_account_id=r.id
      LEFT JOIN androiddb_v0.reseller_member_attributions ma ON ma.rental_account_id=r.id
      LEFT JOIN androiddb_v0.reseller_profiles rp ON rp.reseller_org_id=ma.reseller_org_id
      WHERE r.org_id=a.org_id AND r.created_at>=v_from AND r.created_at<v_to+interval '1 microsecond'
      ORDER BY r.created_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='pcs' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.display_name),'[]'::jsonb) INTO v_rows
    FROM (
      SELECT pc.id,pc.display_name,pc.gpu_class,pc.hourly_rupiah,pc.hourly_coin_units,pc.enabled,
        ad.status AS agent_status,ad.last_heartbeat_at,
        CASE WHEN ad.last_heartbeat_at>=clock_timestamp()-interval '45 seconds' THEN 'online'
          WHEN ad.last_heartbeat_at IS NULL THEN 'unknown' ELSE 'offline' END AS effective_status
      FROM androiddb_v0.rental_pcs pc
      LEFT JOIN androiddb_v0.agent_devices ad ON ad.rental_pc_id=pc.id
      WHERE pc.org_id=a.org_id ORDER BY pc.display_name LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='sessions' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.requested_at DESC),'[]'::jsonb) INTO v_rows
    FROM (
      SELECT s.id,s.status,s.requested_at,s.connected_at,s.ended_at,s.end_reason,
        r.code AS member_code,pc.display_name AS pc_name,pc.gpu_class,
        round(greatest(0,extract(epoch FROM (coalesce(s.ended_at,clock_timestamp())-s.connected_at))/3600),2) AS rental_hours,
        s.debited_coin_units
      FROM androiddb_v0.coin_rental_sessions s
      JOIN androiddb_v0.rental_accounts r ON r.id=s.rental_account_id
      JOIN androiddb_v0.rental_pcs pc ON pc.id=s.rental_pc_id
      WHERE s.org_id=a.org_id AND s.requested_at>=v_from AND s.requested_at<v_to+interval '1 microsecond'
      ORDER BY s.requested_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='sales' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO v_rows
    FROM (
      SELECT o.id,o.created_at,o.approved_at,o.status,o.payment_method,o.amount_rupiah,
        o.coin_amount,o.expiry_days,r.code AS member_code,r.client_label,
        s.gross_margin_rp AS reseller_gross_margin_rp
      FROM androiddb_v0.coin_topup_orders o
      JOIN androiddb_v0.rental_accounts r ON r.id=o.rental_account_id
      LEFT JOIN androiddb_v0.reseller_sales s ON s.coin_topup_order_id=o.id
      WHERE r.org_id=a.org_id AND o.created_at>=v_from AND o.created_at<v_to+interval '1 microsecond'
      ORDER BY o.created_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='ledger' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO v_rows
    FROM (
      SELECT le.id,le.created_at,le.event_type,le.amount_coins,le.balance_after,
        le.reference_type,le.reference_id,r.code AS member_code
      FROM androiddb_v0.coin_ledger le
      JOIN androiddb_v0.coin_wallets w ON w.id=le.wallet_id
      JOIN androiddb_v0.rental_accounts r ON r.id=w.rental_account_id
      WHERE r.org_id=a.org_id AND le.created_at>=v_from AND le.created_at<v_to+interval '1 microsecond'
      ORDER BY le.created_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='resellers' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.reseller_name),'[]'::jsonb) INTO v_rows
    FROM (
      SELECT p.reseller_org_id,o.name AS reseller_name,p.referral_code,p.status,
        p.stock_discount_percent,coalesce(w.balance,0) AS stock_coin_balance,
        coalesce((SELECT sum(s.gross_margin_rp) FROM androiddb_v0.reseller_sales s
          WHERE s.reseller_org_id=p.reseller_org_id AND s.created_at>=v_from AND s.created_at<v_to+interval '1 microsecond'),0) AS gross_margin_rp,
        coalesce((SELECT sum(c.commission_amount_rp) FROM androiddb_v0.reseller_commission_ledger c
          WHERE c.reseller_org_id=p.reseller_org_id AND c.created_at>=v_from AND c.created_at<v_to+interval '1 microsecond'),0) AS commission_rp
      FROM androiddb_v0.reseller_profiles p
      JOIN public.organizations o ON o.id=p.reseller_org_id
      LEFT JOIN androiddb_v0.reseller_stock_wallets w ON w.reseller_org_id=p.reseller_org_id
      WHERE p.owner_org_id=a.org_id
      ORDER BY o.name LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='reseller_stock_orders' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO v_rows
    FROM (
      SELECT so.id,o.name AS reseller_name,so.coin_amount,so.retail_value_rp,
        so.discount_percent,so.payable_rp,so.status,so.payment_reference,
        so.created_at,so.reviewed_at,so.review_note
      FROM androiddb_v0.reseller_stock_orders so
      JOIN public.organizations o ON o.id=so.reseller_org_id
      WHERE so.owner_org_id=a.org_id
        AND so.created_at>=v_from AND so.created_at<v_to+interval '1 microsecond'
      ORDER BY so.created_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='reseller_commissions' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO v_rows
    FROM (
      SELECT c.id,c.source_order_id,o.name AS reseller_name,r.code AS member_code,
        c.topup_no,c.base_amount_rp,c.rate_percent,c.commission_amount_rp,
        c.status,c.available_at,c.created_at,c.reversal_of,c.reversal_reason
      FROM androiddb_v0.reseller_commission_ledger c
      JOIN public.organizations o ON o.id=c.reseller_org_id
      JOIN androiddb_v0.rental_accounts r ON r.id=c.rental_account_id
      WHERE o.parent_org_id=a.org_id
        AND c.created_at>=v_from AND c.created_at<v_to+interval '1 microsecond'
      ORDER BY c.created_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='claims' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.requested_at DESC),'[]'::jsonb) INTO v_rows
    FROM (
      SELECT c.id,o.name AS reseller_name,c.amount_rp,c.payout_method,c.payout_destination,
        c.status,c.requested_at,c.reviewed_at,c.paid_at,c.payout_reference,c.admin_note
      FROM androiddb_v0.reseller_claim_requests c
      JOIN public.organizations o ON o.id=c.reseller_org_id
      WHERE o.parent_org_id=a.org_id AND c.requested_at>=v_from AND c.requested_at<v_to+interval '1 microsecond'
      ORDER BY c.requested_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='reseller_sales' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO v_rows
    FROM (
      SELECT s.id,o.name AS reseller_name,r.code AS member_code,s.coin_amount,
        s.retail_value_rp,s.allocated_stock_cost_rp,s.gross_margin_rp,s.created_at
      FROM androiddb_v0.reseller_sales s
      JOIN public.organizations o ON o.id=s.reseller_org_id
      JOIN androiddb_v0.rental_accounts r ON r.id=s.rental_account_id
      WHERE s.owner_org_id=a.org_id AND s.created_at>=v_from AND s.created_at<v_to+interval '1 microsecond'
      ORDER BY s.created_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSE
    RAISE EXCEPTION 'REPORT_SHEET_NOT_SUPPORTED';
  END IF;

  RETURN jsonb_build_object('ok',true,'sheet',p_sheet,'period_from',v_from,'period_to',v_to,
    'timezone','Asia/Jakarta','limit',lim,'rows',v_rows,'row_count',jsonb_array_length(v_rows));
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_report_export_audit(
  p_session_token text,p_report_scope text,p_from timestamptz,p_to timestamptz,
  p_filters jsonb,p_row_counts jsonb,p_file_name text,p_sha256 text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; report_id uuid;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF length(trim(coalesce(p_file_name,''))) NOT BETWEEN 1 AND 180
     OR coalesce(p_sha256,'') !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'REPORT_EXPORT_METADATA_INVALID';
  END IF;
  INSERT INTO androiddb_v0.report_export_audit(
    owner_org_id,generated_by,report_scope,period_from,period_to,filters,row_counts,file_name,sha256
  ) VALUES(a.org_id,a.auth_user_id,left(p_report_scope,80),p_from,p_to,
    coalesce(p_filters,'{}'::jsonb),coalesce(p_row_counts,'{}'::jsonb),p_file_name,p_sha256)
  RETURNING id INTO report_id;
  RETURN jsonb_build_object('ok',true,'report_id',report_id,'created_at',clock_timestamp());
END;
$function$;

DO $revoke$
DECLARE fn record;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='api' AND p.proname IN (
      'androiddb_v0_admin_reseller_profiles','androiddb_v0_admin_reseller_update_policy',
      'androiddb_v0_admin_reseller_review_stock_order','androiddb_v0_admin_reseller_claims',
      'androiddb_v0_admin_reseller_claim_action','androiddb_v0_admin_reseller_stock_orders',
      'androiddb_v0_reseller_context','androiddb_v0_reseller_create_member',
      'androiddb_v0_reseller_members','androiddb_v0_reseller_create_stock_order',
      'androiddb_v0_reseller_sell_coin','androiddb_v0_reseller_claim_create',
      'androiddb_v0_reseller_history','androiddb_v0_admin_reporting_summary',
      'androiddb_v0_admin_reporting_rows','androiddb_v0_admin_report_export_audit'
    )
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',fn.signature);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO stardesk_v0_runtime',fn.signature);
  END LOOP;
END;
$revoke$;

REVOKE ALL ON FUNCTION private.androiddb_v0_require_reseller(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.androiddb_v0_reseller_seed_tiers() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.androiddb_v0_reseller_commission_on_topup() FROM PUBLIC;

UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_037_reseller_admin_reporting',
    source_ref='RESELLER_ADMIN_REPORTING_037'
WHERE singleton
  AND schema_version='androiddb_v0_036_coin_native_rp10';

COMMIT;
