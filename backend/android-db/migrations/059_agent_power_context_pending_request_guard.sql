-- StarDesk Custom DB059: final Auto Sleep gate also blocks unexpired rental requests.
-- Additive only: no rental, Coin, wallet, tariff, session, pairing or metadata writes.
BEGIN;

DO $agent_power_context_059_preflight$
DECLARE
  v_meta text;
  v_power_context text;
  v_missing integer;
BEGIN
  SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role
    INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_meta IS DISTINCT FROM
     'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|stardesk_v0_runtime|stardesk_v0_login' THEN
    RAISE EXCEPTION 'AGENT_POWER_CONTEXT059_BASELINE_MISMATCH: %',coalesce(v_meta,'MISSING');
  END IF;

  IF to_regclass('androiddb_v0.agent_devices') IS NULL
     OR to_regclass('androiddb_v0.coin_rental_sessions') IS NULL
     OR to_regclass('androiddb_v0.agent_power_policies') IS NULL
     OR to_regclass('remote_play.sessions') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_session_context(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_power_context(text)') IS NULL THEN
    RAISE EXCEPTION 'AGENT_POWER_CONTEXT059_REQUIRED_OBJECT_MISSING';
  END IF;

  SELECT count(*) INTO v_missing
  FROM (VALUES
    ('agent_device_id'),('rental_pc_id'),('status'),('request_expires_at')
  ) required(column_name)
  WHERE NOT EXISTS (
    SELECT 1 FROM information_schema.columns c
    WHERE c.table_schema='androiddb_v0'
      AND c.table_name='coin_rental_sessions'
      AND c.column_name=required.column_name
  );
  IF v_missing<>0 THEN
    RAISE EXCEPTION 'AGENT_POWER_CONTEXT059_REQUEST_COLUMNS_MISSING';
  END IF;

  SELECT pg_get_functiondef(
    'api.androiddb_v0_agent_power_context(text)'::regprocedure
  ) INTO v_power_context;

  IF position('androiddb_v0_agent_session_context' IN v_power_context)=0
     OR position('remote_play.sessions' IN v_power_context)=0
     OR position('power_guard' IN v_power_context)=0 THEN
    RAISE EXCEPTION 'AGENT_POWER_CONTEXT059_DB058_FUNCTION_MISMATCH';
  END IF;
END;
$agent_power_context_059_preflight$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_power_context(
  p_agent_token text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','api','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  v_session_context jsonb;
  v_active_coin boolean:=false;
  v_coin_session_pending boolean:=false;
  v_stop_pending boolean:=false;
  v_host_state text:='unknown';
  v_remote_active boolean:=false;
  v_power_guard boolean:=true;
  v_power_policy jsonb;
BEGIN
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  -- The connected row and durable STOP are reconciled by the existing DB context.
  v_session_context:=api.androiddb_v0_agent_session_context(p_agent_token);
  v_active_coin:=nullif(v_session_context->>'active_coin_session_id','') IS NOT NULL;
  v_stop_pending:=coalesce((v_session_context->>'stop_session_required')::boolean,false);
  v_host_state:=coalesce(v_session_context->>'host_state','unknown');

  -- A reservation is already a renter preparing to enter. Never allow standby
  -- Sleep during an unexpired requested session, even before StarDesk becomes ACTIVE.
  -- NULL request_expires_at is treated as pending (fail closed), not as expired.
  SELECT EXISTS (
    SELECT 1
    FROM androiddb_v0.coin_rental_sessions s
    WHERE s.agent_device_id=d.id
      AND s.rental_pc_id=d.rental_pc_id
      AND s.status='requested'
      AND (s.request_expires_at IS NULL OR s.request_expires_at>clock_timestamp())
  ) INTO v_coin_session_pending;

  SELECT EXISTS (
    SELECT 1 FROM remote_play.sessions s
    WHERE s.org_id=d.org_id
      AND s.status IN ('starting','active')
      AND s.settled_at IS NULL
  ) INTO v_remote_active;

  SELECT jsonb_build_object(
    'sleep_after_minutes',p.sleep_after_minutes,
    'hibernate_after_minutes',p.hibernate_after_minutes,
    'enabled',p.sleep_after_minutes>0,
    'updated_at',p.updated_at
  ) INTO v_power_policy
  FROM androiddb_v0.agent_power_policies p
  WHERE p.agent_device_id=d.id AND p.org_id=d.org_id;

  IF v_power_policy IS NULL THEN
    v_power_policy:=jsonb_build_object(
      'sleep_after_minutes',0,'hibernate_after_minutes',0,
      'enabled',false,'updated_at',NULL
    );
  END IF;

  v_power_guard:=v_active_coin OR v_coin_session_pending OR v_stop_pending
    OR v_remote_active OR v_host_state<>'idle';

  RETURN jsonb_build_object(
    'ok',true,'agent_device_id',d.id,
    'active_coin_session',v_active_coin,
    'coin_session_pending',v_coin_session_pending,
    'stop_session_required',v_stop_pending,
    'host_state',v_host_state,
    'remote_play_active',v_remote_active,
    'power_guard',v_power_guard,
    'power_policy',v_power_policy,
    'server_time',clock_timestamp()
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_agent_power_context(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_power_context(text)
  TO stardesk_v0_runtime,stardesk_v0_login;

DO $agent_power_context_059_postflight$
DECLARE
  v_meta text;
  v_def text;
BEGIN
  SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role
    INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  SELECT pg_get_functiondef(
    'api.androiddb_v0_agent_power_context(text)'::regprocedure
  ) INTO v_def;

  IF v_meta IS DISTINCT FROM
     'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|stardesk_v0_runtime|stardesk_v0_login'
     OR position('v_coin_session_pending' IN v_def)=0
     OR position('request_expires_at' IN v_def)=0
     OR position('coin_session_pending' IN v_def)=0
     OR position('v_active_coin OR v_coin_session_pending' IN v_def)=0
     OR NOT has_function_privilege('stardesk_v0_runtime',
       'api.androiddb_v0_agent_power_context(text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login',
       'api.androiddb_v0_agent_power_context(text)','EXECUTE') THEN
    RAISE EXCEPTION 'AGENT_POWER_CONTEXT059_POSTFLIGHT_FAILED';
  END IF;
END;
$agent_power_context_059_postflight$;

COMMIT;
