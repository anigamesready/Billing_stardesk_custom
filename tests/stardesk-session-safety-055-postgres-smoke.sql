\set ON_ERROR_STOP on

-- Verify DB040/042 first, then simulate a drifted production DB048 function set.
\i tests/stardesk-agent-stop-meter-continuity-042-postgres-smoke.sql

-- Complete the disposable Agent domain before building DB048 pulse.
-- The compact native-Coin fixture intentionally omits the legacy Windows
-- Agent heartbeat RPC; production DB has it from migration 027.
DO $ensure_agent_runtime_role$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='ani_api_runtime') THEN
    CREATE ROLE ani_api_runtime NOLOGIN;
  END IF;
END;
$ensure_agent_runtime_role$;
\i backend/android-db/migrations/027_windows_agent_domain.sql
\i backend/android-db/migrations/028_manual_pc_tariffs.sql
ALTER TABLE androiddb_v0.agent_devices
  ADD COLUMN IF NOT EXISTS computer_name text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS windows_version text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS gpu_name text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS agent_version text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS paired_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE androiddb_v0.agent_devices
  ALTER COLUMN last_heartbeat_at DROP NOT NULL;


-- Build the exact DB048 Agent Pulse baseline. Migration 027 above provides
-- the legacy Agent heartbeat; migration 031 already supplies the UI monitor,
-- while 040/042 provide session event + meter.
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_044_admin_daily_rental_pc_schedule',
    source_ref='ADMIN_DAILY_RENTAL_PC_SCHEDULE_044'
WHERE singleton IS TRUE;
\i backend/android-db/migrations/048_agent_pulse_request_batch.sql

-- DB056 keeps the DB048 schema marker but advances source_ref. Simulate that
-- exact live marker so DB055 must repair session logic without rejecting or
-- downgrading the independent WOL Multi-PC release.
UPDATE private.stardesk_custom_install_meta
SET source_ref='WOL_MULTI_PC_056'
WHERE singleton IS TRUE;

-- The compact CI fixture previously omitted production's separated API roles.
-- Recreate the exact role attributes checked by DB055; no passwords are needed
-- because this disposable test invokes the functions as the postgres test user.
DO $ensure_stardesk_runtime_roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='stardesk_v0_runtime') THEN
    CREATE ROLE stardesk_v0_runtime NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='stardesk_v0_login') THEN
    CREATE ROLE stardesk_v0_login LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT NOBYPASSRLS;
  END IF;
END;
$ensure_stardesk_runtime_roles$;
ALTER ROLE stardesk_v0_runtime NOLOGIN NOSUPERUSER;
ALTER ROLE stardesk_v0_login LOGIN NOSUPERUSER;
GRANT stardesk_v0_runtime TO stardesk_v0_login;

-- Intentionally regress the three critical database guard points and remove
-- the Stop trigger. DB055 must repair them without changing the DB048 marker.
DO $simulate_guard_drift$
DECLARE
  v_charge text;
  v_tick text;
  v_rewritten text;
  v_first integer;
  v_second integer;
  v_old_host text:='IF coalesce(d.stardesk_session_state,''unknown'')<>''active'' THEN';
  v_old_timeout text:='IF clock_timestamp()-s.last_billed_at>interval ''45 seconds'' THEN';
BEGIN
  v_charge:=pg_get_functiondef(
    'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'::regprocedure
  );
  v_rewritten:=replace(
    v_charge,
    'v_exhausted:=v_due>=v_available;',
    'v_exhausted:=v_due>v_available;'
  );
  IF v_rewritten=v_charge THEN
    RAISE EXCEPTION 'SESSION055_TEST_EXACT_ZERO_DRIFT_NOT_INJECTED';
  END IF;
  EXECUTE v_rewritten;

  v_tick:=pg_get_functiondef(
    'api.androiddb_v0_agent_stardesk_session_tick(text,uuid)'::regprocedure
  );
  v_first:=strpos(v_tick,'IF FALSE THEN');
  IF v_first=0 THEN
    RAISE EXCEPTION 'SESSION055_TEST_HOST_GUARD_DRIFT_NOT_INJECTED';
  END IF;
  v_tick:=overlay(v_tick placing v_old_host from v_first for length('IF FALSE THEN'));
  v_second:=strpos(v_tick,'IF FALSE THEN');
  IF v_second=0 THEN
    RAISE EXCEPTION 'SESSION055_TEST_TIMEOUT_GUARD_DRIFT_NOT_INJECTED';
  END IF;
  v_tick:=overlay(v_tick placing v_old_timeout from v_second for length('IF FALSE THEN'));
  EXECUTE v_tick;

  DROP TRIGGER IF EXISTS androiddb_v0_coin_session_stop_required
    ON androiddb_v0.coin_rental_sessions;
