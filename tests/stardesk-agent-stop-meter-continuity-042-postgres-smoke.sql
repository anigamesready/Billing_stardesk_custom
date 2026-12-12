\set ON_ERROR_STOP on

-- Reuse the full disposable 031-040 fixture and all existing DB040 invariants.
\i tests/stardesk-coin-session-safety-040-postgres-smoke.sql

\echo 'Apply StarDesk Agent Stop + Coin meter continuity migration 042'
\i backend/android-db/migrations/042_agent_stop_meter_continuity.sql

DO $agent042_unknown_meter$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_token text:='ci-agent-token-042-unknown-meter';
  v_session_id uuid:=gen_random_uuid();
  v_event_id uuid:=gen_random_uuid();
  v_stop_event_id uuid:=gen_random_uuid();
  v_context jsonb;
  v_monitor_lost jsonb;
  v_pending jsonb;
  v_tick jsonb;
  v_confirm jsonb;
  v_before bigint;
  v_stop_id uuid;
  v_wallet_balance numeric(20,8);
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;

  -- Keep a valid Coin lot, then create a session whose meter timestamp is
  -- deliberately 120 seconds old (> the legacy 45-second cut-off).
  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=100,original_coins=100,
      expires_at=clock_timestamp()+interval '5 days'
  WHERE id=f.lot_id;
  UPDATE androiddb_v0.coin_wallets
  SET balance=100,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;

  UPDATE androiddb_v0.agent_devices
  SET agent_token_hash=encode(extensions.digest(v_token,'sha256'),'hex'),
      status='online',
      last_heartbeat_at=clock_timestamp()-interval '120 seconds',
      last_ui_monitor_at=clock_timestamp()-interval '120 seconds',
      stardesk_session_active=true,
      stardesk_session_state='active',
      active_coin_session_id=NULL,
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    v_session_id,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','coin042-unknown-meter-session',600,1,
    clock_timestamp()-interval '120 seconds',
    clock_timestamp()-interval '120 seconds'
  );

  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=v_session_id
  WHERE id=f.agent_id;

  v_context:=api.androiddb_v0_agent_session_context(v_token);
  v_before:=(v_context->>'last_session_event_seq')::bigint;

  -- Simulate a dead/stale UI monitor: DB must enqueue STOP but must not end
  -- the connected session or settle billing at the old 45-second boundary.
  v_monitor_lost:=api.androiddb_v0_agent_stardesk_session_event_v2(
    v_token,'monitor_lost',v_session_id,v_before+1,v_event_id
  );

  IF coalesce((v_monitor_lost->>'stop_session_required')::boolean,false) IS NOT TRUE
     OR v_monitor_lost->>'status'<>'connected'
     OR coalesce((v_monitor_lost->>'active')::boolean,false) IS NOT TRUE
     OR v_monitor_lost->>'meter_policy'<>'continue_until_agent_disconnect_confirmation'
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id)<>'connected'
     OR (SELECT termination_status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id)<>'pending'
     OR (SELECT stardesk_session_state FROM androiddb_v0.agent_devices WHERE id=f.agent_id)<>'unknown' THEN
    RAISE EXCEPTION 'AGENT042_MONITOR_LOST_MUST_KEEP_SESSION_BILLABLE: %',v_monitor_lost;
  END IF;

  v_pending:=api.androiddb_v0_agent_pending_stop(v_token);
  IF coalesce((v_pending->>'stop_session_required')::boolean,false) IS NOT TRUE
     OR (v_pending->>'session_id')::uuid<>v_session_id THEN
    RAISE EXCEPTION 'AGENT042_DURABLE_STOP_NOT_RETURNED: %',v_pending;
  END IF;
  v_stop_id:=(v_pending->>'stop_command_id')::uuid;

  -- The DB tick must bill the full unbilled interval even though host_state is
  -- UNKNOWN, last_ui_monitor_at is stale, and last_billed_at is >45 seconds old.
  v_tick:=api.androiddb_v0_agent_stardesk_session_tick(v_token,gen_random_uuid());
  SELECT balance INTO v_wallet_balance
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;

  IF v_tick->>'status'<>'connected'
     OR coalesce((v_tick->>'active')::boolean,false) IS NOT TRUE
     OR coalesce((v_tick->>'coin_exhausted')::boolean,true) IS TRUE
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id)<>'connected'
     OR (SELECT last_billed_at FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id)
          < clock_timestamp()-interval '15 seconds'
     OR v_wallet_balance>=100 OR v_wallet_balance<=70 THEN
    RAISE EXCEPTION 'AGENT042_UNKNOWN_OR_45S_TIMEOUT_STOPPED_METER: tick %, wallet %',
      v_tick,v_wallet_balance;
  END IF;

  -- Only a positive Agent Stop confirmation performs final settlement and closes
  -- the DB session, the active binding, and the durable command.
  v_confirm:=api.androiddb_v0_agent_confirm_stop(
    v_token,v_stop_id,v_stop_event_id
  );
  IF coalesce((v_confirm->>'confirmed')::boolean,false) IS NOT TRUE
     OR v_confirm->>'host_state'<>'idle'
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id)<>'ended'
     OR (SELECT termination_status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id)<>'confirmed'
     OR (SELECT status FROM androiddb_v0.agent_stop_commands WHERE id=v_stop_id)<>'confirmed'
     OR (SELECT active_coin_session_id FROM androiddb_v0.agent_devices WHERE id=f.agent_id) IS NOT NULL
     OR (SELECT stardesk_session_state FROM androiddb_v0.agent_devices WHERE id=f.agent_id)<>'idle' THEN
    RAISE EXCEPTION 'AGENT042_CONFIRMED_STOP_DID_NOT_SETTLE_SESSION: %',v_confirm;
  END IF;
END;
$agent042_unknown_meter$;

\echo 'PASS: DB 042 keeps Coin billing active across UNKNOWN/45-second monitor loss and settles only after confirm_stop.'
