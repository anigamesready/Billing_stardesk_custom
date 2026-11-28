\set ON_ERROR_STOP on

-- Reuse the full 031 + 032 disposable lifecycle tests and their temporary fixture.
\i tests/stardesk-e2e-032-postgres-smoke.sql

SET ROLE stardesk_v0_owner;
\i backend/android-db/migrations/033_remote_requested_session_cancel.sql
RESET ROLE;

DO $$
DECLARE
  f e2e_host_state_fixture%ROWTYPE;
  reservation jsonb;
  cancel_result jsonb;
  state_status jsonb;
  balance_before numeric;
BEGIN
  SELECT * INTO f FROM e2e_host_state_fixture;

  -- A user who returns without ever connecting may cancel only a still-requested
  -- reservation when the same host is freshly online and explicitly IDLE.
  state_status:=api.androiddb_v0_remote_session_status(f.client_token);
  balance_before:=(state_status->>'wallet_balance')::numeric;
  reservation:=api.androiddb_v0_remote_request_session(
    f.client_token,f.pc_id,'test-client-cancel-pending-033');
  IF reservation->>'status'<>'requested' THEN
    RAISE EXCEPTION 'Expected REQUESTED before cancel: %',reservation;
  END IF;

  cancel_result:=api.androiddb_v0_remote_cancel_requested_session(
    f.client_token,(reservation->>'session_id')::uuid);
  IF cancel_result->>'cancelled'<>'true'
     OR cancel_result->>'status'<>'cancelled' THEN
    RAISE EXCEPTION 'Fresh IDLE host reservation should be cancelled: %',cancel_result;
  END IF;
  state_status:=api.androiddb_v0_remote_session_status(f.client_token);
  IF state_status->'session' IS NOT NULL
     AND state_status->'session'<>'null'::jsonb THEN
    RAISE EXCEPTION 'Cancelled reservation remains in active session status: %',state_status;
  END IF;
  IF (state_status->>'wallet_balance')::numeric<>balance_before THEN
    RAISE EXCEPTION 'A REQUESTED-only reservation must not debit Coin.';
  END IF;

  -- UNKNOWN is not proof of IDLE. Keep the request pending until the Agent
  -- explicitly reports ended/IDLE; never release a possibly occupied PC.
  reservation:=api.androiddb_v0_remote_request_session(
    f.client_token,f.pc_id,'test-client-cancel-unknown-033');
  UPDATE androiddb_v0.agent_devices
  SET stardesk_session_active=false,
      stardesk_session_state='unknown',
      last_stardesk_session_state_at=clock_timestamp(),
      last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp()
  WHERE id=f.agent_id;
  cancel_result:=api.androiddb_v0_remote_cancel_requested_session(
    f.client_token,(reservation->>'session_id')::uuid);
  IF cancel_result->>'cancelled'<>'false'
     OR cancel_result->>'reason'<>'HOST_STATE_UNKNOWN' THEN
    RAISE EXCEPTION 'UNKNOWN host must not be released: %',cancel_result;
  END IF;

  PERFORM api.androiddb_v0_agent_stardesk_session_event(
    f.agent_token,'ended',gen_random_uuid());
  cancel_result:=api.androiddb_v0_remote_cancel_requested_session(
    f.client_token,(reservation->>'session_id')::uuid);
  IF cancel_result->>'cancelled'<>'true' THEN
    RAISE EXCEPTION 'Fresh confirmed IDLE should release abandoned request after recovery: %',cancel_result;
  END IF;

  -- Once the Agent reports CONNECTED the client cancellation RPC must refuse.
  reservation:=api.androiddb_v0_remote_request_session(
    f.client_token,f.pc_id,'test-client-cancel-connected-033');
  PERFORM api.androiddb_v0_agent_stardesk_session_event(
    f.agent_token,'connected',gen_random_uuid());
  cancel_result:=api.androiddb_v0_remote_cancel_requested_session(
    f.client_token,(reservation->>'session_id')::uuid);
  IF cancel_result->>'cancelled'<>'false'
     OR cancel_result->>'status'<>'connected' THEN
    RAISE EXCEPTION 'A CONNECTED rental session must never be cancelled by the client: %',cancel_result;
  END IF;

  PERFORM api.androiddb_v0_agent_stardesk_session_event(
    f.agent_token,'ended',gen_random_uuid());
END;
$$;

\echo 'PASS: 033 cancels only owner-scoped REQUESTED sessions after a fresh Agent confirms IDLE; UNKNOWN/old monitor cannot release a host; CONNECTED sessions cannot be cancelled; REQUESTED cancellation does not debit Coin.'
