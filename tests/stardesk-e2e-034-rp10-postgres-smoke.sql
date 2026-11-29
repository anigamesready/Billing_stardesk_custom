\set ON_ERROR_STOP on

-- Full rp10 test follows the existing Coin 031 + host recovery + reservation fixture.
\i tests/stardesk-e2e-033-postgres-smoke.sql

-- Add the earlier Coin/admin-domain relations omitted by the focused 031 fixture.
ALTER TABLE androiddb_v0.coin_lots
  ADD COLUMN IF NOT EXISTS original_coins numeric(18,8);
UPDATE androiddb_v0.coin_lots SET original_coins=remaining_coins WHERE original_coins IS NULL;
ALTER TABLE androiddb_v0.coin_lots ALTER COLUMN original_coins SET NOT NULL;

CREATE TABLE androiddb_v0.coin_topup_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id),
  amount_rupiah bigint NOT NULL,
  coin_amount numeric(18,8) NOT NULL,
  expiry_days integer NOT NULL,
  status text NOT NULL DEFAULT 'pending',
  idempotency_key text NOT NULL,
  expires_at timestamptz NOT NULL DEFAULT (now()+interval '24 hours'),
  approved_by uuid,
  approved_at timestamptz,
  reviewed_by uuid,
  reviewed_at timestamptz,
  rejection_reason text,
  payment_method text NOT NULL DEFAULT 'qris_static',
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(rental_account_id,idempotency_key)
);

CREATE TABLE androiddb_v0.pc_coin_rates (
  device_id uuid PRIMARY KEY,
  org_id uuid NOT NULL,
  gpu_class text NOT NULL,
  hourly_rupiah integer NOT NULL,
  hourly_coins numeric(16,8) NOT NULL,
  enabled boolean NOT NULL DEFAULT true,
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE androiddb_v0.sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  rental_account_id uuid NOT NULL,
  device_id uuid NOT NULL,
  client_session_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'ended',
  idempotency_key text NOT NULL DEFAULT 'legacy-smoke',
  reserved_coins numeric(18,8) NOT NULL DEFAULT 0,
  debited_coins numeric(18,8) NOT NULL DEFAULT 0,
  connected_at timestamptz,
  ended_at timestamptz,
  end_reason text,
  created_at timestamptz NOT NULL DEFAULT now(),
  settled_at timestamptz DEFAULT now()
);

CREATE TABLE public.devices(id uuid PRIMARY KEY,org_id uuid NOT NULL);
CREATE TABLE public.admin_accounts(
  id uuid PRIMARY KEY,
  org_id uuid NOT NULL,
  auth_user_id uuid NOT NULL
);

CREATE OR REPLACE FUNCTION private.androiddb_v0_require_admin(p_session_token text)
RETURNS public.admin_accounts
LANGUAGE sql SECURITY DEFINER
SET search_path TO 'public','pg_catalog'
AS $$
  SELECT a FROM public.admin_accounts a WHERE a.id=p_session_token::uuid
$$;

-- Stubs model the pre-034 manual/default tariff functions that are renamed and wrapped.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_set_device_custom_rate(
  text,uuid,text,integer,integer
) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('ok',true,'delegated_to_legacy',true) $$;
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_pair_manual(
  text,text,text,text,integer,integer
) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('ok',true,'delegated_to_legacy',true) $$;
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_update_pc_manual(
  p_session_token text,p_agent_device_id uuid,p_display_name text,p_gpu_class text,
  p_hourly_rupiah integer,p_hourly_coin_units integer
) RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE v_rental_pc_id uuid;
BEGIN
  SELECT rental_pc_id INTO v_rental_pc_id
  FROM androiddb_v0.agent_devices
  WHERE id=p_agent_device_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_NOT_FOUND'; END IF;

  UPDATE androiddb_v0.rental_pcs
  SET display_name=p_display_name,
      gpu_class=p_gpu_class,
      hourly_rupiah=p_hourly_rupiah,
      hourly_coin_units=p_hourly_coin_units,
      updated_at=clock_timestamp()
  WHERE id=v_rental_pc_id;

  RETURN jsonb_build_object(
    'ok',true,
    'agent_device_id',p_agent_device_id,
    'rental_pc_id',v_rental_pc_id,
    'display_name',p_display_name,
    'gpu_class',p_gpu_class,
    'hourly_rupiah',p_hourly_rupiah,
    'hourly_coin_units',p_hourly_coin_units,
    'hourly_coins',p_hourly_coin_units::numeric/100
  );
