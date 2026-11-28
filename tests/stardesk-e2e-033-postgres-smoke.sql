\set ON_ERROR_STOP on

-- Reuse the 031 baseline smoke fixture, then execute the additive 032 recovery migration.
\i tests/stardesk-coin-031-postgres-smoke.sql

CREATE TEMP TABLE e2e_host_state_fixture(
  org_id uuid, account_id uuid, pc_id uuid, agent_id uuid, client_id uuid,
  wallet_id uuid, lot_id uuid, agent_token text, client_token text
);

DO $$
DECLARE
  f e2e_host_state_fixture%ROWTYPE;
BEGIN
  f.org_id:=gen_random_uuid();
  f.account_id:=gen_random_uuid();
  f.pc_id:=gen_random_uuid();
  f.agent_id:=gen_random_uuid();
  f.client_id:=gen_random_uuid();
  f.wallet_id:=gen_random_uuid();
  f.lot_id:=gen_random_uuid();
  f.agent_token:='test-agent-host-state-032';
  f.client_token:='test-client-host-state-032';

  INSERT INTO public.organizations(id) VALUES(f.org_id);
  INSERT INTO androiddb_v0.rental_accounts(id,org_id,code,status)
    VALUES(f.account_id,f.org_id,'TEST-HOST-STATE-032','active');
  INSERT INTO androiddb_v0.rental_pcs(id,org_id,display_name,hourly_coin_units)
    VALUES(f.pc_id,f.org_id,'CI-HOST-STATE-032',6000);
  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,status,last_heartbeat_at,
    last_ui_monitor_at,stardesk_session_active
  ) VALUES(f.agent_id,f.org_id,f.pc_id,
    encode(extensions.digest(f.agent_token,'sha256'),'hex'),
    'online',clock_timestamp(),clock_timestamp(),true);
  INSERT INTO androiddb_v0.stardesk_pairings(
    rental_pc_id,org_id,stardesk_device_id,verification_ciphertext,
    verification_nonce,verification_tag,status,invite_url_ciphertext,
    invite_url_nonce,invite_url_tag,capture_fingerprint
  ) VALUES(f.pc_id,f.org_id,'861260132','encrypted-code','0123456789abcdef',
    '0123456789abcdefghijklmn','captured','encrypted-invite','0123456789abcdef',
    '0123456789abcdefghijklmn',repeat('d',64));
  INSERT INTO androiddb_v0.client_sessions(id,rental_account_id,token_hash,expires_at)
    VALUES(f.client_id,f.account_id,encode(extensions.digest(f.client_token,'sha256'),'hex'),
      clock_timestamp()+interval '1 day');
  INSERT INTO androiddb_v0.coin_wallets(id,rental_account_id,balance)
    VALUES(f.wallet_id,f.account_id,12000);
  INSERT INTO androiddb_v0.coin_lots(id,wallet_id,remaining_coins,expires_at)
    VALUES(f.lot_id,f.wallet_id,12000,clock_timestamp()+interval '7 days');

  INSERT INTO e2e_host_state_fixture VALUES(
    f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,f.wallet_id,f.lot_id,
    f.agent_token,f.client_token);
END;
$$;

\echo 'Applying 032 host state recovery migration on disposable PostgreSQL'
\i backend/android-db/migrations/032_stardesk_host_state_recovery.sql

DO $$
DECLARE f e2e_host_state_fixture%ROWTYPE; d androiddb_v0.agent_devices%ROWTYPE;
  dash jsonb; reservation jsonb; state_status jsonb; ended jsonb; tick_result jsonb;
  host_state text;
