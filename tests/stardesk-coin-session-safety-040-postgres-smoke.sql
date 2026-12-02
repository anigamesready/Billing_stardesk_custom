\set ON_ERROR_STOP on

-- Full disposable PostgreSQL baseline: migrations 031-036 and native Coin fixtures.
\i tests/stardesk-native-coin-036-postgres-smoke.sql

\echo 'Apply StarDesk Coin/session safety migration 040'
\i backend/android-db/migrations/040_remote_coin_session_safety.sql

DO $coin040_exact_zero$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_session_id uuid:=gen_random_uuid();
  v_event_id uuid:=gen_random_uuid();
  v_result jsonb;
  v_duplicate jsonb;
  v_wallet numeric(20,8);
  v_lot numeric(20,8);
  v_command_id uuid;
  v_command_count integer;
  v_agent_token text:='ci-agent-token-040-exact-zero';
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;

  -- The 036 test leaves one connected smoke session; close only this fixture row.
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='smoke_fixture_complete'
  WHERE rental_account_id=f.account_id AND status='connected';

  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=5,original_coins=5,
      expires_at=clock_timestamp()+interval '5 days'
  WHERE id=f.lot_id;
  UPDATE androiddb_v0.coin_wallets
  SET balance=5,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;

  UPDATE androiddb_v0.agent_devices
  SET agent_token_hash=encode(extensions.digest(v_agent_token,'sha256'),'hex'),
      status='online',last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp(),
      stardesk_session_active=true,stardesk_session_state='active',
      active_coin_session_id=NULL,updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    v_session_id,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','coin040-exact-zero-session',600,1,
    clock_timestamp()-interval '30 seconds',
    clock_timestamp()-interval '30 seconds'
  );

  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=v_session_id
  WHERE id=f.agent_id;

  -- 5 Coin at 600 Coin/hour is exactly 30 seconds: the same tick must END.
  v_result:=private.androiddb_v0_coin_rental_charge(
    v_session_id,v_event_id,
    (SELECT last_billed_at+interval '30 seconds'
     FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id)
  );

  SELECT balance INTO v_wallet
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  SELECT remaining_coins INTO v_lot
  FROM androiddb_v0.coin_lots WHERE id=f.lot_id;

  IF coalesce((v_result->>'coin_exhausted')::boolean,false) IS NOT TRUE
     OR v_result->>'status'<>'ended'
     OR v_result->>'end_reason'<>'coin_exhausted'
     OR v_wallet<>0 OR v_lot<>0 THEN
    RAISE EXCEPTION 'COIN040_EXACT_ZERO_NOT_CLOSED: result %, wallet %, lot %',
      v_result,v_wallet,v_lot;
  END IF;

  IF (SELECT termination_status FROM androiddb_v0.coin_rental_sessions
      WHERE id=v_session_id)<>'pending' THEN
    RAISE EXCEPTION 'COIN040_EXACT_ZERO_STOP_NOT_PENDING';
  END IF;

  SELECT stop_command_id INTO v_command_id
  FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id;
  IF v_command_id IS NULL THEN
    RAISE EXCEPTION 'COIN040_STOP_COMMAND_ID_MISSING';
  END IF;

  SELECT count(*) INTO v_command_count
  FROM androiddb_v0.agent_stop_commands
  WHERE agent_device_id=f.agent_id AND status='pending';
  IF v_command_count<>1 THEN
    RAISE EXCEPTION 'COIN040_EXPECT_ONE_DURABLE_STOP_COMMAND_GOT_%',v_command_count;
  END IF;

  v_duplicate:=private.androiddb_v0_coin_rental_charge(
    v_session_id,v_event_id,clock_timestamp()
  );
  SELECT balance INTO v_wallet
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  IF coalesce((v_duplicate->>'idempotent')::boolean,false) IS NOT TRUE OR v_wallet<>0 THEN
    RAISE EXCEPTION 'COIN040_EXACT_ZERO_REPLAY_DOUBLE_CHARGED: %, wallet %',
      v_duplicate,v_wallet;
  END IF;
END;
$coin040_exact_zero$;