END;
$function$;
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_pair(
  text,text,text,text
) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_update_pc(
  text,uuid,text,text
) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;

CREATE TEMP TABLE e2e_coin_rp10_fixture AS
SELECT * FROM e2e_host_state_fixture LIMIT 1;

DO $$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  order_id uuid:=gen_random_uuid();
  rate_device uuid:=gen_random_uuid();
  admin_id uuid:=gen_random_uuid();
  legacy_session uuid:=gen_random_uuid();
  coin_session uuid:=gen_random_uuid();
  fixture_billing_event_id uuid:=gen_random_uuid();
  expiry_at timestamptz:=clock_timestamp()+interval '9 days';
  before_wallet numeric;
  before_lot numeric;
  before_rental_rate bigint;
  before_debit numeric;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;

  UPDATE androiddb_v0.coin_lots SET original_coins=remaining_coins
  WHERE wallet_id=f.wallet_id;

  INSERT INTO androiddb_v0.coin_ledger(
    wallet_id,lot_id,event_type,amount_coins,balance_after,
    reference_type,reference_id,idempotency_key
  ) VALUES(f.wallet_id,f.lot_id,'topup_credit',1200,12000,
    'rp10-fixture','ledger-034','rp10-fixture-ledger-034');

  INSERT INTO androiddb_v0.coin_topup_orders(
    id,rental_account_id,amount_rupiah,coin_amount,expiry_days,status,
    idempotency_key,expires_at
  ) VALUES(order_id,f.account_id,5000,3750,3,'approved',
    'rp10-fixture-order-034',expiry_at);

  INSERT INTO public.devices(id,org_id) VALUES(rate_device,f.org_id);
  INSERT INTO androiddb_v0.pc_coin_rates(
    device_id,org_id,gpu_class,hourly_rupiah,hourly_coins,enabled
  ) VALUES(rate_device,f.org_id,'RTX 5060',8000,6000,true);

  INSERT INTO public.admin_accounts(id,org_id,auth_user_id)
    VALUES(admin_id,f.org_id,gen_random_uuid());

  INSERT INTO androiddb_v0.sessions(
    id,org_id,rental_account_id,device_id,client_session_id,
    reserved_coins,debited_coins,status
  ) VALUES(legacy_session,f.org_id,f.account_id,rate_device,f.client_id,6000,1200,'ended');

  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,requested_at,connected_at,
    last_billed_at,ended_at,end_reason,debited_coin_units
  ) VALUES(coin_session,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'ended','rp10-fixture-session-034',6000,100,clock_timestamp()-interval '1 hour',
    clock_timestamp()-interval '1 hour',clock_timestamp()-interval '30 minutes',
    clock_timestamp(),'smoke_fixture',1200);

  INSERT INTO androiddb_v0.coin_session_billing_events(
    session_id,event_id,charged_coin_units,billed_until
  ) VALUES(coin_session,fixture_billing_event_id,1200,clock_timestamp()-interval '30 minutes');

  SELECT balance INTO before_wallet FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  SELECT remaining_coins INTO before_lot FROM androiddb_v0.coin_lots WHERE id=f.lot_id;
  SELECT hourly_coin_units INTO before_rental_rate FROM androiddb_v0.rental_pcs WHERE id=f.pc_id;
  SELECT debited_coin_units INTO before_debit FROM androiddb_v0.coin_rental_sessions WHERE id=coin_session;

  CREATE TEMP TABLE rp10_order_metadata AS
    SELECT id,amount_rupiah,expires_at FROM androiddb_v0.coin_topup_orders WHERE id=order_id;
  CREATE TEMP TABLE rp10_conversion_meta(
    previous_multiplier integer NOT NULL,
    conversion_factor numeric(18,12) NOT NULL
  );
  INSERT INTO rp10_conversion_meta(previous_multiplier,conversion_factor)
    VALUES(1,40::numeric/3);
  DO $conversion_meta$
  DECLARE previous_value integer:=1;
  BEGIN
    IF EXISTS(
      SELECT 1 FROM information_schema.columns
      WHERE table_schema='androiddb_v0' AND table_name='coin_unit_config'
        AND column_name='coin_value_multiplier'
    ) THEN
      EXECUTE 'SELECT coin_value_multiplier FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE'
        INTO previous_value;
    END IF;
    IF previous_value=1 THEN
      UPDATE rp10_conversion_meta SET previous_multiplier=1,conversion_factor=40::numeric/3;
    ELSIF previous_value=100 THEN
      UPDATE rp10_conversion_meta SET previous_multiplier=100,conversion_factor=2::numeric/15;
    ELSE
      RAISE EXCEPTION 'UNSUPPORTED_RP10_TEST_BASELINE_MULTIPLIER:%',previous_value;
    END IF;
  END;
  $conversion_meta$;
  CREATE TEMP TABLE rp10_snapshot AS
  SELECT 'wallet'::text AS kind,id::text AS key,balance::numeric AS value,NULL::numeric AS second_value
    FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id
  UNION ALL
  SELECT 'lot',id::text,original_coins,remaining_coins FROM androiddb_v0.coin_lots WHERE id=f.lot_id
  UNION ALL
  SELECT 'ledger',id::text,amount_coins,balance_after FROM androiddb_v0.coin_ledger
    WHERE id=(SELECT id FROM androiddb_v0.coin_ledger WHERE idempotency_key='rp10-fixture-ledger-034')
  UNION ALL
  SELECT 'order',id::text,coin_amount,amount_rupiah::numeric FROM androiddb_v0.coin_topup_orders WHERE id=order_id
  UNION ALL
  SELECT 'rate',device_id::text,hourly_coins,hourly_rupiah::numeric FROM androiddb_v0.pc_coin_rates WHERE device_id=rate_device
  UNION ALL
  SELECT 'legacy_session',id::text,reserved_coins,debited_coins FROM androiddb_v0.sessions WHERE id=legacy_session
  UNION ALL
  SELECT 'rental_pc',id::text,hourly_coin_units::numeric,hourly_rupiah::numeric FROM androiddb_v0.rental_pcs WHERE id=f.pc_id
  UNION ALL
  SELECT 'coin_session',id::text,hourly_coin_units::numeric,debited_coin_units FROM androiddb_v0.coin_rental_sessions WHERE id=coin_session
  UNION ALL
  SELECT 'billing_event',session_id::text||':'||event_id::text,charged_coin_units,NULL::numeric
    FROM androiddb_v0.coin_session_billing_events WHERE session_id=coin_session AND event_id=fixture_billing_event_id;

  IF before_wallet<=0 OR before_lot<=0 OR before_rental_rate<=0 OR before_debit<=0 THEN
    RAISE EXCEPTION 'Bad rp10 fixture values: wallet %, lot %, tariff %, debit %',
      before_wallet,before_lot,before_rental_rate,before_debit;
  END IF;
