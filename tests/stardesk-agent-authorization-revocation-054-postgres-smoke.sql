\set ON_ERROR_STOP on

-- Reuse the complete 031-042 fixture, then verify renter disable and client-session
-- revocation create durable STOP without prematurely ending or settling CONNECTED.
\i tests/stardesk-agent-stop-meter-continuity-042-postgres-smoke.sql

\echo 'Apply Agent authorization revocation STOP migration 054'
\i backend/android-db/migrations/054_agent_authorization_revocation_stop.sql

DO $agent_auth_revocation_054$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_admin_id uuid:=gen_random_uuid();
  v_agent_token text:='ci-agent-token-042-unknown-meter';
  v_session_one uuid:=gen_random_uuid();
  v_session_two uuid:=gen_random_uuid();
  v_client_two uuid:=gen_random_uuid();
  v_client_two_token text:='ci-client-token-054-revoked';
  v_result jsonb;
  v_pending jsonb;
  v_confirm jsonb;
  v_tick jsonb;
  v_balance_before numeric;
  v_balance_after numeric;
  v_stop_id uuid;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;

  INSERT INTO public.admin_accounts(id,org_id,auth_user_id)
  VALUES(v_admin_id,f.org_id,gen_random_uuid());

  -- Replenish only the disposable fixture wallet and restore its Agent lease.
  UPDATE androiddb_v0.coin_lots
  SET original_coins=1000000,remaining_coins=1000000,
      expires_at=clock_timestamp()+interval '5 days'
  WHERE id=f.lot_id;
  UPDATE androiddb_v0.coin_wallets
  SET balance=1000000,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;
  UPDATE androiddb_v0.rental_accounts
  SET status='active',updated_at=clock_timestamp()
  WHERE id=f.account_id;
  UPDATE androiddb_v0.client_sessions
  SET revoked_at=NULL,expires_at=clock_timestamp()+interval '1 day'
  WHERE id=f.client_id;

  UPDATE androiddb_v0.agent_devices
  SET agent_token_hash=encode(extensions.digest(v_agent_token,'sha256'),'hex'),
      status='online',revoked_at=NULL,
      last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp(),
      stardesk_session_active=true,
      stardesk_session_state='active',
      active_coin_session_id=NULL,
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    v_session_one,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','agent054-rental-disable-session',6000,1,
    clock_timestamp()-interval '20 seconds',clock_timestamp()-interval '5 seconds'
  );
  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=v_session_one
  WHERE id=f.agent_id;

  -- Exercise the actual Owner Admin function. It disables the rental account
  -- and revokes client sessions; DB054 must enqueue STOP for the live host.
  v_result:=api.androiddb_v0_admin_set_rental_status(
    v_admin_id::text,f.account_id,false
  );

  IF v_result->>'status'<>'disabled'
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_one)<>'connected'
     OR (SELECT termination_status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_one)<>'pending'
     OR (SELECT status FROM androiddb_v0.agent_stop_commands
         WHERE agent_device_id=f.agent_id AND session_id=v_session_one AND status='pending') IS NULL THEN
    RAISE EXCEPTION 'AGENT054_RENTAL_DISABLE_DID_NOT_QUEUE_DURABLE_STOP: result %',v_result;
  END IF;

  v_pending:=api.androiddb_v0_agent_pending_stop(v_agent_token);
  IF coalesce((v_pending->>'stop_session_required')::boolean,false) IS NOT TRUE
     OR (v_pending->>'session_id')::uuid<>v_session_one THEN
    RAISE EXCEPTION 'AGENT054_RENTAL_DISABLE_STOP_NOT_DELIVERED: %',v_pending;
  END IF;
  v_stop_id:=(v_pending->>'stop_command_id')::uuid;

  -- Authorization loss does not falsely stop billing while the Agent is still
  -- proving the real desktop disconnect; the ordinary server-time meter continues.
  SELECT balance INTO v_balance_before FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  v_tick:=api.androiddb_v0_agent_stardesk_session_tick(v_agent_token,gen_random_uuid());
  SELECT balance INTO v_balance_after FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  IF v_tick->>'status'<>'connected'
     OR coalesce((v_tick->>'active')::boolean,false) IS NOT TRUE
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_one)<>'connected'
     OR v_balance_after>=v_balance_before THEN
    RAISE EXCEPTION 'AGENT054_RENTAL_DISABLE_METER_DID_NOT_CONTINUE_TO_CONFIRMATION: tick %, balance % -> %',
      v_tick,v_balance_before,v_balance_after;
  END IF;

  -- Simulate the authenticated Agent's positive UIA/host disconnect confirmation.
  v_confirm:=api.androiddb_v0_agent_confirm_stop(v_agent_token,v_stop_id,gen_random_uuid());
  IF coalesce((v_confirm->>'confirmed')::boolean,false) IS NOT TRUE
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_one)<>'ended'
     OR (SELECT termination_status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_one)<>'confirmed'
     OR (SELECT status FROM androiddb_v0.agent_stop_commands WHERE id=v_stop_id)<>'confirmed'
     OR (SELECT active_coin_session_id FROM androiddb_v0.agent_devices WHERE id=f.agent_id) IS NOT NULL THEN
    RAISE EXCEPTION 'AGENT054_RENTAL_DISABLE_STOP_NOT_CONFIRMED: %',v_confirm;
  END IF;

  -- Re-enable the test account, create a new authorized client session and
  -- start another rental; revoking that exact client session must also STOP it.
  UPDATE androiddb_v0.rental_accounts
  SET status='active',updated_at=clock_timestamp()
  WHERE id=f.account_id;

  INSERT INTO androiddb_v0.client_sessions(id,rental_account_id,token_hash,expires_at)
  VALUES(
    v_client_two,f.account_id,
    encode(extensions.digest(v_client_two_token,'sha256'),'hex'),
    clock_timestamp()+interval '1 day'
  );

  UPDATE androiddb_v0.coin_lots
  SET original_coins=1000000,remaining_coins=1000000,
      expires_at=clock_timestamp()+interval '5 days'
  WHERE id=f.lot_id;
  UPDATE androiddb_v0.coin_wallets
  SET balance=1000000,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;

  UPDATE androiddb_v0.agent_devices
  SET status='online',revoked_at=NULL,
      last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp(),
      stardesk_session_active=true,
      stardesk_session_state='active',
      active_coin_session_id=NULL,
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    v_session_two,f.org_id,f.account_id,f.pc_id,f.agent_id,v_client_two,
    'connected','agent054-client-revoked-session',6000,1,
    clock_timestamp()-interval '20 seconds',clock_timestamp()-interval '5 seconds'
  );
  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=v_session_two
  WHERE id=f.agent_id;

  UPDATE androiddb_v0.client_sessions
  SET revoked_at=clock_timestamp()
  WHERE id=v_client_two;

  IF (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_two)<>'connected'
     OR (SELECT termination_status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_two)<>'pending'
     OR (SELECT status FROM androiddb_v0.agent_stop_commands
         WHERE agent_device_id=f.agent_id AND session_id=v_session_two AND status='pending') IS NULL THEN
    RAISE EXCEPTION 'AGENT054_CLIENT_SESSION_REVOKE_DID_NOT_QUEUE_DURABLE_STOP';
  END IF;

  v_pending:=api.androiddb_v0_agent_pending_stop(v_agent_token);
  IF coalesce((v_pending->>'stop_session_required')::boolean,false) IS NOT TRUE
     OR (v_pending->>'session_id')::uuid<>v_session_two THEN
    RAISE EXCEPTION 'AGENT054_CLIENT_REVOKE_STOP_NOT_DELIVERED: %',v_pending;
  END IF;
  v_stop_id:=(v_pending->>'stop_command_id')::uuid;

  SELECT balance INTO v_balance_before FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  v_tick:=api.androiddb_v0_agent_stardesk_session_tick(v_agent_token,gen_random_uuid());
  SELECT balance INTO v_balance_after FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  IF v_tick->>'status'<>'connected'
     OR coalesce((v_tick->>'active')::boolean,false) IS NOT TRUE
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_two)<>'connected'
     OR v_balance_after>=v_balance_before THEN
    RAISE EXCEPTION 'AGENT054_CLIENT_REVOKE_METER_DID_NOT_CONTINUE_TO_CONFIRMATION: tick %, balance % -> %',
      v_tick,v_balance_before,v_balance_after;
  END IF;

  v_confirm:=api.androiddb_v0_agent_confirm_stop(v_agent_token,v_stop_id,gen_random_uuid());
  IF coalesce((v_confirm->>'confirmed')::boolean,false) IS NOT TRUE
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_two)<>'ended'
     OR (SELECT termination_status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_two)<>'confirmed'
     OR (SELECT status FROM androiddb_v0.agent_stop_commands WHERE id=v_stop_id)<>'confirmed'
     OR (SELECT active_coin_session_id FROM androiddb_v0.agent_devices WHERE id=f.agent_id) IS NOT NULL THEN
    RAISE EXCEPTION 'AGENT054_CLIENT_REVOKE_STOP_NOT_CONFIRMED: %',v_confirm;
  END IF;
END;
$agent_auth_revocation_054$;

\echo 'PASS: renter disable and client-session revocation both queue durable STOP and settle only after Agent confirmation.'
