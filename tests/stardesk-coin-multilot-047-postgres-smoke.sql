\set ON_ERROR_STOP on

-- Run only in the disposable PostgreSQL test database after DB047 is applied.
-- Requires e2e_coin_rp10_fixture from tests/stardesk-native-coin-036-postgres-smoke.sql.
BEGIN;

DO $coin_multilot_047_smoke$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_session_id uuid:=gen_random_uuid();
  v_second_lot_id uuid:=gen_random_uuid();
  v_now timestamptz:=clock_timestamp();
  v_finish timestamptz;
  v_expected_seconds numeric;
  v_actual_seconds numeric;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.account_id IS NULL OR f.pc_id IS NULL OR f.agent_id IS NULL OR f.client_id IS NULL OR f.wallet_id IS NULL OR f.lot_id IS NULL THEN
    RAISE EXCEPTION 'COIN047_SMOKE_FIXTURE_INCOMPLETE';
  END IF;

  -- Free the disposable PC/account fixture from any previous smoke session.
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='coin047_smoke_reset'
  WHERE rental_account_id=f.account_id AND status IN ('requested','connected');
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='coin047_smoke_pc_reset'
  WHERE rental_pc_id=f.pc_id AND status IN ('requested','connected');

  -- Simulate the owner's case: an older 500-Coin top-up plus a newer 2,000-Coin top-up.
  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=0
  WHERE wallet_id=f.wallet_id;

  UPDATE androiddb_v0.coin_lots
  SET original_coins=500,remaining_coins=500,
      expires_at=v_now+interval '5 days',
      created_at=v_now-interval '1 day'
  WHERE id=f.lot_id AND wallet_id=f.wallet_id;

  INSERT INTO androiddb_v0.coin_lots(
    id,wallet_id,original_coins,remaining_coins,expires_at,created_at
  ) VALUES(
    v_second_lot_id,f.wallet_id,2000,2000,
    v_now+interval '7 days',v_now
  );

  UPDATE androiddb_v0.coin_wallets
  SET balance=2500,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    v_session_id,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','coin047-two-valid-lots-'||gen_random_uuid()::text,700,1,
    v_now,v_now
  );

  v_finish:=private.androiddb_v0_coin_projected_end_at(v_session_id);
  v_expected_seconds:=2500::numeric*3600/700;
  v_actual_seconds:=extract(epoch FROM (v_finish-v_now));

  IF v_finish IS NULL OR abs(v_actual_seconds-v_expected_seconds)>5 THEN
    RAISE EXCEPTION 'COIN047_TWO_UNEXPIRED_LOTS_NOT_AGGREGATED: expected % seconds, got % seconds (finish %)',
      v_expected_seconds,v_actual_seconds,v_finish;
  END IF;
END;
$coin_multilot_047_smoke$;

ROLLBACK;

\echo 'PASS: DB047 estimates the combined duration of a 500-Coin older lot and a 2,000-Coin newer lot.';