END;
$simulate_guard_drift$;

\echo 'Apply idempotent DB055 safety repair without schema metadata downgrade'
\i backend/android-db/migrations/055_session_safety_restore.sql

DO $session055_functional$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_zero_token text:='ci-agent-token-055-exact-zero';
  v_monitor_token text:='ci-agent-token-055-monitor-lost';
  v_zero_session uuid:=gen_random_uuid();
  v_monitor_session uuid:=gen_random_uuid();
  v_pending jsonb;
  v_confirm jsonb;
  v_charge jsonb;
  v_pulse jsonb;
  v_meter jsonb;
  v_wallet numeric(20,8);
  v_monitor_lost uuid:=gen_random_uuid();
  v_pulse_event uuid:=gen_random_uuid();
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;

  -- DB040 exact-zero must close at the exact billing boundary and queue STOP.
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
  SET agent_token_hash=encode(extensions.digest(v_zero_token,'sha256'),'hex'),
      status='online',last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp(),
      stardesk_session_active=true,stardesk_session_state='active',
      active_coin_session_id=NULL,updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    v_zero_session,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','session055-exact-zero',600,1,
    clock_timestamp()-interval '30 seconds',
    clock_timestamp()-interval '30 seconds'
  );
  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=v_zero_session
  WHERE id=f.agent_id;

  v_charge:=private.androiddb_v0_coin_rental_charge(
    v_zero_session,gen_random_uuid(),
    (SELECT last_billed_at+interval '30 seconds'
     FROM androiddb_v0.coin_rental_sessions WHERE id=v_zero_session)
  );
  SELECT balance INTO v_wallet FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  IF v_charge->>'status'<>'ended'
     OR v_charge->>'end_reason'<>'coin_exhausted'
     OR coalesce((v_charge->>'coin_exhausted')::boolean,false) IS NOT TRUE
     OR v_wallet<>0
     OR (SELECT termination_status FROM androiddb_v0.coin_rental_sessions WHERE id=v_zero_session)<>'pending'
     OR (SELECT stop_command_id FROM androiddb_v0.coin_rental_sessions WHERE id=v_zero_session) IS NULL THEN
    RAISE EXCEPTION 'SESSION055_EXACT_ZERO_STOP_NOT_QUEUED: %, wallet %',v_charge,v_wallet;
  END IF;

  v_pending:=api.androiddb_v0_agent_pending_stop(v_zero_token);
  IF coalesce((v_pending->>'stop_session_required')::boolean,false) IS NOT TRUE
     OR (v_pending->>'session_id')::uuid<>v_zero_session THEN
    RAISE EXCEPTION 'SESSION055_EXACT_ZERO_PENDING_STOP_NOT_DELIVERED: %',v_pending;
  END IF;
  v_confirm:=api.androiddb_v0_agent_confirm_stop(
    v_zero_token,(v_pending->>'stop_command_id')::uuid,gen_random_uuid()
  );
  IF coalesce((v_confirm->>'confirmed')::boolean,false) IS NOT TRUE
     OR (SELECT termination_status FROM androiddb_v0.coin_rental_sessions WHERE id=v_zero_session)<>'confirmed' THEN
    RAISE EXCEPTION 'SESSION055_EXACT_ZERO_STOP_NOT_CONFIRMED: %',v_confirm;
  END IF;

  -- DB042 + DB048 pulse must keep billing when the UI monitor is UNKNOWN/stale,
  -- enqueue durable STOP, and settle only after Agent confirmation.
  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=100,original_coins=100,
      expires_at=clock_timestamp()+interval '5 days'
  WHERE id=f.lot_id;
  UPDATE androiddb_v0.coin_wallets
  SET balance=100,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;
  UPDATE androiddb_v0.agent_devices
  SET agent_token_hash=encode(extensions.digest(v_monitor_token,'sha256'),'hex'),
      status='online',
      last_heartbeat_at=clock_timestamp()-interval '120 seconds',
      last_ui_monitor_at=clock_timestamp()-interval '120 seconds',
      stardesk_session_active=true,stardesk_session_state='active',
      active_coin_session_id=NULL,updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    v_monitor_session,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','session055-monitor-lost',600,1,
    clock_timestamp()-interval '120 seconds',
    clock_timestamp()-interval '120 seconds'
  );
  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=v_monitor_session
  WHERE id=f.agent_id;

  v_pulse:=api.androiddb_v0_agent_pulse(
    v_monitor_token,'0.3.5','CI-PC','Windows CI','CI GPU',
    false,v_monitor_lost,v_pulse_event
  );
  v_meter:=v_pulse->'session_meter';
  IF coalesce((v_pulse->'session_context'->>'stop_session_required')::boolean,false) IS NOT TRUE
     OR (v_pulse->'session_context'->>'active_coin_session_id')::uuid<>v_monitor_session
     OR (v_pulse->'session_context'->>'stop_command_id') IS NULL
     OR (v_pulse->'session_context'->>'projected_end_at') IS NULL
     OR (v_pulse->'session_context'->>'server_time') IS NULL THEN
    RAISE EXCEPTION 'SESSION055_PULSE_DID_NOT_DELIVER_DB_SESSION_CONTEXT_OR_STOP: %',v_pulse;
  END IF;
  SELECT balance INTO v_wallet FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;

  IF coalesce((v_pulse->>'ok')::boolean,false) IS NOT TRUE
     OR coalesce((v_meter->>'ok')::boolean,true) IS FALSE
     OR v_meter->>'status'<>'connected'
     OR coalesce((v_meter->>'coin_exhausted')::boolean,true) IS TRUE
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_monitor_session)<>'connected'
     OR (SELECT termination_status FROM androiddb_v0.coin_rental_sessions WHERE id=v_monitor_session)<>'pending'
     OR v_wallet>=100 OR v_wallet<=70
     OR position('continue_until_agent_disconnect_confirmation' IN v_pulse::text)=0 THEN
    RAISE EXCEPTION 'SESSION055_UNKNOWN_MONITOR_STOPPED_METER: pulse %, wallet %',v_pulse,v_wallet;
  END IF;

  v_pending:=api.androiddb_v0_agent_pending_stop(v_monitor_token);
  IF coalesce((v_pending->>'stop_session_required')::boolean,false) IS NOT TRUE
     OR (v_pending->>'session_id')::uuid<>v_monitor_session THEN
    RAISE EXCEPTION 'SESSION055_MONITOR_LOST_STOP_NOT_DELIVERED: %',v_pending;
  END IF;

  v_confirm:=api.androiddb_v0_agent_confirm_stop(
    v_monitor_token,(v_pending->>'stop_command_id')::uuid,gen_random_uuid()
  );
  IF coalesce((v_confirm->>'confirmed')::boolean,false) IS NOT TRUE
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_monitor_session)<>'ended'
     OR (SELECT termination_status FROM androiddb_v0.coin_rental_sessions WHERE id=v_monitor_session)<>'confirmed'
     OR (SELECT status FROM androiddb_v0.agent_stop_commands
         WHERE id=(v_pending->>'stop_command_id')::uuid)<>'confirmed' THEN
    RAISE EXCEPTION 'SESSION055_MONITOR_LOST_STOP_NOT_CONFIRMED: %',v_confirm;
  END IF;

  -- An old active_coin_session_id pointer is not authorization. The session
  -- context must verify that the referenced DB rental row is still CONNECTED.
  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=v_monitor_session,
      stardesk_session_active=true,
      stardesk_session_state='unknown',
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;
  v_pending:=api.androiddb_v0_agent_session_context(v_monitor_token);
  IF v_pending->>'active_coin_session_id' IS NOT NULL
     OR v_pending->>'projected_end_at' IS NOT NULL
     OR coalesce((v_pending->>'active_session_registered')::boolean,true) IS NOT FALSE THEN
    RAISE EXCEPTION 'SESSION055_STALE_DB_SESSION_POINTER_WAS_AUTHORIZED: %',v_pending;
  END IF;
  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=NULL,
      stardesk_session_active=false,
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  IF (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton)
       <>'androiddb_v0_048_agent_pulse_request_batch'
     OR (SELECT source_ref FROM private.stardesk_custom_install_meta WHERE singleton)
       <>'WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'SESSION055_METADATA_WAS_DOWNGRADED';
  END IF;
END;
$session055_functional$;

\echo 'PASS: DB055 repairs exact-zero Coin closure, active DB meter over UNKNOWN/45s monitor loss, and durable Agent-confirmed STOP while preserving DB056 WOL metadata.'