END;
$$;

\echo 'Applying one-time AniCoin rp10 migration 034'
\i backend/android-db/migrations/034_anicoin_rp10.sql

DO $$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  m integer;
  wallet_now numeric;
  lot_now numeric;
  order_now numeric;
  pc_rate_now numeric;
  rental_pc_rate_now numeric;
  session_rate_now numeric;
  session_debit_now numeric;
  amount_rupiah_now bigint;
  expiry_now timestamptz;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  SELECT coin_price_rupiah INTO m FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF m<>10 THEN RAISE EXCEPTION 'coin_price_rupiah expected 10, got %',m; END IF;
  IF (SELECT coin_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)<>100 THEN
    RAISE EXCEPTION 'coin_scale must remain 100 for precision.';
  END IF;

  SELECT balance INTO wallet_now FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  SELECT remaining_coins INTO lot_now FROM androiddb_v0.coin_lots WHERE id=f.lot_id;
  SELECT coin_amount,amount_rupiah,expires_at INTO order_now,amount_rupiah_now,expiry_now
    FROM androiddb_v0.coin_topup_orders WHERE id=(SELECT key::uuid FROM rp10_snapshot WHERE kind='order');
  SELECT hourly_coins INTO pc_rate_now FROM androiddb_v0.pc_coin_rates
    WHERE device_id=(SELECT key::uuid FROM rp10_snapshot WHERE kind='rate');
  SELECT hourly_coin_units INTO rental_pc_rate_now FROM androiddb_v0.rental_pcs WHERE id=f.pc_id;
  SELECT hourly_coin_units,debited_coin_units INTO session_rate_now,session_debit_now
    FROM androiddb_v0.coin_rental_sessions
    WHERE id=(SELECT key::uuid FROM rp10_snapshot WHERE kind='coin_session');

  IF wallet_now<>round((SELECT value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='wallet'),8) THEN
    RAISE EXCEPTION 'Wallet not converted exactly rp10: %',wallet_now;
  END IF;
  IF lot_now<>round((SELECT second_value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='lot'),8) THEN
    RAISE EXCEPTION 'Lot not converted exactly rp10: %',lot_now;
  END IF;
  IF order_now<>round((SELECT value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='order'),8) THEN
    RAISE EXCEPTION 'Top-up order not converted exactly rp10: %',order_now;
  END IF;
  IF amount_rupiah_now<>(SELECT amount_rupiah FROM rp10_order_metadata WHERE id=(SELECT key::uuid FROM rp10_snapshot WHERE kind='order')) THEN
    RAISE EXCEPTION 'Rupiah amount changed during denomination conversion.';
  END IF;
  IF expiry_now IS DISTINCT FROM (SELECT expires_at FROM rp10_order_metadata WHERE id=(SELECT key::uuid FROM rp10_snapshot WHERE kind='order')) THEN
    RAISE EXCEPTION 'Top-up expiry timestamp must be unchanged.';
  END IF;
  IF (SELECT amount_coins FROM androiddb_v0.coin_ledger
      WHERE id=(SELECT key::uuid FROM rp10_snapshot WHERE kind='ledger'))
      <>round((SELECT value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='ledger'),8)
     OR (SELECT balance_after FROM androiddb_v0.coin_ledger
      WHERE id=(SELECT key::uuid FROM rp10_snapshot WHERE kind='ledger'))
      <>round((SELECT second_value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='ledger'),8) THEN
    RAISE EXCEPTION 'Ledger amount/balance snapshot was not scaled rp10.';
  END IF;
  IF (SELECT reserved_coins FROM androiddb_v0.sessions
      WHERE id=(SELECT key::uuid FROM rp10_snapshot WHERE kind='legacy_session'))
      <>round((SELECT value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='legacy_session'),8)
     OR (SELECT debited_coins FROM androiddb_v0.sessions
      WHERE id=(SELECT key::uuid FROM rp10_snapshot WHERE kind='legacy_session'))
      <>round((SELECT second_value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='legacy_session'),8) THEN
    RAISE EXCEPTION 'Legacy Coin session was not scaled rp10.';
  END IF;
  IF (SELECT charged_coin_units FROM androiddb_v0.coin_session_billing_events
      WHERE session_id=split_part((SELECT key FROM rp10_snapshot WHERE kind='billing_event'),':',1)::uuid
        AND event_id=split_part((SELECT key FROM rp10_snapshot WHERE kind='billing_event'),':',2)::uuid)
      <>round((SELECT value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='billing_event'),8) THEN
    RAISE EXCEPTION 'Coin session billing event was not scaled rp10.';
  END IF;
  IF pc_rate_now<>round((SELECT value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='rate'),8) THEN
    RAISE EXCEPTION 'Billing PC rate not converted rp10: %',pc_rate_now;
  END IF;
  IF rental_pc_rate_now<>round((SELECT value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='rental_pc')) THEN
    RAISE EXCEPTION 'StarDesk rental PC rate not converted rp10: %',rental_pc_rate_now;
  END IF;
  IF session_rate_now<>round((SELECT value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='coin_session'))
     OR session_debit_now<>round((SELECT second_value*(SELECT conversion_factor FROM rp10_conversion_meta) FROM rp10_snapshot WHERE kind='coin_session'),8) THEN
    RAISE EXCEPTION 'Coin rental session rate/debit not converted rp10.';
  END IF;