DO $agent040_events$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_token text:='ci-agent-token-040-event-sequence';
  v_session_id uuid;
  v_second_session_id uuid;
  v_wrong_session_id uuid;
  v_event1 uuid:=gen_random_uuid();
  v_event2 uuid:=gen_random_uuid();
  v_event3 uuid:=gen_random_uuid();
  v_event4 uuid:=gen_random_uuid();
  v_request jsonb;
  v_status jsonb;
  v_connected jsonb;
  v_duplicate jsonb;
  v_stale jsonb;
  v_ended jsonb;
  v_context jsonb;
  v_pending jsonb;
  v_confirm jsonb;
  v_dash jsonb;
  v_host jsonb;
  v_before bigint;
  v_expiry timestamptz;
  v_server_time timestamptz;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;

  UPDATE androiddb_v0.agent_devices
  SET agent_token_hash=encode(extensions.digest(v_token,'sha256'),'hex'),
      status='online',last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp(),
      stardesk_session_active=false,stardesk_session_state='idle',
      active_coin_session_id=NULL,updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  -- Acknowledge the exact-zero Stop command before allowing another reservation.
  v_pending:=api.androiddb_v0_agent_pending_stop(v_token);
  IF coalesce((v_pending->>'stop_session_required')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'COIN040_PENDING_STOP_NOT_RETURNED: %',v_pending;
  END IF;
  v_confirm:=api.androiddb_v0_agent_confirm_stop(
    v_token,(v_pending->>'stop_command_id')::uuid,gen_random_uuid()
  );
  IF coalesce((v_confirm->>'confirmed')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'COIN040_PENDING_STOP_ACK_FAILED: %',v_confirm;
  END IF;

  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=10,original_coins=10,
      expires_at=clock_timestamp()+interval '5 days'
  WHERE id=f.lot_id;
  UPDATE androiddb_v0.coin_wallets
  SET balance=10,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;

  -- Exercise the real request function and ensure it exposes server expiry.
  v_request:=api.androiddb_v0_remote_request_session(
    f.client_token,f.pc_id,'coin040-event-v2-session'
  );
  v_session_id:=(v_request->>'session_id')::uuid;
  v_expiry:=(v_request->>'request_expires_at')::timestamptz;
  v_server_time:=(v_request->>'server_time')::timestamptz;
  IF v_session_id IS NULL OR v_expiry IS NULL OR v_server_time IS NULL
     OR v_expiry<v_server_time+interval '89 seconds'
     OR v_expiry>v_server_time+interval '91 seconds' THEN
    RAISE EXCEPTION 'COIN040_REQUEST_EXPIRY_NOT_SERVER_90_SECONDS: %',v_request;
  END IF;

  v_status:=api.androiddb_v0_remote_session_status(f.client_token);
  IF (v_status->'session'->>'request_expires_at')::timestamptz IS NULL THEN
    RAISE EXCEPTION 'COIN040_SESSION_STATUS_REQUEST_EXPIRY_MISSING: %',v_status;
  END IF;

  -- Keep a real, ended historical session row so the stale-event receipt FK
  -- validates the referenced session while the Agent active-session binding differs.
  v_wrong_session_id:=gen_random_uuid();
  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,
    request_expires_at,ended_at,end_reason
  ) VALUES(
    v_wrong_session_id,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'ended','coin040-stale-historical-session',600,1,
    clock_timestamp()-interval '2 minutes',clock_timestamp()-interval '2 minutes',
    'previous_session_ended'
  );

  v_context:=api.androiddb_v0_agent_session_context(v_token);
  v_before:=(v_context->>'last_session_event_seq')::bigint;

  v_connected:=api.androiddb_v0_agent_stardesk_session_event_v2(
    v_token,'connected',v_session_id,v_before+1,v_event1
  );
  IF v_connected->>'status'<>'connected'
     OR (SELECT active_coin_session_id FROM androiddb_v0.agent_devices WHERE id=f.agent_id)<>v_session_id THEN
    RAISE EXCEPTION 'COIN040_SESSION_BOUND_CONNECT_FAILED: %',v_connected;
  END IF;

  -- Every Remote client sees this PC as in-use, without the other account ID.
  v_dash:=api.androiddb_v0_remote_dashboard(f.client_token);
  SELECT value INTO v_host
  FROM jsonb_array_elements(v_dash->'hosts')
  WHERE value->>'device_id'=f.pc_id::text;
  IF v_host IS NULL
     OR coalesce((v_host->>'active_coin_session')::boolean,false) IS NOT TRUE
     OR (v_host->>'active_session_started_at')::timestamptz IS NULL
     OR (v_host->>'active_session_duration_seconds')::numeric<0
     OR (v_host->>'active_session_projected_end_at')::timestamptz IS NULL
     OR v_host->>'availability_reason'<>'SESSION_ACTIVE'
     OR coalesce((v_host->>'available')::boolean,true) IS TRUE THEN
    RAISE EXCEPTION 'COIN040_GLOBAL_PC_SESSION_PROJECTION_INVALID: %',v_host;
  END IF;

  v_status:=api.androiddb_v0_remote_session_status(f.client_token);
  IF (v_status->'session'->>'projected_end_at')::timestamptz IS NULL THEN
    RAISE EXCEPTION 'COIN040_ACCOUNT_SESSION_PROJECTION_MISSING: %',v_status;
  END IF;

  v_duplicate:=api.androiddb_v0_agent_stardesk_session_event_v2(
    v_token,'connected',v_session_id,v_before+1,v_event1
  );
  IF coalesce((v_duplicate->>'idempotent')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'COIN040_EVENT_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  -- A stale ENDED from another session must not stop or settle the current renter.
  v_stale:=api.androiddb_v0_agent_stardesk_session_event_v2(
    v_token,'ended',v_wrong_session_id,v_before+2,v_event2
  );
  IF coalesce((v_stale->>'ignored')::boolean,false) IS NOT TRUE
     OR v_stale->>'reason'<>'STALE_SESSION_EVENT'
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id)<>'connected'
     OR (SELECT active_coin_session_id FROM androiddb_v0.agent_devices WHERE id=f.agent_id)<>v_session_id THEN
    RAISE EXCEPTION 'COIN040_STALE_SESSION_EVENT_CHANGED_CURRENT_SESSION: %',v_stale;
  END IF;

  v_ended:=api.androiddb_v0_agent_stardesk_session_event_v2(
    v_token,'ended',v_session_id,v_before+3,v_event3
  );
  IF v_ended->>'status'<>'ended'
     OR (SELECT stardesk_session_state FROM androiddb_v0.agent_devices WHERE id=f.agent_id)<>'idle'
     OR (SELECT active_coin_session_id FROM androiddb_v0.agent_devices WHERE id=f.agent_id) IS NOT NULL THEN
    RAISE EXCEPTION 'COIN040_SESSION_BOUND_ENDED_FAILED: %',v_ended;
  END IF;

  v_context:=api.androiddb_v0_agent_session_context(v_token);
  IF (v_context->>'last_session_event_seq')::bigint<>(v_before+3) THEN
    RAISE EXCEPTION 'COIN040_EVENT_SEQUENCE_NOT_ADVANCED: %',v_context;
  END IF;

  -- A replay with an older sequence but a new UUID is ignored.
  v_stale:=api.androiddb_v0_agent_stardesk_session_event_v2(
    v_token,'connected',v_session_id,v_before+1,gen_random_uuid()
  );
  IF coalesce((v_stale->>'ignored')::boolean,false) IS NOT TRUE
     OR v_stale->>'reason'<>'STALE_EVENT_SEQUENCE' THEN
    RAISE EXCEPTION 'COIN040_STALE_SEQUENCE_NOT_REJECTED: %',v_stale;
  END IF;

  -- An unreserved CONNECTED must queue a durable stop and fail closed.
  v_pending:=api.androiddb_v0_agent_stardesk_session_event_v2(
    v_token,'connected',NULL,v_before+4,gen_random_uuid()
  );
  IF coalesce((v_pending->>'stop_session_required')::boolean,false) IS NOT TRUE
     OR v_pending->>'host_state'<>'unknown'
     OR (SELECT stardesk_session_state FROM androiddb_v0.agent_devices WHERE id=f.agent_id)<>'unknown' THEN
    RAISE EXCEPTION 'COIN040_UNRESERVED_CONNECTION_NOT_BLOCKED: %',v_pending;
  END IF;

  v_pending:=api.androiddb_v0_agent_pending_stop(v_token);
  IF coalesce((v_pending->>'stop_session_required')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'COIN040_UNRESERVED_STOP_NOT_DURABLE: %',v_pending;
  END IF;
  v_confirm:=api.androiddb_v0_agent_confirm_stop(
    v_token,(v_pending->>'stop_command_id')::uuid,gen_random_uuid()
  );
  IF coalesce((v_confirm->>'confirmed')::boolean,false) IS NOT TRUE
     OR (SELECT stardesk_session_state FROM androiddb_v0.agent_devices WHERE id=f.agent_id)<>'idle' THEN
    RAISE EXCEPTION 'COIN040_UNRESERVED_STOP_CONFIRM_FAILED: %',v_confirm;
  END IF;

  -- If the Coin lot expires while the 90-second popup is open, CONNECTED is rejected
  -- and a Stop command is issued before a free session can begin.
  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=2,original_coins=2,
      expires_at=clock_timestamp()+interval '5 days'
  WHERE id=f.lot_id;
  UPDATE androiddb_v0.coin_wallets SET balance=2,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;
  UPDATE androiddb_v0.agent_devices
  SET status='online',last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp(),stardesk_session_active=false,
      stardesk_session_state='idle',active_coin_session_id=NULL,
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  v_request:=api.androiddb_v0_remote_request_session(
    f.client_token,f.pc_id,'coin040-zero-between-request-connect'
  );
  v_second_session_id:=(v_request->>'session_id')::uuid;
  IF v_second_session_id IS NULL THEN
    RAISE EXCEPTION 'COIN040_ZERO_BALANCE_TEST_RESERVATION_FAILED: %',v_request;
  END IF;

  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=0,expires_at=clock_timestamp()-interval '1 second'
  WHERE id=f.lot_id;
  UPDATE androiddb_v0.coin_wallets SET balance=0,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;

  v_context:=api.androiddb_v0_agent_session_context(v_token);
  v_pending:=api.androiddb_v0_agent_stardesk_session_event_v2(
    v_token,'connected',v_second_session_id,
    (v_context->>'last_session_event_seq')::bigint+1,gen_random_uuid()
  );
  IF coalesce((v_pending->>'stop_session_required')::boolean,false) IS NOT TRUE
     OR v_pending->>'status'<>'failed'
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_second_session_id)<>'failed' THEN
    RAISE EXCEPTION 'COIN040_ZERO_AT_CONNECT_ALLOWED_FREE_SESSION: %',v_pending;
  END IF;

  v_pending:=api.androiddb_v0_agent_pending_stop(v_token);
  IF coalesce((v_pending->>'stop_session_required')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'COIN040_ZERO_AT_CONNECT_STOP_NOT_QUEUED: %',v_pending;
  END IF;
  v_confirm:=api.androiddb_v0_agent_confirm_stop(
    v_token,(v_pending->>'stop_command_id')::uuid,gen_random_uuid()
  );
  IF coalesce((v_confirm->>'confirmed')::boolean,false) IS NOT TRUE
     OR (SELECT stardesk_session_state FROM androiddb_v0.agent_devices WHERE id=f.agent_id)<>'idle' THEN
    RAISE EXCEPTION 'COIN040_ZERO_AT_CONNECT_STOP_CONFIRM_FAILED: %',v_confirm;
  END IF;
END;
$agent040_events$;

DO $projection040$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_session_id uuid:=gen_random_uuid();
  v_second_lot_id uuid:=gen_random_uuid();
  v_eta timestamptz;
  v_now timestamptz:=clock_timestamp();
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;

  -- First 5-Coin lot expires in 10 seconds, so its unused remainder is lost.
  -- The second 5-Coin lot remains valid: projected end is ~40s, not 60s.
  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=5,original_coins=5,
      expires_at=clock_timestamp()+interval '10 seconds'
  WHERE id=f.lot_id;

  INSERT INTO androiddb_v0.coin_lots(
    id,wallet_id,original_coins,remaining_coins,expires_at
  ) VALUES(
    v_second_lot_id,f.wallet_id,5,5,clock_timestamp()+interval '5 days'
  );

  UPDATE androiddb_v0.coin_wallets SET balance=10,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    v_session_id,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','coin040-projection-session',600,1,
    clock_timestamp(),clock_timestamp()
  );

  UPDATE androiddb_v0.agent_devices
  SET stardesk_session_active=true,stardesk_session_state='active',
      active_coin_session_id=v_session_id,
      last_heartbeat_at=clock_timestamp(),last_ui_monitor_at=clock_timestamp(),
      status='online',updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  v_eta:=private.androiddb_v0_coin_projected_end_at(v_session_id);
  IF v_eta IS NULL OR v_eta<v_now+interval '38 seconds' OR v_eta>v_now+interval '42 seconds' THEN
    RAISE EXCEPTION 'COIN040_FIFO_EXPIRY_PROJECTION_EXPECTS_40S: %',v_eta;
  END IF;

  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='smoke_fixture_complete'
  WHERE id=v_session_id;
  UPDATE androiddb_v0.agent_devices
  SET stardesk_session_active=false,stardesk_session_state='idle',
      active_coin_session_id=NULL,updated_at=clock_timestamp()
  WHERE id=f.agent_id;
END;
$projection040$;

\echo 'PASS: 040 exact-zero settlement, durable stop confirmation, session-bound Agent event sequence, zero-balance CONNECTED rejection, global PC projection and FIFO lot expiry estimate.'
