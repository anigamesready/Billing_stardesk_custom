\set ON_ERROR_STOP on

-- Re-run the isolated DB045 scenario chain first; never target production here.
\i tests/partner-remote-045-postgres-smoke.sql

\echo 'Apply additive Agent pulse request-batch migration 046'
\i backend/android-db/migrations/046_agent_pulse_request_batch.sql

DO $agent_pulse_046_smoke$
DECLARE
  v_signature regprocedure;
  v_definition text;
  v_version text;
  v_runtime_role text;
  v_login_role text;
  v_heartbeat integer;
  v_monitor integer;
  v_monitor_lost integer;
  v_meter integer;
BEGIN
  v_signature:=to_regprocedure(
    'api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)'
  );
  IF v_signature IS NULL THEN
    RAISE EXCEPTION 'AGENT046_PULSE_FUNCTION_MISSING';
  END IF;
  IF NOT has_function_privilege('stardesk_v0_runtime',v_signature,'EXECUTE') THEN
    RAISE EXCEPTION 'AGENT046_RUNTIME_EXECUTE_GRANT_MISSING';
  END IF;

  SELECT pg_get_functiondef(v_signature) INTO v_definition;
  v_heartbeat:=position('api.androiddb_v0_agent_heartbeat' IN v_definition);
  v_monitor:=position('api.androiddb_v0_agent_ui_monitor_heartbeat' IN v_definition);
  v_monitor_lost:=position('api.androiddb_v0_agent_stardesk_session_event' IN v_definition);
  v_meter:=position('api.androiddb_v0_agent_stardesk_session_tick' IN v_definition);
  IF v_heartbeat=0 OR v_monitor<=v_heartbeat OR v_monitor_lost<=v_monitor OR v_meter<=v_monitor_lost THEN
    RAISE EXCEPTION 'AGENT046_PULSE_DB_OPERATION_ORDER_CHANGED';
  END IF;
  IF position('SECURITY DEFINER' IN upper(v_definition))=0
     OR position('SET search_path' IN v_definition)=0 THEN
    RAISE EXCEPTION 'AGENT046_PULSE_SECURITY_DEFINITION_MISSING';
  END IF;

  SELECT schema_version,runtime_role,api_login_role
    INTO v_version,v_runtime_role,v_login_role
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;
  IF v_version<>'androiddb_v0_046_agent_pulse_request_batch'
     OR v_runtime_role<>'stardesk_v0_runtime'
     OR v_login_role<>'stardesk_v0_login' THEN
    RAISE EXCEPTION 'AGENT046_SCHEMA_MARKER_INVALID';
  END IF;

  -- The migration is additive: it creates one API wrapper and does not alter
  -- session, Coin, wallet, pairing, account, or Agent-device tables.
  RAISE NOTICE 'PASS: Agent pulse 046 is installed, runtime-restricted, and preserves heartbeat -> monitor lease -> monitor_lost -> Coin tick order.';
END;
$agent_pulse_046_smoke$;

\echo 'PASS: DB045 + additive DB046 Agent pulse smoke test.'