END;
$$;

\echo 'Re-running migration 034 to prove it cannot multiply Coin twice'
\i backend/android-db/migrations/034_anicoin_rp10.sql

DO $$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  second_balance numeric;
  expected numeric;
  topup jsonb;
  default_rate jsonb;
  rejected boolean:=false;
  accepted jsonb;
  test_device_id uuid:=gen_random_uuid();
  admin_id uuid;
  pay_amount bigint;
  expected_coins integer;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  SELECT value INTO expected FROM rp10_snapshot WHERE kind='wallet';
  SELECT balance INTO second_balance FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  IF second_balance<>round(expected*(SELECT conversion_factor FROM rp10_conversion_meta),8) THEN
    RAISE EXCEPTION 'Re-running migration 034 multiplied wallet twice or lost value: %',second_balance;
  END IF;

  topup:=api.androiddb_v0_remote_coin_create_topup(
    f.client_token,5000,'test-topup-value-rp10-034');
  IF (topup->>'coin_amount')::numeric<>50000
     OR (topup->>'amount_rupiah')::bigint<>5000
     OR (topup->>'coin_unit_scale')::integer<>100
     OR (topup->>'coin_price_rupiah')::integer<>10 THEN
    RAISE EXCEPTION 'Rp5,000 must create 500 whole Coin (50,000 internal units): %',topup;
  END IF;

  SELECT id INTO admin_id FROM public.admin_accounts LIMIT 1;
  INSERT INTO public.devices(id,org_id)
  VALUES(test_device_id,f.org_id);
  default_rate:=api.androiddb_v0_admin_set_device_rate(admin_id::text,test_device_id,'RTX 5060');
  IF (SELECT hourly_coins FROM androiddb_v0.pc_coin_rates WHERE device_id=test_device_id)<>80000
     OR (default_rate->>'hourly_coins')::numeric<>800
     OR (default_rate->>'hourly_rupiah')::integer<>8000 THEN
    RAISE EXCEPTION 'RTX 5060 rate must be Rp8,000 and 800 AniCoin/hour: %',default_rate;
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_admin_set_device_custom_rate(
      admin_id::text,test_device_id,'RTX 5060',8000,6000);
  EXCEPTION WHEN OTHERS THEN
    rejected:=SQLERRM='ANDROIDDB_V0_COIN_RATE_MUST_MATCH_RP10';
    IF NOT rejected THEN RAISE; END IF;
  END;
  IF NOT rejected THEN RAISE EXCEPTION 'Old tariff input must be rejected.'; END IF;

  accepted:=api.androiddb_v0_admin_set_device_custom_rate(
    admin_id::text,test_device_id,'RTX 5060',8000,80000);
  IF accepted->>'ok'<>'true' THEN
    RAISE EXCEPTION 'Rp10 manual tariff must be accepted: %',accepted;
  END IF;

  -- Verify each fixed package against the server-side formula.
  FOR pay_amount,expected_coins IN
    SELECT * FROM (VALUES (10000,1000),(15000,1500),(20000,2000),(25000,2500),(50000,5000)) AS v(amount,coins)
  LOOP
    topup:=api.androiddb_v0_remote_coin_create_topup(
      f.client_token,pay_amount,'test-topup-rp10-'||pay_amount::text);
    IF (topup->>'coin_amount')::numeric<>expected_coins*100
       OR (topup->>'amount_rupiah')::bigint<>pay_amount
       OR (topup->>'coin_price_rupiah')::integer<>10 THEN
      RAISE EXCEPTION 'Topup Rp% should grant % Coin: %',pay_amount,expected_coins,topup;
    END IF;
  END LOOP;
END;
$$;

\echo 'PASS: Coin balances, lots, ledger, orders, old/new PC tariff models and session billing scale rp10 once; rupiah and lot expiry remain unchanged; Rp5,000 creates 500 AniCoin; RTX 5060 stays Rp8,000 / 800 AniCoin per hour; old tariff inputs are rejected.'
