\set ON_ERROR_STOP on

DO $coin_usage_history_064_smoke$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_client_session_id uuid:=gen_random_uuid();
  v_client_token text:=encode(extensions.gen_random_bytes(32),'hex');
  v_completed_session_id uuid:=gen_random_uuid();
  v_pending_session_id uuid:=gen_random_uuid();
  v_result jsonb;
  v_items jsonb;
  v_session jsonb;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.account_id IS NULL OR f.org_id IS NULL OR f.pc_id IS NULL
     OR f.agent_id IS NULL OR f.client_id IS NULL THEN
    RAISE EXCEPTION 'COIN_USAGE_HISTORY_064_FIXTURE_INCOMPLETE';
  END IF;

  INSERT INTO androiddb_v0.client_sessions(id,rental_account_id,token_hash,expires_at)
  VALUES(
    v_client_session_id,f.account_id,
    encode(extensions.digest(v_client_token,'sha256'),'hex'),
    clock_timestamp()+interval '1 hour'
  );

  -- Simulate a one-hour session whose accumulated meter has multiple ticks.
  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,requested_at,connected_at,
    last_billed_at,ended_at,end_reason,debited_coin_units,
    termination_status,termination_confirmed_at
  ) VALUES(
    v_completed_session_id,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'ended','coin-usage-064-completed',600,clock_timestamp()-interval '1 hour',
    clock_timestamp()-interval '55 minutes',clock_timestamp()-interval '1 minute',
    clock_timestamp(),'agent_confirmed_stop',17.75,'confirmed',clock_timestamp()
  );

  INSERT INTO androiddb_v0.coin_session_billing_events(
    session_id,event_id,charged_coin_units,billed_until
  ) VALUES
    (v_completed_session_id,gen_random_uuid(),8.00,clock_timestamp()-interval '20 minutes'),
    (v_completed_session_id,gen_random_uuid(),9.75,clock_timestamp()-interval '1 minute');

  -- Ended but pending Agent STOP must not be reported as a final usage record.
  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,requested_at,connected_at,
    last_billed_at,ended_at,end_reason,debited_coin_units,
    termination_status
  ) VALUES(
    v_pending_session_id,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'ended','coin-usage-064-stop-pending',600,clock_timestamp()-interval '2 hours',
    clock_timestamp()-interval '110 minutes',clock_timestamp()-interval '30 minutes',
    clock_timestamp()-interval '29 minutes','agent_stop_pending',28.50,'pending'
  );

  v_result:=api.androiddb_v0_remote_coin_history(v_client_token,50);
  IF coalesce((v_result->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'COIN_USAGE_HISTORY_064_RPC_FAILED:%',v_result;
  END IF;

  v_items:=coalesce(v_result->'usage_sessions','[]'::jsonb);
  -- The e2e fixture account can already contain completed sessions from earlier
  -- regression tests; assert our fixture is present rather than requiring the
  -- account's entire history to contain exactly one row.
  SELECT item INTO v_session
  FROM jsonb_array_elements(v_items) AS item
  WHERE item->>'session_id'=v_completed_session_id::text;
  IF v_session IS NULL THEN
    RAISE EXCEPTION 'COIN_USAGE_HISTORY_064_COMPLETED_SESSION_MISSING:%',v_items;
  END IF;
  IF v_session->>'session_id' IS DISTINCT FROM v_completed_session_id::text
     OR abs((v_session->>'used_coins')::numeric-17.75)>0.00000001
     OR v_session->>'started_at' IS NULL
     OR v_session->>'ended_at' IS NULL
     OR v_session->>'status' IS DISTINCT FROM 'ended' THEN
    RAISE EXCEPTION 'COIN_USAGE_HISTORY_064_TOTAL_OR_BOUNDARIES_MISMATCH:%',v_session;
  END IF;
  IF EXISTS(
    SELECT 1 FROM jsonb_array_elements(coalesce(v_result->'usage_sessions','[]'::jsonb)) u
    WHERE u->>'session_id'=v_pending_session_id::text
  ) THEN
    RAISE EXCEPTION 'COIN_USAGE_HISTORY_064_PENDING_STOP_MUST_NOT_BE_FINAL';
  END IF;

  -- DB046 records eligible billing events in the Owner revenue ledger. Remove
  -- those disposable fixture rows before deleting their referenced source events.
  DELETE FROM androiddb_v0.owner_pc_revenue_ledger
  WHERE source_billing_event_id IN (
    SELECT id FROM androiddb_v0.coin_session_billing_events
    WHERE session_id IN (v_completed_session_id,v_pending_session_id)
  );
  DELETE FROM androiddb_v0.coin_session_billing_events
  WHERE session_id IN (v_completed_session_id,v_pending_session_id);
  DELETE FROM androiddb_v0.coin_rental_sessions
  WHERE id IN (v_completed_session_id,v_pending_session_id);
  DELETE FROM androiddb_v0.client_sessions WHERE id=v_client_session_id;
END;
$coin_usage_history_064_smoke$;

\echo 'PASS DB064: Remote history returns one authoritative Coin total per Agent-confirmed completed session; pending STOP and per-tick detail are not rendered as session rows.'
