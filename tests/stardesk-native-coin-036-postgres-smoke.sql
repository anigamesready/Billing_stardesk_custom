\set ON_ERROR_STOP on

-- Full disposable PostgreSQL test: 031-034 legacy x100 -> 035 PC tariff normalization -> 036 native Coin.
\i tests/stardesk-e2e-034-rp10-postgres-smoke.sql

-- The compact 031-034 fixture omits this optional link; production has it.
ALTER TABLE androiddb_v0.coin_lots ADD COLUMN IF NOT EXISTS source_order_id uuid;
-- The compact 031 smoke fixture omits the 027 Agent PC timestamp column; production has it.
ALTER TABLE androiddb_v0.rental_pcs
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT clock_timestamp();

CREATE TABLE private.stardesk_custom_install_meta(
  singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
  schema_version text NOT NULL,
  runtime_role text NOT NULL,
  api_login_role text NOT NULL,
  source_ref text NOT NULL,
  installed_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
INSERT INTO private.stardesk_custom_install_meta(
  singleton,schema_version,runtime_role,api_login_role,source_ref
) VALUES(true,'androiddb_v0_034_anicoin_rp10','stardesk_v0_runtime','stardesk_v0_login','ci-fixture-034');

\echo 'Apply tariff/Agent repair migration 035 before native Coin conversion'
\i backend/android-db/migrations/035_admin_unified_agent_tariff.sql

UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_035_admin_unified_agent_tariff'
WHERE singleton;

-- The compact 031-034 recovery fixture does not install migration 030's Admin
-- inventory/dashboard routines. Model their scale-sensitive response contracts
-- so migration 036 can rewrite and validate the same output shapes as production.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_dashboard(
  p_session_token text,p_limit integer DEFAULT 100
) RETURNS jsonb
LANGUAGE sql STABLE
AS $function$
  SELECT jsonb_build_object(
    'ok',true,
    'coin_unit_scale',100,
    'coin_price_rupiah',10,
    'host_devices',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'device_id',pc.id,
        'device_name',pc.display_name,
        'hourly_rupiah',pc.hourly_rupiah,
        'hourly_coins',pc.hourly_coin_units::numeric/100
      ) ORDER BY pc.display_name)
      FROM androiddb_v0.rental_pcs pc
    ),'[]'::jsonb)
  )
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_list(
  p_session_token text
) RETURNS jsonb
LANGUAGE sql STABLE
AS $function$
  SELECT jsonb_build_object(
    'ok',true,
    'coin_unit_scale',100,
    'coin_price_rupiah',10,
    'agents',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'agent_device_id',d.id,
        'rental_pc_id',pc.id,
        'display_name',pc.display_name,
        'hourly_rupiah',pc.hourly_rupiah,
        'hourly_coin_units',pc.hourly_coin_units,
        'hourly_coins',pc.hourly_coin_units::numeric/100
      ) ORDER BY pc.display_name)
      FROM androiddb_v0.agent_devices d
      JOIN androiddb_v0.rental_pcs pc ON pc.id=d.rental_pc_id
    ),'[]'::jsonb)
  )
$function$;

-- Capture the exact 035/x100 values immediately before the one-time 036 conversion.
CREATE TEMP TABLE native036_snapshot AS
SELECT 'wallet'::text AS kind,id::text AS key,balance::numeric AS value,NULL::numeric AS second_value
  FROM androiddb_v0.coin_wallets
  WHERE id=(SELECT key::uuid FROM native036_snapshot WHERE kind='wallet')
UNION ALL
SELECT 'lot',id::text,original_coins,remaining_coins
  FROM androiddb_v0.coin_lots
  WHERE id=(SELECT key::uuid FROM native036_snapshot WHERE kind='lot')
UNION ALL
SELECT 'ledger',id::text,amount_coins,balance_after
  FROM androiddb_v0.coin_ledger
  WHERE id=(SELECT key::uuid FROM native036_snapshot WHERE kind='ledger')
UNION ALL
SELECT 'order',id::text,coin_amount,amount_rupiah::numeric
  FROM androiddb_v0.coin_topup_orders
  WHERE id=(SELECT key::uuid FROM native036_snapshot WHERE kind='order')
UNION ALL
SELECT 'rate',device_id::text,hourly_coins,hourly_rupiah::numeric
  FROM androiddb_v0.pc_coin_rates
  WHERE device_id=(SELECT key::uuid FROM native036_snapshot WHERE kind='rate')