BEGIN
  SELECT * INTO f FROM e2e_host_state_fixture;
  SELECT * INTO d FROM androiddb_v0.agent_devices WHERE id=f.agent_id;

  IF d.stardesk_session_active IS TRUE OR d.stardesk_session_state<>'unknown' THEN
    RAISE EXCEPTION 'Stale active boolean was not reclassified to UNKNOWN: %',row_to_json(d);
  END IF;

  dash:=api.androiddb_v0_remote_dashboard(f.client_token);
  IF dash->'hosts'->0->>'session_state'<>'unknown'
     OR (dash->'hosts'->0->>'active_session')::boolean IS TRUE
     OR (dash->'hosts'->0->>'available')::boolean IS TRUE THEN
    RAISE EXCEPTION 'UNKNOWN host must not render as DIPAKAI or READY: %',dash->'hosts'->0;
  END IF;

  reservation:=NULL;
  BEGIN
    reservation:=api.androiddb_v0_remote_request_session(
      f.client_token,f.pc_id,'test-unknown-state-reservation-032');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'ANDROIDDB_V0_STARDESK_SESSION_STATE_UNKNOWN' THEN RAISE; END IF;
  END;
  IF reservation IS NOT NULL THEN
    RAISE EXCEPTION 'UNKNOWN host state must block reservation.';
  END IF;

  ended:=api.androiddb_v0_agent_stardesk_session_event(
    f.agent_token,'ended',gen_random_uuid());
  SELECT stardesk_session_state INTO host_state
    FROM androiddb_v0.agent_devices WHERE id=f.agent_id;
  IF host_state<>'idle' THEN
    RAISE EXCEPTION 'Confirmed ended event did not set IDLE.';
  END IF;

  reservation:=api.androiddb_v0_remote_request_session(
    f.client_token,f.pc_id,'test-idle-state-reservation-032');
  IF reservation->>'status'<>'requested' THEN
    RAISE EXCEPTION 'IDLE host should accept reservation: %',reservation;
  END IF;

  PERFORM api.androiddb_v0_agent_stardesk_session_event(
    f.agent_token,'connected',gen_random_uuid());
  UPDATE androiddb_v0.agent_devices SET
    stardesk_session_active=false,stardesk_session_state='unknown',
    last_stardesk_session_state_at=clock_timestamp()
  WHERE id=f.agent_id;

  state_status:=api.androiddb_v0_remote_session_status(f.client_token);
  IF state_status->'session'->>'status'<>'unconfirmed'
     OR state_status->'session'->>'host_state'<>'unknown' THEN
    RAISE EXCEPTION 'Connected billing with UNKNOWN host must not be reported as confirmed: %',state_status;
  END IF;

  tick_result:=api.androiddb_v0_agent_stardesk_session_tick(f.agent_token,gen_random_uuid());
  IF tick_result->>'status'<>'ended' OR tick_result->>'end_reason'<>'agent_state_unconfirmed' THEN
    RAISE EXCEPTION 'Meter must stop when host state is UNKNOWN: %',tick_result;
  END IF;

  dash:=api.androiddb_v0_remote_dashboard(f.client_token);
  IF dash->'hosts'->0->>'session_state'<>'unknown'
     OR (dash->'hosts'->0->>'active_session')::boolean IS TRUE
     OR (dash->'hosts'->0->>'available')::boolean IS TRUE THEN
    RAISE EXCEPTION 'Unconfirmed host must be UNKNOWN/locked, not DIPAKAI or READY: %',dash->'hosts'->0;
  END IF;

  PERFORM api.androiddb_v0_agent_stardesk_session_event(
    f.agent_token,'ended',gen_random_uuid());
  dash:=api.androiddb_v0_remote_dashboard(f.client_token);
  IF dash->'hosts'->0->>'session_state'<>'idle'
     OR (dash->'hosts'->0->>'active_session')::boolean IS TRUE
     OR (dash->'hosts'->0->>'available')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Confirmed IDLE host should become READY after the session is closed: %',dash->'hosts'->0;
  END IF;

  reservation:=api.androiddb_v0_remote_request_session(
    f.client_token,f.pc_id,'test-expired-request-032');
  UPDATE androiddb_v0.coin_rental_sessions SET request_expires_at=clock_timestamp()-interval '1 second'
  WHERE id=(reservation->>'session_id')::uuid AND status='requested';
  state_status:=api.androiddb_v0_remote_session_status(f.client_token);
  IF state_status->'session' IS NOT NULL AND state_status->'session'<>'null'::jsonb THEN
    RAISE EXCEPTION 'Expired reservation remained visible in session status: %',state_status;
  END IF;
END;
$$;

\echo 'PASS: 032 resets stale active flags to UNKNOWN; UNKNOWN is locked but not DIPAKAI; IDLE is required for reservation; stale host state stops meter billing; confirmed ended releases PC; expired reservation disappears from Remote status.'

\echo 'Applying 033 Remote reservation and host-state recovery migration'
\i backend/android-db/migrations/033_remote_session_reservation_recovery.sql
DO $$
DECLARE f e2e_host_state_fixture%ROWTYPE; diag jsonb; reservation jsonb; cancelled jsonb;
 tick_result jsonb; reason text; session_id uuid; billed_before timestamptz; connected_before timestamptz;
