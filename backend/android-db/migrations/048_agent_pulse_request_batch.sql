-- StarDesk Custom 048: batch the existing 15-second Agent pulse into one HTTP/API request.
-- The underlying heartbeat, monitor lease, monitor_lost and Coin-meter routines
-- remain unchanged and execute in their previous order. No rental/Coin/session
-- tables or balances are modified by this migration.
BEGIN;

DO $agent_pulse_048_preflight$
DECLARE
  v_schema_version text;
  v_source_ref text;
  v_runtime_role text;
  v_login_role text;
  v_missing text[] := '{}'::text[];
BEGIN
  SELECT schema_version,source_ref,runtime_role,api_login_role
    INTO v_schema_version,v_source_ref,v_runtime_role,v_login_role
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_INSTALL_METADATA_MISSING';
  END IF;
  IF v_runtime_role<>'stardesk_v0_runtime'
     OR v_login_role<>'stardesk_v0_login' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_048_ROLE_BASELINE_MISMATCH';
  END IF;
  IF NOT (
    (v_schema_version='androiddb_v0_044_admin_daily_rental_pc_schedule'
      AND v_source_ref IN (
        'ADMIN_DAILY_RENTAL_PC_SCHEDULE_044',
        'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'
      ))
    OR
    (v_schema_version='androiddb_v0_048_agent_pulse_request_batch'
      AND v_source_ref='AGENT_PULSE_REQUEST_BATCH_048')
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_048_REQUIRES_DB044_045_BASELINE (schema %, source %)',
      v_schema_version,v_source_ref;
  END IF;

  IF to_regprocedure('api.androiddb_v0_agent_heartbeat(text,text,text,text,text)') IS NULL THEN
    v_missing:=array_append(v_missing,'androiddb_v0_agent_heartbeat');
  END IF;
  IF to_regprocedure('api.androiddb_v0_agent_ui_monitor_heartbeat(text)') IS NULL THEN
    v_missing:=array_append(v_missing,'androiddb_v0_agent_ui_monitor_heartbeat');
  END IF;
  IF to_regprocedure('api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)') IS NULL THEN
    v_missing:=array_append(v_missing,'androiddb_v0_agent_stardesk_session_event');
  END IF;
  IF to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)') IS NULL THEN
    v_missing:=array_append(v_missing,'androiddb_v0_agent_stardesk_session_tick');
  END IF;
  IF cardinality(v_missing)>0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_048_DEPENDENCY_MISSING: %',array_to_string(v_missing,',');
  END IF;
END;
$agent_pulse_048_preflight$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_pulse(
  p_agent_token text,
  p_agent_version text,
  p_computer_name text,
  p_windows_version text,
  p_gpu_name text,
  p_monitor_alive boolean,
  p_monitor_lost_event_id uuid,
  p_event_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','extensions','pg_catalog'
AS $function$
DECLARE
  v_heartbeat jsonb;
  v_monitor jsonb;
  v_monitor_lost jsonb;
  v_meter jsonb;
  v_sqlstate text;
BEGIN
  -- 1. Always heartbeat first. This retains the existing pairing validation,
  -- device metadata updates and durable command delivery.
  v_heartbeat:=api.androiddb_v0_agent_heartbeat(
    p_agent_token,p_agent_version,p_computer_name,p_windows_version,p_gpu_name
  );

  -- 2. Refresh the UI monitor lease only while the local Tray monitor is fresh.
  -- A monitor write failure must not suppress the Coin meter or command response,
  -- matching the old Agent's independent try/catch behavior.
  IF coalesce(p_monitor_alive,false) THEN
    BEGIN
      v_monitor:=api.androiddb_v0_agent_ui_monitor_heartbeat(p_agent_token);
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_sqlstate=RETURNED_SQLSTATE;
      v_monitor:=jsonb_build_object(
        'ok',false,'error','UI_MONITOR_HEARTBEAT_FAILED','sqlstate',v_sqlstate
      );
    END;
  ELSE
    v_monitor:=jsonb_build_object('ok',true,'skipped',true,'reason','MONITOR_NOT_FRESH');
  END IF;

  -- 3. On the one-shot monitor timeout, enqueue the existing durable STOP before
  -- the meter tick, preserving the original order. Meter continuity remains
  -- governed exclusively by migrations 040/042 and the Agent-confirmed STOP.
  IF p_monitor_lost_event_id IS NOT NULL THEN
    BEGIN
      v_monitor_lost:=api.androiddb_v0_agent_stardesk_session_event(
        p_agent_token,'monitor_lost',p_monitor_lost_event_id
      );
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_sqlstate=RETURNED_SQLSTATE;
      v_monitor_lost:=jsonb_build_object(
        'ok',false,'error','MONITOR_LOST_EVENT_FAILED','sqlstate',v_sqlstate
      );
    END;
  ELSE
    v_monitor_lost:=jsonb_build_object('ok',true,'skipped',true);
  END IF;

  -- 4. Tick the authoritative server-time Coin meter on every existing 15s
  -- service pulse. This is the same DB routine and same cadence as before.
  BEGIN
    v_meter:=api.androiddb_v0_agent_stardesk_session_tick(p_agent_token,p_event_id);
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_sqlstate=RETURNED_SQLSTATE;
    v_meter:=jsonb_build_object(
      'ok',false,'error','SESSION_METER_TICK_FAILED','sqlstate',v_sqlstate
    );
  END;

  RETURN v_heartbeat || jsonb_build_object(
    'ui_monitor',v_monitor,
    'monitor_lost',v_monitor_lost,
    'session_meter',v_meter,
    'coin_exhausted',
      CASE WHEN lower(coalesce(v_meter->>'coin_exhausted','false'))='true'
           THEN true ELSE false END
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)
  TO stardesk_v0_runtime;

DO $agent_pulse_048_postflight$
DECLARE
  v_rows integer;
BEGIN
  UPDATE private.stardesk_custom_install_meta
  SET schema_version='androiddb_v0_048_agent_pulse_request_batch',
      source_ref='AGENT_PULSE_REQUEST_BATCH_048'
  WHERE singleton IS TRUE
    AND runtime_role='stardesk_v0_runtime'
    AND api_login_role='stardesk_v0_login'
    AND schema_version IN (
      'androiddb_v0_044_admin_daily_rental_pc_schedule',
      'androiddb_v0_048_agent_pulse_request_batch'
    )
    AND source_ref IN (
      'ADMIN_DAILY_RENTAL_PC_SCHEDULE_044',
      'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045',
      'AGENT_PULSE_REQUEST_BATCH_048'
    );
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_048_SCHEMA_MARKER_UPDATE_FAILED';
  END IF;

  IF (SELECT schema_version='androiddb_v0_048_agent_pulse_request_batch'
             AND source_ref='AGENT_PULSE_REQUEST_BATCH_048'
      FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE) IS NOT TRUE
     OR to_regprocedure('api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)') IS NULL
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_048_POSTCHECK_FAILED';
  END IF;
END;
$agent_pulse_048_postflight$;

COMMIT;