UNION ALL
SELECT 'legacy_session',id::text,reserved_coins,debited_coins
  FROM androiddb_v0.sessions
  WHERE id=(SELECT key::uuid FROM native036_snapshot WHERE kind='legacy_session')
UNION ALL
SELECT 'rental_pc',id::text,hourly_coin_units::numeric,hourly_rupiah::numeric
  FROM androiddb_v0.rental_pcs
  WHERE id=(SELECT key::uuid FROM native036_snapshot WHERE kind='rental_pc')
UNION ALL
SELECT 'coin_session',id::text,hourly_coin_units::numeric,debited_coin_units
  FROM androiddb_v0.coin_rental_sessions
  WHERE id=(SELECT key::uuid FROM native036_snapshot WHERE kind='coin_session')
UNION ALL
SELECT 'billing_event',
       session_id::text||':'||event_id::text,
       charged_coin_units,NULL::numeric
  FROM androiddb_v0.coin_session_billing_events
  WHERE session_id=split_part((SELECT key FROM native036_snapshot WHERE kind='billing_event'),':',1)::uuid
    AND event_id=split_part((SELECT key FROM native036_snapshot WHERE kind='billing_event'),':',2)::uuid;

\echo 'Apply one-time native Coin migration 036'
\i backend/android-db/migrations/036_native_coin_rp10.sql