BEGIN
 SELECT * INTO f FROM e2e_host_state_fixture;
 PERFORM api.androiddb_v0_agent_stardesk_session_event(f.agent_token,'ended',gen_random_uuid());
 diag:=api.androiddb_v0_remote_host_readiness(f.client_token);
 IF diag->'hosts'->0->>'availability_reason'<>'READY'
  OR (diag->'hosts'->0->>'host_state_fresh')::boolean IS NOT TRUE THEN
  RAISE EXCEPTION 'Fresh idle host should be READY: %',diag->'hosts'->0;
 END IF;

 reservation:=api.androiddb_v0_remote_request_session(f.client_token,f.pc_id,'test-cancel-reservation-033');
 session_id:=(reservation->>'session_id')::uuid;
 cancelled:=api.androiddb_v0_remote_cancel_session(f.client_token,session_id,'client_returned_without_connect');
 IF (cancelled->>'cancelled')::boolean IS NOT TRUE OR cancelled->>'status'<>'cancelled' THEN
  RAISE EXCEPTION 'Pending reservation not released: %',cancelled;
 END IF;
 diag:=api.androiddb_v0_remote_host_readiness(f.client_token);
 IF diag->'hosts'->0->>'availability_reason'<>'READY' THEN
  RAISE EXCEPTION 'Released reservation did not restore READY: %',diag->'hosts'->0;
 END IF;

 UPDATE androiddb_v0.agent_devices SET last_stardesk_session_state_at=clock_timestamp()-interval '46 seconds' WHERE id=f.agent_id;
 diag:=api.androiddb_v0_remote_host_readiness(f.client_token);
 reason:=diag->'hosts'->0->>'availability_reason';
 IF reason<>'SESSION_STATE_STALE' THEN RAISE EXCEPTION 'Stale state reason mismatch: %',diag->'hosts'->0; END IF;
 BEGIN
  PERFORM api.androiddb_v0_remote_request_session(f.client_token,f.pc_id,'test-stale-state-033');
  RAISE EXCEPTION 'Stale state must block PLAY.';
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM<>'ANDROIDDB_V0_STARDESK_SESSION_STATE_STALE' THEN RAISE; END IF;
 END;

 PERFORM api.androiddb_v0_agent_stardesk_session_event(f.agent_token,'ended',gen_random_uuid());
 reservation:=api.androiddb_v0_remote_request_session(f.client_token,f.pc_id,'test-stale-meter-033');
 session_id:=(reservation->>'session_id')::uuid;
 PERFORM api.androiddb_v0_agent_stardesk_session_event(f.agent_token,'connected',gen_random_uuid());
 SELECT last_billed_at,connected_at INTO billed_before,connected_before
  FROM androiddb_v0.coin_rental_sessions WHERE id=session_id;
 PERFORM api.androiddb_v0_agent_stardesk_session_event(f.agent_token,'state_active',gen_random_uuid());
 IF (SELECT last_billed_at FROM androiddb_v0.coin_rental_sessions WHERE id=session_id)<>billed_before
  OR (SELECT connected_at FROM androiddb_v0.coin_rental_sessions WHERE id=session_id)<>connected_before THEN
  RAISE EXCEPTION 'State heartbeat modified billable timestamps.';
 END IF;
 UPDATE androiddb_v0.agent_devices SET last_stardesk_session_state_at=clock_timestamp()-interval '46 seconds' WHERE id=f.agent_id;
 tick_result:=api.androiddb_v0_agent_stardesk_session_tick(f.agent_token,gen_random_uuid());
 IF tick_result->>'status'<>'ended' OR tick_result->>'end_reason'<>'agent_state_unconfirmed' THEN
  RAISE EXCEPTION 'Stale active lease must stop Coin meter: %',tick_result;
 END IF;

 PERFORM api.androiddb_v0_agent_stardesk_session_event(f.agent_token,'ended',gen_random_uuid());
 reservation:=api.androiddb_v0_remote_request_session(f.client_token,f.pc_id,'test-cancel-connected-033');
 session_id:=(reservation->>'session_id')::uuid;
 PERFORM api.androiddb_v0_agent_stardesk_session_event(f.agent_token,'connected',gen_random_uuid());
 cancelled:=api.androiddb_v0_remote_cancel_session(f.client_token,session_id,'client_returned_without_connect');
 IF (cancelled->>'cancelled')::boolean IS TRUE OR cancelled->>'status'<>'connected' THEN
  RAISE EXCEPTION 'Connected session must not be cancelled: %',cancelled;
 END IF;
END;
$$;
\echo 'PASS: 033 readiness diagnostics, 45-second UI-state lease, non-billing heartbeat, safe cancel, connected protection.'
