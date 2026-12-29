-- DB064: expose one authoritative Coin usage total per completed Remote rental session.
-- This is a read-only extension to the existing Remote coin-history RPC.
-- Billing ticks, Coin ledger rows, wallet balances and session settlement are unchanged.
BEGIN;

DO $coin_usage_history_064_preflight$
DECLARE
  v_price integer;
  v_scale integer;
BEGIN
  IF to_regclass('androiddb_v0.coin_rental_sessions') IS NULL
     OR to_regclass('androiddb_v0.coin_session_billing_events') IS NULL
     OR to_regclass('androiddb_v0.coin_unit_config') IS NULL
     OR to_regprocedure('private.androiddb_v0_get_client(text)') IS NULL THEN
    RAISE EXCEPTION 'COIN_USAGE_HISTORY_064_REQUIRED_OBJECT_MISSING';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='coin_rental_sessions'
      AND column_name='debited_coin_units'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='coin_rental_sessions'
      AND column_name='connected_at'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='coin_rental_sessions'
      AND column_name='ended_at'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='coin_rental_sessions'
      AND column_name='termination_status'
  ) THEN
    RAISE EXCEPTION 'COIN_USAGE_HISTORY_064_SESSION_COLUMNS_MISSING';
  END IF;

  SELECT coin_price_rupiah,coin_scale INTO v_price,v_scale
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE;
  IF v_price IS DISTINCT FROM 10 OR v_scale IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'COIN_USAGE_HISTORY_064_REQUIRES_NATIVE_RP10_COIN_SCALE_1';
  END IF;
END;
$coin_usage_history_064_preflight$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_coin_history(
  p_session_token text,p_limit integer DEFAULT 50
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  led jsonb;
  ord jsonb;
  v_usage_sessions jsonb;
  bal numeric(28,8);
  unit_scale integer;
  lim integer:=greatest(1,least(100,coalesce(p_limit,50)));
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT coin_scale INTO unit_scale
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
  VALUES(c.rental_account_id) ON CONFLICT DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets
  WHERE rental_account_id=c.rental_account_id FOR UPDATE;
  bal:=private.androiddb_v0_expire_wallet(w.id);

  -- Preserve the full existing transaction payload for compatibility.
  -- The Remote APK hides session_debit tick rows from the transaction list and
  -- renders the aggregate below once per completed session.
  SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb)
  INTO led
  FROM (
    SELECT event_type,amount_coins,balance_after,reference_type,reference_id,created_at
    FROM androiddb_v0.coin_ledger
    WHERE wallet_id=w.id
    ORDER BY created_at DESC
    LIMIT lim
  ) x;

  SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb)
  INTO ord
  FROM (
    SELECT id,amount_rupiah,coin_amount,expiry_days,status,created_at,approved_at,expires_at
    FROM androiddb_v0.coin_topup_orders
    WHERE rental_account_id=c.rental_account_id
    ORDER BY created_at DESC
    LIMIT lim
  ) x;

  -- A connected session is shown only after the Agent confirms STOP.
  -- debited_coin_units is the DB's cumulative per-session meter total; do not
  -- sum the limited per-tick ledger slice (which may omit older ticks).
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'session_id',x.session_id,
      'started_at',x.started_at,
      'ended_at',x.ended_at,
      'used_coins',x.used_coins,
      'end_reason',x.end_reason,
      'status',x.status
    )
    ORDER BY x.ended_at DESC,x.started_at DESC
  ),'[]'::jsonb)
  INTO v_usage_sessions
  FROM (
    SELECT
      rs.id AS session_id,
      rs.connected_at AS started_at,
      rs.ended_at,
      greatest(0,rs.debited_coin_units)::numeric(28,8) AS used_coins,
      rs.end_reason,
      rs.status
    FROM androiddb_v0.coin_rental_sessions rs
    WHERE rs.rental_account_id=c.rental_account_id
      AND rs.connected_at IS NOT NULL
      AND rs.ended_at IS NOT NULL
      AND rs.status IN ('ended','failed')
      AND rs.termination_status='confirmed'
    ORDER BY rs.ended_at DESC,rs.connected_at DESC
    LIMIT lim
  ) x;

  RETURN jsonb_build_object(
    'ok',true,
    'balance',bal,
    'ledger',led,
    'orders',ord,
    'usage_sessions',v_usage_sessions,
    'coin_unit_scale',unit_scale
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_remote_coin_history(text,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_coin_history(text,integer)
  TO stardesk_v0_runtime,stardesk_v0_login;

DO $coin_usage_history_064_privilege_check$
BEGIN
  IF NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_remote_coin_history(text,integer)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login','api.androiddb_v0_remote_coin_history(text,integer)','EXECUTE') THEN
    RAISE EXCEPTION 'COIN_USAGE_HISTORY_064_PRIVILEGE_POSTFLIGHT_FAILED';
  END IF;
END;
$coin_usage_history_064_privilege_check$;

COMMENT ON FUNCTION api.androiddb_v0_remote_coin_history(text,integer)
  IS 'STAR_DESK_REMOTE_COIN_USAGE_HISTORY_064';

DO $coin_usage_history_064_marker_check$
BEGIN
  IF obj_description('api.androiddb_v0_remote_coin_history(text,integer)'::regprocedure,'pg_proc')
       IS DISTINCT FROM 'STAR_DESK_REMOTE_COIN_USAGE_HISTORY_064' THEN
    RAISE EXCEPTION 'COIN_USAGE_HISTORY_064_MARKER_POSTFLIGHT_FAILED';
  END IF;
END;
$coin_usage_history_064_marker_check$;

COMMIT;
