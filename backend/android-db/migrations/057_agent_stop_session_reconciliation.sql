BEGIN;

-- 057 is a function-only repair. The DB schema/RPC signatures and billing
-- arithmetic remain unchanged; preserve the already-installed DB056 marker.
DO $preflight$
DECLARE
  v_meta text;
BEGIN
  SELECT schema_version||'|'||source_ref
    INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_meta <> 'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'AGENT_STOP057_BASELINE_MISMATCH: %', v_meta;
  END IF;

  IF to_regprocedure('api.androiddb_v0_agent_session_context(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)') IS NULL THEN
    RAISE EXCEPTION 'AGENT_STOP057_REQUIRED_FUNCTION_MISSING';
  END IF;

  IF to_regclass('androiddb_v0.androiddb_v0_one_connected_coin_session_per_agent') IS NULL THEN
    RAISE EXCEPTION 'AGENT_STOP057_SINGLE_ACTIVE_SESSION_GUARD_MISSING';
  END IF;
END;
$preflight$;

-- STOP057_CONTEXT_RECOVER_CONNECTED_ROW:
-- A rental row with status=connected is authoritative even if the cached
-- agent_devices.active_coin_session_id pointer is NULL or stale. Repair the
-- pointer before the next Coin pulse; the next tick settles elapsed server time
-- from coin_rental_sessions.last_billed_at, so no billable interval is skipped.
CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_session_context(p_agent_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  c androiddb_v0.agent_stop_commands%ROWTYPE;
  v_active_session_id uuid;
  v_host_state text;
BEGIN
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  IF d.active_coin_session_id IS NOT NULL THEN
    SELECT * INTO s
    FROM androiddb_v0.coin_rental_sessions
    WHERE id=d.active_coin_session_id
      AND agent_device_id=d.id
      AND rental_pc_id=d.rental_pc_id
      AND status='connected'
    FOR UPDATE;
    IF FOUND THEN
      v_active_session_id:=s.id;
    END IF;
  END IF;

  IF v_active_session_id IS NULL THEN
    -- The connected rental row is the source of truth if the device pointer
    -- was cleared or left pointing at a terminal/stale session.
    SELECT * INTO s
    FROM androiddb_v0.coin_rental_sessions
    WHERE agent_device_id=d.id
      AND rental_pc_id=d.rental_pc_id
      AND status='connected'
    ORDER BY connected_at DESC, id
    LIMIT 1
    FOR UPDATE;

    IF FOUND THEN
      v_active_session_id:=s.id;
      UPDATE androiddb_v0.agent_devices
      SET active_coin_session_id=s.id,
          stardesk_session_active=true,
          stardesk_session_state=CASE
            WHEN coalesce(stardesk_session_state,'unknown')='idle' THEN 'unknown'
            ELSE coalesce(stardesk_session_state,'unknown')
          END,
          last_stardesk_session_state_at=CASE
            WHEN coalesce(stardesk_session_state,'unknown')='idle'
              THEN clock_timestamp()
            ELSE last_stardesk_session_state_at
          END,
          updated_at=clock_timestamp()
      WHERE id=d.id
      RETURNING * INTO d;
    END IF;
  END IF;

  SELECT * INTO c
  FROM androiddb_v0.agent_stop_commands
  WHERE agent_device_id=d.id AND status='pending'
  ORDER BY requested_at
  LIMIT 1;

  -- If no rental row is connected and no durable STOP remains, an Agent
  -- pointer/session-state left from an already-ended rental is stale. Clear
  -- only the Agent's denormalized pointer/state; never change rental rows or Coin.
  IF v_active_session_id IS NULL
     AND c.id IS NULL
     AND (
       d.active_coin_session_id IS NOT NULL
       OR coalesce(d.stardesk_session_active,false)
       OR coalesce(d.stardesk_session_state,'unknown')<>'idle'
     ) THEN
    UPDATE androiddb_v0.agent_devices
    SET active_coin_session_id=NULL,
        stardesk_session_active=false,
        stardesk_session_state='idle',
        last_stardesk_session_state_at=clock_timestamp(),
        updated_at=clock_timestamp()
    WHERE id=d.id
    RETURNING * INTO d;
  END IF;

  v_host_state:=coalesce(d.stardesk_session_state,'unknown');
  IF v_active_session_id IS NOT NULL AND v_host_state='idle' THEN
    -- Never report IDLE while the DB still has a connected rental row.
    v_host_state:='unknown';
  END IF;

  RETURN jsonb_build_object(
    'ok',true,
    'agent_device_id',d.id,
    'last_session_event_seq',d.last_session_event_seq,
    'active_coin_session_id',v_active_session_id,
    'active_session_registered',v_active_session_id IS NOT NULL,
    'projected_end_at',CASE
      WHEN v_active_session_id IS NOT NULL
        THEN private.androiddb_v0_coin_projected_end_at(v_active_session_id)
      ELSE NULL END,
    'host_state',v_host_state,
    'stop_session_required',c.id IS NOT NULL,
    'stop_command_id',c.id,
    'session_id',c.session_id,
    'stop_reason',c.reason,
    'server_time',clock_timestamp()
  );
END;
$function$;

-- STOP057_END_EVENT_RECOVERS_CONNECTED_RENTAL:
-- The compatibility event RPC derives ENDED/MONITOR_LOST from the actual
-- connected rental row, not only the Agent pointer. This keeps the existing
-- Android DB RPC contract stable while ensuring the right rental is settled.
CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_stardesk_session_event(
  p_agent_token text,
  p_event_type text,
  p_event_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  c androiddb_v0.agent_stop_commands%ROWTYPE;
  v_session_id uuid;
  v_event_seq bigint;
  event_name text:=lower(btrim(coalesce(p_event_type,'')));
BEGIN
  IF event_name NOT IN ('connected','ended','monitor_lost')
     OR p_event_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_SESSION_EVENT_INVALID';
  END IF;

  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  IF event_name='connected' THEN
    SELECT id INTO v_session_id
    FROM androiddb_v0.coin_rental_sessions
    WHERE rental_pc_id=d.rental_pc_id
      AND agent_device_id=d.id
      AND status='requested'
      AND request_expires_at>clock_timestamp()
    ORDER BY requested_at DESC
    LIMIT 1;
  ELSE
    -- Recover a connected session even when active_coin_session_id is stale.
    SELECT * INTO s
    FROM androiddb_v0.coin_rental_sessions
    WHERE agent_device_id=d.id
      AND rental_pc_id=d.rental_pc_id
      AND status='connected'
    ORDER BY connected_at DESC, id
    LIMIT 1
    FOR UPDATE;

    IF FOUND THEN
      v_session_id:=s.id;
      IF d.active_coin_session_id IS DISTINCT FROM s.id THEN
        UPDATE androiddb_v0.agent_devices
        SET active_coin_session_id=s.id,
            stardesk_session_active=true,
            stardesk_session_state=CASE
              WHEN coalesce(stardesk_session_state,'unknown')='idle' THEN 'unknown'
              ELSE coalesce(stardesk_session_state,'unknown')
            END,
            last_stardesk_session_state_at=CASE
              WHEN coalesce(stardesk_session_state,'unknown')='idle'
                THEN clock_timestamp()
              ELSE last_stardesk_session_state_at
            END,
            updated_at=clock_timestamp()
        WHERE id=d.id;
      END IF;
    ELSE
      -- An already queued durable STOP is acknowledged through confirm_stop;
      -- retain its session id so a retry does not silently become a no-op.
      SELECT * INTO c
      FROM androiddb_v0.agent_stop_commands
      WHERE agent_device_id=d.id AND status='pending'
      ORDER BY requested_at
      LIMIT 1;
      v_session_id:=coalesce(c.session_id,d.active_coin_session_id);
    END IF;
  END IF;

  SELECT last_session_event_seq INTO v_event_seq
  FROM androiddb_v0.agent_devices
  WHERE id=d.id;

  RETURN api.androiddb_v0_agent_stardesk_session_event_v2(
    p_agent_token,event_name,v_session_id,v_event_seq+1,p_event_id
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_agent_session_context(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_stardesk_session_event(text,text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_session_context(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_stardesk_session_event(text,text,uuid) TO stardesk_v0_runtime;

DO $postflight$
DECLARE
  v_meta text;
  v_context text;
  v_event text;
BEGIN
  SELECT schema_version||'|'||source_ref INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_meta <> 'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'AGENT_STOP057_METADATA_CHANGED: %',v_meta;
  END IF;

  v_context:=pg_get_functiondef('api.androiddb_v0_agent_session_context(text)'::regprocedure);
  v_event:=pg_get_functiondef('api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)'::regprocedure);

  -- Inspect executable function bodies, not SQL comments outside the function.
  IF position('active_coin_session_id=s.id' IN v_context)=0
     OR position('status=''connected''' IN v_context)=0
     OR position('active_coin_session_id=NULL' IN v_context)=0
     OR position('stardesk_session_state=''idle''' IN v_context)=0
     OR position('active_coin_session_id=s.id' IN v_event)=0
     OR position('status=''connected''' IN v_event)=0
     OR position('androiddb_v0_agent_stardesk_session_event_v2' IN v_event)=0 THEN
    RAISE EXCEPTION 'AGENT_STOP057_RECONCILIATION_POSTFLIGHT_FAILED';
  END IF;

END;
$postflight$;

COMMIT;
