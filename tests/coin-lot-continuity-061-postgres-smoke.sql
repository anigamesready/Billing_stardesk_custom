\set ON_ERROR_STOP on

-- Run only after the isolated DB053 + DB054/055/056/057/058/059/061 integration baseline.
-- This test intentionally keeps distinct lot rows: expiry and ledger provenance
-- belong to each top-up. "Merge" means one live rental wallet/debit stream across FIFO lots.
BEGIN;

DO $coin_lot_continuity_061_smoke$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_session_id uuid:=gen_random_uuid();
  v_second_lot_id uuid:=gen_random_uuid();
  v_event_id uuid:=gen_random_uuid();
  v_replay jsonb;
  v_result jsonb;
  v_now timestamptz:=clock_timestamp();
  v_finish timestamptz;
  v_expiry_finish timestamptz;
  v_seconds numeric;
  v_first_remaining numeric;
  v_second_remaining numeric;
  v_wallet_balance numeric;
  v_charged numeric;
  v_session_status text;
  v_end_reason text;
  v_active_pointer uuid;
  v_pending_stop_count integer;
  v_ledger_count integer;
  v_event_count integer;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.account_id IS NULL OR f.pc_id IS NULL OR f.agent_id IS NULL
     OR f.client_id IS NULL OR f.wallet_id IS NULL OR f.lot_id IS NULL THEN
    RAISE EXCEPTION 'COIN_LOT_061_FIXTURE_INCOMPLETE';
  END IF;

  -- Clear only disposable fixture sessions. The neutral reason deliberately
  -- does not invoke the production unsafe-stop trigger.
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),
      end_reason='coin_lot_061_fixture_reset',updated_at=clock_timestamp()
  WHERE (rental_account_id=f.account_id OR rental_pc_id=f.pc_id)
    AND status IN ('requested','connected');

  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=NULL,
      stardesk_session_active=false,
      stardesk_session_state='idle',
      last_stardesk_session_state_at=clock_timestamp(),
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  UPDATE androiddb_v0.agent_stop_commands
  SET status='failed',
      details=details||jsonb_build_object('test_fixture_reset','coin_lot_061'),
      updated_at=clock_timestamp()
  WHERE agent_device_id=f.agent_id AND status='pending';

  -- Two distinct valid lots: oldest 500 Coin + newest 2,000 Coin.
  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=0
  WHERE wallet_id=f.wallet_id;

  UPDATE androiddb_v0.coin_lots
  SET original_coins=500,
      remaining_coins=500,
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
    'connected','coin-lot-061-'||gen_random_uuid()::text,700,1,
    clock_timestamp(),clock_timestamp()
  );

  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=v_session_id,
      stardesk_session_active=true,
      stardesk_session_state='active',
      last_stardesk_session_state_at=clock_timestamp(),
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  -- ETA uses the combined wallet balance and advances across the full FIFO queue.
  v_finish:=private.androiddb_v0_coin_projected_end_at(v_session_id);
  v_seconds:=extract(epoch FROM (v_finish-clock_timestamp()));
  IF v_finish IS NULL OR abs(v_seconds-(2500::numeric*3600/700))>8 THEN
    RAISE EXCEPTION
      'COIN_LOT_061_COMBINED_ETA_FAILED: expected about % seconds, got %',
      2500::numeric*3600/700,v_seconds;
  END IF;

  -- A lot that expires before its own spend duration contributes only until
  -- expiry. The following lot becomes spendable without closing the session.
  UPDATE androiddb_v0.coin_lots
  SET expires_at=clock_timestamp()+interval '30 minutes'
  WHERE id=f.lot_id;
  v_expiry_finish:=private.androiddb_v0_coin_projected_end_at(v_session_id);
  v_seconds:=extract(epoch FROM (v_expiry_finish-clock_timestamp()));
  IF v_expiry_finish IS NULL
     OR abs(v_seconds-(1800::numeric+(2000::numeric*3600/700)))>8 THEN
    RAISE EXCEPTION
      'COIN_LOT_061_EXPIRY_AWARE_ETA_FAILED: expected about % seconds, got %',
      1800::numeric+(2000::numeric*3600/700),v_seconds;
  END IF;

  -- Restore the oldest lot to a future expiry before real debit. One billing
  -- event charges one hour across both lots while the same session stays CONNECTED.
  UPDATE androiddb_v0.coin_lots
  SET expires_at=clock_timestamp()+interval '5 days'
  WHERE id=f.lot_id;

  UPDATE androiddb_v0.coin_rental_sessions
  SET last_billed_at=clock_timestamp()-interval '1 hour',
      updated_at=clock_timestamp()
  WHERE id=v_session_id;

  v_result:=private.androiddb_v0_coin_rental_charge(
    v_session_id,v_event_id,clock_timestamp()
  );

  SELECT remaining_coins INTO v_first_remaining
  FROM androiddb_v0.coin_lots WHERE id=f.lot_id;
  SELECT remaining_coins INTO v_second_remaining
  FROM androiddb_v0.coin_lots WHERE id=v_second_lot_id;
  SELECT balance INTO v_wallet_balance
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  SELECT charged_coin_units INTO v_charged
  FROM androiddb_v0.coin_session_billing_events
  WHERE session_id=v_session_id AND event_id=v_event_id;
  SELECT status,end_reason INTO v_session_status,v_end_reason
  FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id;
  SELECT active_coin_session_id INTO v_active_pointer
  FROM androiddb_v0.agent_devices WHERE id=f.agent_id;

  SELECT count(*) INTO v_pending_stop_count
  FROM androiddb_v0.agent_stop_commands
  WHERE agent_device_id=f.agent_id AND status='pending';
  SELECT count(*) INTO v_ledger_count
  FROM androiddb_v0.coin_ledger
  WHERE event_type='session_debit'
    AND reference_type='coin_rental_session'
    AND reference_id=v_session_id::text
    AND idempotency_key LIKE 'coin-session:'||v_session_id::text||':'||v_event_id::text||':%';
  SELECT count(*) INTO v_event_count
  FROM androiddb_v0.coin_session_billing_events
  WHERE session_id=v_session_id AND event_id=v_event_id;

  IF abs(coalesce(v_charged,0)-700)>0.10
     OR v_first_remaining<>0
     OR abs(v_second_remaining-1800)>0.10
     OR abs(v_wallet_balance-1800)>0.10
     OR v_session_status<>'connected'
     OR v_result->>'status'<>'connected'
     OR v_end_reason IS NOT NULL
     OR v_active_pointer IS DISTINCT FROM v_session_id
     OR v_pending_stop_count<>0
     OR v_ledger_count<>2
     OR v_event_count<>1
     OR coalesce((v_result->>'coin_exhausted')::boolean,true) IS NOT FALSE THEN
    RAISE EXCEPTION
      'COIN_LOT_061_CONTINUITY_OR_FIFO_FAILED: result %, first %, second %, wallet %, status %, reason %, pointer %, stops %, ledger %, events %',
      v_result,v_first_remaining,v_second_remaining,v_wallet_balance,
      v_session_status,v_end_reason,v_active_pointer,v_pending_stop_count,
      v_ledger_count,v_event_count;
  END IF;

  -- Replay the exact same event: it must be idempotent and must not debit again.
  v_replay:=private.androiddb_v0_coin_rental_charge(
    v_session_id,v_event_id,clock_timestamp()
  );

  IF coalesce((v_replay->>'idempotent')::boolean,false) IS NOT TRUE
     OR (SELECT balance FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id)
          IS DISTINCT FROM v_wallet_balance
     OR (SELECT count(*) FROM androiddb_v0.coin_session_billing_events
         WHERE session_id=v_session_id AND event_id=v_event_id)<>1
     OR (SELECT count(*) FROM androiddb_v0.coin_ledger
         WHERE event_type='session_debit'
           AND reference_id=v_session_id::text
           AND idempotency_key LIKE 'coin-session:'||v_session_id::text||':'||v_event_id::text||':%')<>2
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id)<>'connected' THEN
    RAISE EXCEPTION 'COIN_LOT_061_IDEMPOTENT_REPLAY_FAILED: %',v_replay;
  END IF;
END;
$coin_lot_continuity_061_smoke$;

ROLLBACK;

\echo 'PASS: one rental tick consumes oldest and next Coin lots FIFO, keeps the same rental CONNECTED, emits no STOP, preserves lot provenance, handles expiry-aware ETA, and is idempotent.'