DO $native_coin_assert$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_wallet numeric;
  v_lot numeric;
  v_order numeric;
  v_ledger numeric;
  v_ledger_after numeric;
  v_old_rate numeric;
  v_pc_rate numeric;
  v_session_rate numeric;
  v_session_debit numeric;
  v_event_charge numeric;
  v_scale integer;
  v_price integer;
  v_result jsonb;
  v_order_result jsonb;
  v_rate_result jsonb;
  v_admin_dashboard jsonb;
  v_remote_dashboard jsonb;
  v_agent_list jsonb;
  v_topup jsonb;
  v_session_id uuid:=gen_random_uuid();
  v_event_id uuid:=gen_random_uuid();
  v_balance_before numeric;
  v_balance_after numeric;
  v_lot_before numeric;
  v_lot_after numeric;
  v_order_id uuid;
  v_admin_id uuid;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  SELECT coin_scale,coin_price_rupiah
    INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;

  IF v_scale<>1 OR v_price<>10 THEN
    RAISE EXCEPTION 'NATIVE_COIN_CONFIG_EXPECTED_SCALE1_RP10: scale %, price %',v_scale,v_price;
  END IF;
  IF (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton)
      <>'androiddb_v0_036_coin_native_rp10' THEN
    RAISE EXCEPTION 'NATIVE_COIN_SCHEMA_MARKER_MISSING';
  END IF;

  SELECT balance INTO v_wallet FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  SELECT remaining_coins INTO v_lot FROM androiddb_v0.coin_lots WHERE id=f.lot_id;
  SELECT coin_amount INTO v_order FROM androiddb_v0.coin_topup_orders
    WHERE id=(SELECT key::uuid FROM native036_snapshot WHERE kind='order');
  SELECT amount_coins,balance_after INTO v_ledger,v_ledger_after
    FROM androiddb_v0.coin_ledger
    WHERE id=(SELECT key::uuid FROM native036_snapshot WHERE kind='ledger');
  SELECT hourly_coins INTO v_old_rate FROM androiddb_v0.pc_coin_rates
    WHERE device_id=(SELECT key::uuid FROM native036_snapshot WHERE kind='rate');
  SELECT hourly_coin_units INTO v_pc_rate FROM androiddb_v0.rental_pcs WHERE id=f.pc_id;
  SELECT hourly_coin_units,debited_coin_units INTO v_session_rate,v_session_debit
    FROM androiddb_v0.coin_rental_sessions
    WHERE id=(SELECT key::uuid FROM native036_snapshot WHERE kind='coin_session');
  SELECT charged_coin_units INTO v_event_charge
    FROM androiddb_v0.coin_session_billing_events
    WHERE session_id=split_part((SELECT key FROM native036_snapshot WHERE kind='billing_event'),':',1)::uuid
      AND event_id=split_part((SELECT key FROM native036_snapshot WHERE kind='billing_event'),':',2)::uuid;

  IF v_wallet<>round((SELECT value/100 FROM native036_snapshot WHERE kind='wallet'),8) THEN
    RAISE EXCEPTION 'NATIVE_WALLET_CONVERSION_MISMATCH: wallet %',v_wallet;
  END IF;
  IF v_lot<>round((SELECT second_value/100 FROM native036_snapshot WHERE kind='lot'),8) THEN
    RAISE EXCEPTION 'NATIVE_FIXTURE_LOT_CONVERSION_MISMATCH: lot %',v_lot;
  END IF;
  IF abs(v_wallet-coalesce((
    SELECT sum(l.remaining_coins)
    FROM androiddb_v0.coin_lots l
    WHERE l.wallet_id=f.wallet_id
  ),0))>0.00000001 THEN
    RAISE EXCEPTION 'NATIVE_WALLET_DOES_NOT_EQUAL_SUM_OF_ALL_LOTS: wallet %, lot total %',
      v_wallet,(SELECT sum(l.remaining_coins) FROM androiddb_v0.coin_lots l WHERE l.wallet_id=f.wallet_id);
  END IF;
  IF v_order<>round((SELECT value/100 FROM native036_snapshot WHERE kind='order'),8)
     OR v_order<>500 THEN
    RAISE EXCEPTION 'NATIVE_ORDER_CONVERSION_EXPECTED_500: %',v_order;
  END IF;
  IF v_ledger<>round((SELECT value/100 FROM native036_snapshot WHERE kind='ledger'),8)
     OR v_ledger_after<>round((SELECT second_value/100 FROM native036_snapshot WHERE kind='ledger'),8) THEN
    RAISE EXCEPTION 'NATIVE_LEDGER_CONVERSION_MISMATCH';
  END IF;
  IF v_old_rate<>round((SELECT value/100 FROM native036_snapshot WHERE kind='rate'),8)
     OR v_old_rate<>800 THEN
    RAISE EXCEPTION 'NATIVE_PC_COIN_RATE_EXPECTED_800: %',v_old_rate;
  END IF;
  IF v_pc_rate<>(SELECT hourly_rupiah/10 FROM androiddb_v0.rental_pcs WHERE id=f.pc_id) THEN
    RAISE EXCEPTION 'NATIVE_RENTAL_PC_RATE_RUPIAH_CONVERSION_MISMATCH: %',v_pc_rate;
  END IF;
  IF v_session_rate<>round((SELECT value/100 FROM native036_snapshot WHERE kind='coin_session'),8)
     OR v_session_debit<>round((SELECT second_value/100 FROM native036_snapshot WHERE kind='coin_session'),8)
     OR v_event_charge<>round((SELECT value/100 FROM native036_snapshot WHERE kind='billing_event'),8) THEN
    RAISE EXCEPTION 'NATIVE_SESSION_SNAPSHOT_OR_BILLING_EVENT_MISMATCH';
  END IF;

  -- Every persisted tariff must now be visible Coin, with no residual x100 representation.
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.rental_pcs
    WHERE hourly_coin_units::numeric<>hourly_rupiah::numeric/10
  ) THEN
    RAISE EXCEPTION 'NATIVE_RENTAL_PC_RATE_POSTCHECK_FAILED';
  END IF;
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.pc_coin_rates
    WHERE hourly_coins<>hourly_rupiah::numeric/10
  ) THEN
    RAISE EXCEPTION 'NATIVE_LEGACY_PC_RATE_POSTCHECK_FAILED';
  END IF;
  IF EXISTS(SELECT 1 FROM androiddb_v0.coin_rental_sessions WHERE coin_scale<>1) THEN
    RAISE EXCEPTION 'NATIVE_SESSION_SCALE_POSTCHECK_FAILED';
  END IF;

  -- New top-ups are native Coin, not x100 internal units.
  v_topup:=api.androiddb_v0_remote_coin_create_topup(
    f.client_token,5000,'native-rp10-topup-5000');
  IF (v_topup->>'coin_amount')::numeric<>500
     OR (v_topup->>'coin_unit_scale')::integer<>1
     OR (v_topup->>'coin_price_rupiah')::integer<>10 THEN
    RAISE EXCEPTION 'NATIVE_TOPUP_RP5000_EXPECTED_500_COIN: %',v_topup;
  END IF;

  -- Default GPU mapping now writes 800 Coin/hour directly.
  SELECT id INTO v_admin_id FROM public.admin_accounts LIMIT 1;
  v_order_id:=(SELECT key::uuid FROM native036_snapshot WHERE kind='rate');
  v_rate_result:=api.androiddb_v0_admin_set_device_rate(v_admin_id::text,v_order_id,'RTX 5060');
  SELECT hourly_coins INTO v_old_rate FROM androiddb_v0.pc_coin_rates WHERE device_id=v_order_id;
  IF v_old_rate<>800 OR (v_rate_result->>'hourly_coins')::numeric<>800 THEN
    RAISE EXCEPTION 'NATIVE_DEFAULT_RATE_RTX5060_EXPECTED_800: result %, DB %',v_rate_result,v_old_rate;
  END IF;

  -- Manual tariff API rejects the former x100 input and accepts the real Coin amount.
  v_order_result:=api.androiddb_v0_admin_agent_update_pc_manual(
    v_admin_id::text,f.agent_id,'Native Coin PC','RTX 5060',8000,800
  );
  IF v_order_result->>'ok'<>'true' OR (v_order_result->>'hourly_coins')::numeric<>800 THEN
    RAISE EXCEPTION 'NATIVE_MANUAL_TARIFF_800_EXPECTED: %',v_order_result;
  END IF;
  BEGIN
    PERFORM api.androiddb_v0_admin_agent_update_pc_manual(
      v_admin_id::text,f.agent_id,'Native Coin PC','RTX 5060',8000,80000
    );
    RAISE EXCEPTION 'NATIVE_X100_MANUAL_INPUT_WAS_NOT_REJECTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT IN ('ANDROIDDB_V0_COIN_RATE_MUST_MATCH_RP10',
                       'ANDROIDDB_V0_HOURLY_COIN_INVALID',
                       'ANDROIDDB_V0_COIN_RATE_MUST_BE_RUPIAH_DIV_10') THEN
      RAISE;
    END IF;
  END;

  -- Reporting endpoints must expose the same Coin values as the tables.
  v_admin_dashboard:=api.androiddb_v0_admin_dashboard(v_admin_id::text,100);
  v_remote_dashboard:=api.androiddb_v0_remote_dashboard(f.client_token);
  v_agent_list:=api.androiddb_v0_admin_agent_list(v_admin_id::text);
  IF (v_admin_dashboard->>'coin_unit_scale')::integer<>1
     OR (v_remote_dashboard->>'coin_unit_scale')::integer<>1
     OR NOT EXISTS(
       SELECT 1 FROM jsonb_array_elements(v_admin_dashboard->'host_devices') h
       WHERE (h->>'hourly_coins')::numeric=800
     )
     OR NOT EXISTS(
       SELECT 1 FROM jsonb_array_elements(v_agent_list->'agents') a
       WHERE (a->>'hourly_coins')::numeric=800
     ) THEN
    RAISE EXCEPTION 'NATIVE_COIN_ADMIN_REMOTE_REPORTING_MISMATCH: admin %, remote %, agents %',
      v_admin_dashboard,v_remote_dashboard,v_agent_list;
  END IF;

  -- A 600-Coin/hour live session charges 5 Coin for 30 seconds, all in native values.
  SELECT balance INTO v_balance_before FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  SELECT remaining_coins INTO v_lot_before FROM androiddb_v0.coin_lots WHERE id=f.lot_id;
  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    v_session_id,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','native-rp10-live-billing-session',600,1,
    clock_timestamp()-interval '30 seconds',clock_timestamp()-interval '30 seconds'
  );
  v_result:=private.androiddb_v0_coin_rental_charge(v_session_id,v_event_id,NULL);
  SELECT balance INTO v_balance_after FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  SELECT remaining_coins INTO v_lot_after FROM androiddb_v0.coin_lots WHERE id=f.lot_id;
  IF (v_result->>'charged_coins')::numeric<>5
     OR v_balance_before-v_balance_after<>5
     OR v_lot_before-v_lot_after<>5
     OR (v_result->>'balance')::numeric<>v_balance_after THEN
    RAISE EXCEPTION 'NATIVE_SESSION_CHARGE_EXPECTED_5_COIN_FOR_30S: result %, balance % -> %, lot % -> %',
      v_result,v_balance_before,v_balance_after,v_lot_before,v_lot_after;
  END IF;
END;
$native_coin_assert$;

-- The old 100 marker must never be accepted again.
DO $native_coin_no_double_apply$
BEGIN
  IF (SELECT coin_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)<>1 THEN
    RAISE EXCEPTION 'NATIVE_COIN_SCALE_CHANGED_AFTER_MIGRATION';
  END IF;
  IF to_regprocedure('api.androiddb_v0_admin_agent_list(text)') IS NULL THEN
    RAISE EXCEPTION 'NATIVE_AGENT_LIST_FUNCTION_MISSING';
  END IF;
END;
$native_coin_no_double_apply$;

\echo 'PASS: wallet, lots, top-ups, ledger, PC tariffs, session snapshots, billing debits and Admin/Remote reports use native Coin values; Rp5000=500 Coin; RTX5060=800 Coin/hour; 30 seconds at 600 Coin/hour debits 5 Coin.'
