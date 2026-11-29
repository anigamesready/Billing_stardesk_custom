-- StarDesk Custom 036: native AniCoin storage.
-- From this migration onward, every numeric Coin value stored in androiddb_v0
-- is the displayed Coin amount itself. 1 Coin = Rp10. There is no x100 layer.
-- The existing 035 baseline is converted once by dividing all Coin amounts by 100.
BEGIN;

LOCK TABLE
  androiddb_v0.coin_unit_config,
  androiddb_v0.coin_wallets,
  androiddb_v0.coin_topup_orders,
  androiddb_v0.coin_lots,
  androiddb_v0.coin_ledger,
  androiddb_v0.pc_coin_rates,
  androiddb_v0.sessions,
  androiddb_v0.rental_pcs,
  androiddb_v0.coin_rental_sessions,
  androiddb_v0.coin_session_billing_events
IN ACCESS EXCLUSIVE MODE;

DO $native_coin_preflight$
DECLARE
  v_scale integer;
  v_price integer;
  v_schema_version text;
BEGIN
  SELECT coin_scale,coin_price_rupiah
    INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_UNIT_CONFIG_MISSING'; END IF;

  SELECT schema_version INTO v_schema_version
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_schema_version='androiddb_v0_036_coin_native_rp10' AND v_scale=1 AND v_price=10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_NATIVE_COIN_036_ALREADY_APPLIED_NO_RECONVERSION';
  END IF;
  IF v_schema_version<>'androiddb_v0_035_admin_unified_agent_tariff'
     OR v_scale<>100 OR v_price<>10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_NATIVE_COIN_BASELINE_MISMATCH (schema %, scale %, price %)',
      v_schema_version,v_scale,v_price;
  END IF;

  -- All tariff values are expected to be exact multiples of 100 before conversion.
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.rental_pcs
    WHERE hourly_rupiah%10<>0
       OR hourly_coin_units::numeric<>hourly_rupiah::numeric*10
       OR hourly_coin_units%100<>0
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PC_TARIFF_NOT_NORMALIZED_TO_RP10_X100';
  END IF;
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.coin_rental_sessions
    WHERE hourly_coin_units%100<>0
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_SESSION_TARIFF_NOT_ALIGNED_TO_WHOLE_COIN';
  END IF;
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.coin_rental_sessions
    WHERE coin_scale<>100
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_SESSION_COIN_SCALE_NOT_100';
  END IF;

  -- Rp10 pricing makes every current order amount exactly Rupiah / 10 Coin.
  -- At the pre-migration x100 storage convention that is Rupiah * 10 units.
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.coin_topup_orders
    WHERE abs(coin_amount-round(amount_rupiah::numeric*10,8))>0.00000001
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_TOPUP_ORDER_COIN_RUPIAH_MISMATCH';
  END IF;

  IF EXISTS(
    SELECT 1 FROM androiddb_v0.pc_coin_rates
    WHERE hourly_rupiah%10<>0
       OR abs(hourly_coins-hourly_rupiah::numeric*10)>0.00000001
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_LEGACY_PC_RATE_COIN_RUPIAH_MISMATCH';
  END IF;

  IF EXISTS(
    SELECT 1 FROM androiddb_v0.coin_wallets w
    WHERE abs(w.balance-coalesce((
      SELECT sum(l.remaining_coins) FROM androiddb_v0.coin_lots l WHERE l.wallet_id=w.id
    ),0))>0.00000001
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_WALLET_LOT_BALANCE_MISMATCH';
  END IF;

  IF EXISTS(
    SELECT 1 FROM androiddb_v0.coin_lots l
    JOIN androiddb_v0.coin_topup_orders o ON o.id=l.source_order_id
    WHERE abs(l.original_coins-o.coin_amount)>0.00000001
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_TOPUP_LOT_AMOUNT_MISMATCH';
  END IF;

  IF EXISTS(
    SELECT 1 FROM androiddb_v0.coin_ledger le
    JOIN androiddb_v0.coin_topup_orders o ON o.id::text=le.reference_id
    WHERE le.event_type='topup_credit'
      AND abs(le.amount_coins-o.coin_amount)>0.00000001
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_TOPUP_LEDGER_AMOUNT_MISMATCH';
  END IF;
END;
$native_coin_preflight$;

-- Convert every live and historical Coin amount exactly once.
-- Rupiah amounts, timestamps, expiry dates, statuses, ids and idempotency keys stay unchanged.
-- Remove the old per-session x100 guard before changing the snapshot marker to 1.
ALTER TABLE androiddb_v0.coin_rental_sessions
  DROP CONSTRAINT IF EXISTS coin_rental_sessions_coin_scale_check;

UPDATE androiddb_v0.coin_wallets
SET balance=round(balance/100,8),updated_at=clock_timestamp();

UPDATE androiddb_v0.coin_topup_orders
SET coin_amount=round(coin_amount/100,8)
WHERE coin_amount<>0;

UPDATE androiddb_v0.coin_lots
SET original_coins=round(original_coins/100,8),
    remaining_coins=round(remaining_coins/100,8)
WHERE original_coins<>0 OR remaining_coins<>0;

UPDATE androiddb_v0.coin_ledger
SET amount_coins=round(amount_coins/100,8),
    balance_after=round(balance_after/100,8)
WHERE amount_coins<>0 OR balance_after<>0;

UPDATE androiddb_v0.pc_coin_rates
SET hourly_coins=round(hourly_coins/100,8),updated_at=clock_timestamp()
WHERE hourly_coins<>0;

UPDATE androiddb_v0.sessions
SET reserved_coins=round(reserved_coins/100,8),
    debited_coins=round(debited_coins/100,8)
WHERE reserved_coins<>0 OR debited_coins<>0;

UPDATE androiddb_v0.rental_pcs
SET hourly_coin_units=(hourly_coin_units/100),
    updated_at=clock_timestamp()
WHERE hourly_coin_units<>0;

UPDATE androiddb_v0.coin_rental_sessions
SET hourly_coin_units=(hourly_coin_units/100),
    debited_coin_units=round(debited_coin_units/100,8),
    coin_scale=1,
    updated_at=clock_timestamp()
WHERE hourly_coin_units<>0 OR debited_coin_units<>0 OR coin_scale<>1;

UPDATE androiddb_v0.coin_session_billing_events
SET charged_coin_units=round(charged_coin_units/100,8)
WHERE charged_coin_units<>0;

-- Set the persisted singleton to scale 1 before adding the strict scale=1 check.
UPDATE androiddb_v0.coin_unit_config
SET coin_scale=1,coin_price_rupiah=10,updated_at=clock_timestamp()
WHERE singleton IS TRUE;

-- Keep the compatibility metadata field, but constrain it to 1. It no longer scales values.
ALTER TABLE androiddb_v0.coin_unit_config
  ALTER COLUMN coin_scale SET DEFAULT 1;
ALTER TABLE androiddb_v0.coin_unit_config
  DROP CONSTRAINT IF EXISTS coin_unit_config_coin_scale_check;
ALTER TABLE androiddb_v0.coin_unit_config
  ADD CONSTRAINT coin_unit_config_coin_scale_check CHECK (coin_scale=1);

ALTER TABLE androiddb_v0.coin_rental_sessions
  ALTER COLUMN coin_scale SET DEFAULT 1;
ALTER TABLE androiddb_v0.coin_rental_sessions
  DROP CONSTRAINT IF EXISTS coin_rental_sessions_coin_scale_check;
ALTER TABLE androiddb_v0.coin_rental_sessions
  ADD CONSTRAINT coin_rental_sessions_coin_scale_check CHECK (coin_scale=1);

ALTER TABLE androiddb_v0.rental_pcs
  DROP CONSTRAINT IF EXISTS rental_pcs_hourly_coin_units_check;
ALTER TABLE androiddb_v0.rental_pcs
  ADD CONSTRAINT rental_pcs_hourly_coin_units_check
  CHECK (hourly_coin_units BETWEEN 1 AND 100000000);

ALTER TABLE androiddb_v0.coin_rental_sessions
  DROP CONSTRAINT IF EXISTS coin_rental_sessions_hourly_coin_units_check;
ALTER TABLE androiddb_v0.coin_rental_sessions
  ADD CONSTRAINT coin_rental_sessions_hourly_coin_units_check
  CHECK (hourly_coin_units BETWEEN 1 AND 100000000);

-- Optional multiplier metadata existed only in an earlier preview. Pin it to 1 if present.
DO $native_coin_marker$
BEGIN
  IF EXISTS(
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='coin_unit_config'
      AND column_name='coin_value_multiplier'
  ) THEN
    EXECUTE 'UPDATE androiddb_v0.coin_unit_config SET coin_value_multiplier=1 WHERE singleton IS TRUE';
  END IF;
END;
$native_coin_marker$;

-- Rewrite the live functions that previously divided by 100, checked scale=100,
-- or validated tariffs as Rupiah*10. pg_get_functiondef preserves all existing
-- auth, tenant, expiry, FIFO, idempotency, reservation and lock behavior.
DO $native_coin_functions$
DECLARE
  v_signature text;
  v_oid oid;
  v_definition text;
  v_rewritten text;
  v_required text[] := ARRAY[
    'api.androiddb_v0_admin_dashboard(text,integer)',
    'api.androiddb_v0_admin_agent_list(text)',
    'api.androiddb_v0_admin_set_device_rate(text,uuid,text)',
    'api.androiddb_v0_remote_coin_create_topup(text,bigint,text)',
    'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)',
    'api.androiddb_v0_remote_session_status(text)',
    'api.androiddb_v0_remote_dashboard(text)',
    'api.androiddb_v0_remote_request_session(text,uuid,text)',
    'api.androiddb_v0_admin_set_device_custom_rate(text,uuid,text,integer,integer)',
    'api.androiddb_v0_admin_agent_pair_manual(text,text,text,text,integer,integer)',
    'api.androiddb_v0_admin_agent_update_pc_manual(text,uuid,text,text,integer,integer)',
    'api.androiddb_v0_admin_agent_pair(text,text,text,text)',
    'api.androiddb_v0_admin_agent_update_pc(text,uuid,text,text)',
    'api.androiddb_v0_admin_set_device_custom_rate_rp10_legacy(text,uuid,text,integer,integer)',
    'api.androiddb_v0_admin_agent_pair_manual_rp10_legacy(text,text,text,text,integer,integer)',
    'api.androiddb_v0_admin_agent_update_pc_manual_rp10_legacy(text,uuid,text,text,integer,integer)'
  ];
BEGIN
  FOREACH v_signature IN ARRAY v_required LOOP
    v_oid:=to_regprocedure(v_signature);
    IF v_oid IS NULL THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_NATIVE_COIN_FUNCTION_MISSING:%',v_signature;
    END IF;

    v_definition:=pg_get_functiondef(v_oid);
    v_rewritten:=v_definition;

    -- Native Coin is the database value: do not divide output by 100.
    v_rewritten:=replace(v_rewritten,'/100','');

    -- The fixed denominator metadata is now 1, not 100.
    v_rewritten:=replace(v_rewritten,'unit_scale<>100','unit_scale<>1');
    v_rewritten:=replace(v_rewritten,'''coin_unit_scale'',100','''coin_unit_scale'',1');

    -- Rp10 per Coin: Rp6,000 -> 600 Coin, not 60,000 internal units.
    v_rewritten:=replace(v_rewritten,'coin_units:=60000','coin_units:=600');
    v_rewritten:=replace(v_rewritten,'coin_units:=70000','coin_units:=700');
    v_rewritten:=replace(v_rewritten,'coin_units:=80000','coin_units:=800');

    -- Manual tariff input is a Coin amount, so it equals Rupiah / 10.
    v_rewritten:=replace(
      v_rewritten,
      'p_hourly_coin_units::bigint<>p_hourly_rupiah::bigint*10',
      'p_hourly_rupiah::bigint%10<>0 OR p_hourly_coin_units::bigint<>p_hourly_rupiah::bigint/10'
    );

    IF v_rewritten=v_definition THEN
      -- Some of the selected helpers may already express Coin amounts directly;
      -- the config value of 1 is sufficient for those functions.
      NULL;
    ELSE
      EXECUTE v_rewritten;
    END IF;

    IF position('/100' IN v_rewritten)>0
       OR position('unit_scale<>100' IN v_rewritten)>0
       OR position('coin_units:=60000' IN v_rewritten)>0
       OR position('coin_units:=70000' IN v_rewritten)>0
       OR position('coin_units:=80000' IN v_rewritten)>0
       OR position('p_hourly_rupiah::bigint*10' IN v_rewritten)>0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_NATIVE_COIN_REWRITE_INCOMPLETE:%',v_signature;
    END IF;
  END LOOP;
END;
$native_coin_functions$;

-- A final guard prevents a partial or double conversion from being accepted.
DO $native_coin_postcheck$
BEGIN
  IF (SELECT coin_scale<>1 OR coin_price_rupiah<>10
      FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_NATIVE_COIN_CONFIG_POSTCHECK_FAILED';
  END IF;
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.rental_pcs
    WHERE hourly_coin_units::numeric<>hourly_rupiah::numeric/10
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_NATIVE_PC_RATE_POSTCHECK_FAILED';
  END IF;
  IF EXISTS(SELECT 1 FROM androiddb_v0.coin_rental_sessions WHERE coin_scale<>1) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_NATIVE_SESSION_SCALE_POSTCHECK_FAILED';
  END IF;
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.rental_pcs
    WHERE hourly_coin_units::numeric=hourly_rupiah::numeric*10
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_X100_PC_RATE_STILL_PRESENT';
  END IF;
END;
$native_coin_postcheck$;

UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_036_coin_native_rp10',
    source_ref='NATIVE_COIN_036'
WHERE singleton
  AND runtime_role='stardesk_v0_runtime'
  AND api_login_role='stardesk_v0_login';

COMMIT;
