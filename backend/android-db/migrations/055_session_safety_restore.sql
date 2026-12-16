-- StarDesk Custom DB 055: idempotent restoration of DB040/042 session safety.
-- Repairs function drift without downgrading schema_version or touching API/login/pairing.
BEGIN;

DO $preflight$
DECLARE
  v_schema text;
  v_source text;
  v_scale integer;
  v_price integer;
  v_missing text[] := '{}'::text[];
  v_event text;
  v_event_v2 text;
  v_tick text;
  v_pulse text;
BEGIN
  SELECT schema_version,source_ref
    INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'SESSION055_INSTALL_METADATA_MISSING';
  END IF;
  IF v_schema<>'androiddb_v0_048_agent_pulse_request_batch'
     OR v_source NOT IN ('AGENT_PULSE_REQUEST_BATCH_048','WOL_MULTI_PC_056') THEN
    RAISE EXCEPTION 'SESSION055_REQUIRES_DB048_AGENT_PULSE_BASELINE (schema %, source %)',
      v_schema,v_source;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_roles
    WHERE rolname='stardesk_v0_runtime' AND rolcanlogin IS FALSE AND rolsuper IS FALSE
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_roles
    WHERE rolname='stardesk_v0_login' AND rolcanlogin IS TRUE AND rolsuper IS FALSE
  ) THEN
    RAISE EXCEPTION 'SESSION055_ROLE_BASELINE_MISMATCH';
  END IF;

  SELECT coin_scale,coin_price_rupiah INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE;
  IF v_scale<>1 OR v_price<>10 THEN
    RAISE EXCEPTION 'SESSION055_NATIVE_COIN_BASELINE_MISMATCH (scale %, price %)',
      v_scale,v_price;
  END IF;

  SELECT array_remove(ARRAY[
    CASE WHEN to_regclass('androiddb_v0.agent_devices') IS NULL THEN 'agent_devices' END,
    CASE WHEN to_regclass('androiddb_v0.coin_rental_sessions') IS NULL THEN 'coin_rental_sessions' END,
    CASE WHEN to_regclass('androiddb_v0.coin_wallets') IS NULL THEN 'coin_wallets' END,
    CASE WHEN to_regclass('androiddb_v0.coin_lots') IS NULL THEN 'coin_lots' END,
    CASE WHEN to_regclass('androiddb_v0.agent_stop_commands') IS NULL THEN 'agent_stop_commands' END,
    CASE WHEN to_regprocedure('private.androiddb_v0_enqueue_agent_stop(uuid,uuid,text,jsonb)') IS NULL THEN 'enqueue_agent_stop' END,
    CASE WHEN to_regprocedure('private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)') IS NULL THEN 'coin_rental_charge' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_agent_pending_stop(text)') IS NULL THEN 'agent_pending_stop' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_agent_session_context(text)') IS NULL THEN 'agent_session_context' END,
    CASE WHEN to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NULL THEN 'coin_projected_end_at' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_agent_confirm_stop(text,uuid,uuid)') IS NULL THEN 'agent_confirm_stop' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)') IS NULL THEN 'agent_session_event_v1' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)') IS NULL THEN 'agent_session_event_v2' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)') IS NULL THEN 'agent_session_tick' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)') IS NULL THEN 'agent_pulse' END
  ],NULL) INTO v_missing;

  IF cardinality(v_missing)>0 THEN
    RAISE EXCEPTION 'SESSION055_REQUIRED_DB040_DB042_DB048_OBJECT_MISSING: %',
      array_to_string(v_missing,', ');
  END IF;

  v_event:=pg_get_functiondef(
    'api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)'::regprocedure
  );
  v_event_v2:=pg_get_functiondef(
    'api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)'::regprocedure
  );
  v_tick:=pg_get_functiondef(
    'api.androiddb_v0_agent_stardesk_session_tick(text,uuid)'::regprocedure
  );
  v_pulse:=pg_get_functiondef(
    'api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)'::regprocedure
  );


  IF position('androiddb_v0_agent_stardesk_session_event_v2' IN v_event)=0 THEN
    RAISE EXCEPTION 'SESSION055_LEGACY_EVENT_WRAPPER_NOT_BOUND_TO_V2';
  END IF;
  IF position('androiddb_v0_agent_stardesk_session_tick' IN v_pulse)=0
     OR position('androiddb_v0_agent_stardesk_session_event' IN v_pulse)=0 THEN
    RAISE EXCEPTION 'SESSION055_AGENT_PULSE_METER_OR_MONITOR_EVENT_MISSING';
  END IF;
  IF position('continue_until_agent_disconnect_confirmation' IN v_event_v2)=0
     AND position('ELSIF event_name=''monitor_lost'' THEN' IN v_event_v2)=0 THEN
    RAISE EXCEPTION 'SESSION055_MONITOR_LOST_HANDLER_NOT_FOUND';
  END IF;

  IF NOT has_function_privilege(
    'stardesk_v0_runtime',
    'api.androiddb_v0_agent_pending_stop(text)','EXECUTE'
  ) OR NOT has_function_privilege(
    'stardesk_v0_runtime',
    'api.androiddb_v0_agent_confirm_stop(text,uuid,uuid)','EXECUTE'
  ) OR NOT has_function_privilege(
    'stardesk_v0_runtime',
    'api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)','EXECUTE'
  ) THEN
    RAISE EXCEPTION 'SESSION055_AGENT_RPC_RUNTIME_GRANT_MISSING';
  END IF;

  -- Do not attempt to consolidate or delete duplicate pending STOP rows.
  -- Fail before creating the unique arbiter so every existing command is preserved.
  IF EXISTS (
    SELECT 1
    FROM androiddb_v0.agent_stop_commands
    WHERE status='pending'
    GROUP BY agent_device_id
    HAVING count(*)>1
  ) THEN
    RAISE EXCEPTION 'SESSION055_DUPLICATE_PENDING_STOP_COMMANDS_EXIST';
  END IF;

  -- Do not merge a legacy/sessionless STOP into a different live rental session.
  -- The Agent must first consume/confirm that durable command or an operator must
  -- reconcile it explicitly; this migration preserves all pending rows verbatim.
  IF EXISTS (
    SELECT 1
    FROM androiddb_v0.coin_rental_sessions s
    JOIN androiddb_v0.agent_stop_commands c
      ON c.agent_device_id=s.agent_device_id
     AND c.status='pending'
    WHERE s.status='connected'
      AND c.session_id IS DISTINCT FROM s.id
  ) THEN
    RAISE EXCEPTION 'SESSION055_PENDING_STOP_SESSION_CONFLICT';
  END IF;
END;
$preflight$;

-- Enforce exactly one pending STOP and one connected Coin session per Agent.
-- Existing duplicate data is never consolidated or deleted by this repair.
DO $connected_session_index_preflight$
DECLARE
  v_duplicate text;
BEGIN
  SELECT string_agg(agent_device_id::text, ', ' ORDER BY agent_device_id)
    INTO v_duplicate
  FROM (
    SELECT agent_device_id
    FROM androiddb_v0.coin_rental_sessions
    WHERE status='connected'
    GROUP BY agent_device_id
    HAVING count(*)>1
  ) duplicates;
  IF v_duplicate IS NOT NULL THEN
    RAISE EXCEPTION 'SESSION055_MULTIPLE_CONNECTED_SESSIONS_PER_AGENT: %',v_duplicate;
  END IF;
END;
$connected_session_index_preflight$;

CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_one_pending_agent_stop
  ON androiddb_v0.agent_stop_commands(agent_device_id)
  WHERE status='pending';

CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_one_connected_coin_session_per_agent
  ON androiddb_v0.coin_rental_sessions(agent_device_id)
  WHERE status='connected';

-- DB040 exact-zero repair: a tick consuming the remaining Coin must end now,
-- not one billing interval later. Idempotent and limited to this exact marker.
DO $exact_zero$
DECLARE
  v_definition text;
  v_rewritten text;
BEGIN
  v_definition:=pg_get_functiondef(
    'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'::regprocedure
  );
  IF position('v_exhausted:=v_due>=v_available;' IN v_definition)>0 THEN
    NULL;
  ELSE
    v_rewritten:=replace(
      v_definition,
      'v_exhausted:=v_due>v_available;',
      'v_exhausted:=v_due>=v_available;'
    );
    IF v_rewritten=v_definition
       OR position('v_exhausted:=v_due>=v_available;' IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'SESSION055_EXACT_ZERO_REPAIR_MARKER_MISSING';
    END IF;
    EXECUTE v_rewritten;
  END IF;
END;
$exact_zero$;

-- DB042 monitor_lost repair: UNKNOWN is not proof of disconnect. Keep CONNECTED,
-- enqueue a durable Stop, and continue DB billing until the Agent confirms IDLE.
DO $monitor_lost_continuity$
DECLARE
  v_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)'::regprocedure
  );

  v_old := $old$
      ELSIF event_name='monitor_lost' THEN
        IF s.status='connected' THEN
          v_billing_until:=least(
            clock_timestamp(),s.last_billed_at+interval '45 seconds'
          );
          charge:=private.androiddb_v0_coin_rental_charge(
            s.id,p_event_id,v_billing_until
          );
          UPDATE androiddb_v0.coin_rental_sessions
          SET status=CASE WHEN status='connected' THEN 'ended' ELSE status END,
              ended_at=coalesce(ended_at,v_billing_until),
              end_reason=coalesce(end_reason,'agent_heartbeat_timeout'),
              termination_status='pending',
              termination_requested_at=coalesce(termination_requested_at,clock_timestamp()),
              last_agent_event_seq=p_event_seq,
              updated_at=clock_timestamp()
          WHERE id=s.id
          RETURNING * INTO s;
        END IF;

        command_id:=private.androiddb_v0_enqueue_agent_stop(
          d.id,s.id,'monitor_lost',
          jsonb_build_object('event_id',p_event_id,'event_seq',p_event_seq)
        );

        UPDATE androiddb_v0.agent_devices
        SET stardesk_session_active=false,
            stardesk_session_state='unknown',
            last_stardesk_session_state_at=clock_timestamp(),
            last_session_event_seq=p_event_seq,
            updated_at=clock_timestamp()
        WHERE id=d.id;

        result:=jsonb_build_object(
          'ok',true,'active',false,'stop_session_required',true,
          'stop_command_id',command_id,'session_id',s.id,
          'status','ended','end_reason',coalesce(s.end_reason,'agent_heartbeat_timeout'),
          'settlement',charge,'host_state','unknown',
          'last_session_event_seq',p_event_seq
        );
$old$;

  v_new := $new$
      ELSIF event_name='monitor_lost' THEN
        -- UNKNOWN/monitor loss is not proof that the stream ended. Keep the
        -- session CONNECTED so the normal server-time meter keeps debiting.
        -- Queue a durable stop; confirm_stop will settle only after Agent
        -- proves the StarDesk host is actually disconnected/IDLE.
        command_id:=private.androiddb_v0_enqueue_agent_stop(
          d.id,s.id,'monitor_lost',
          jsonb_build_object(
            'event_id',p_event_id,
            'event_seq',p_event_seq,
            'meter_policy','continue_until_agent_disconnect_confirmation'
          )
        );

        IF s.status='connected' THEN
          UPDATE androiddb_v0.coin_rental_sessions
          SET termination_status='pending',
              termination_requested_at=coalesce(termination_requested_at,clock_timestamp()),
              last_agent_event_seq=p_event_seq,
              updated_at=clock_timestamp()
          WHERE id=s.id
          RETURNING * INTO s;
        END IF;

        UPDATE androiddb_v0.agent_devices
        SET stardesk_session_active=(s.status='connected'),
            stardesk_session_state='unknown',
            last_stardesk_session_state_at=clock_timestamp(),
            last_session_event_seq=p_event_seq,
            updated_at=clock_timestamp()
        WHERE id=d.id;

        result:=jsonb_build_object(
          'ok',true,
          'active',(s.status='connected'),
          'stop_session_required',true,
          'stop_command_id',command_id,
          'session_id',s.id,
          'status',s.status,
          'termination_status',CASE
            WHEN s.status='connected' THEN 'pending'
            ELSE coalesce(s.termination_status,'pending') END,
          'end_reason',s.end_reason,
          'host_state','unknown',
          'meter_policy','continue_until_agent_disconnect_confirmation',
          'last_agent_event_seq',p_event_seq
        );
$new$;

  IF position(v_new IN v_definition)>0 THEN
    NULL;
  ELSE
    v_rewritten:=replace(v_definition,v_old,v_new);
    IF v_rewritten=v_definition OR position(v_new IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'SESSION055_MONITOR_LOST_REPAIR_MARKER_MISSING';
    END IF;
    EXECUTE v_rewritten;
  END IF;
END;
$monitor_lost_continuity$;

-- A device may have at most one connected Coin session. Any pending STOP,
-- stale pointer, or non-idle/unknown Agent state must be resolved before start.
DO $single_active_session_guard$
DECLARE
  v_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)'::regprocedure
  );

  v_old := $old$
      ELSE
        -- A reservation is not a billing guarantee. Revalidate the account and
$old$;
  v_new := $new$
      ELSE
        -- SESSION055_ACTIVE_SESSION_GUARD: block any uncertain/non-idle device.
        IF (
          (d.active_coin_session_id IS NOT NULL
           AND d.active_coin_session_id IS DISTINCT FROM s.id)
          OR EXISTS (
            SELECT 1
            FROM androiddb_v0.coin_rental_sessions active_session
            WHERE active_session.agent_device_id=d.id
              AND active_session.status='connected'
              AND active_session.id<>s.id
          )
          OR EXISTS (
            SELECT 1
            FROM androiddb_v0.agent_stop_commands pending_stop
            WHERE pending_stop.agent_device_id=d.id
              AND pending_stop.status='pending'
          )
          OR coalesce(d.stardesk_session_active,false)
          OR coalesce(d.stardesk_session_state,'unknown')<>'idle'
        ) THEN
          -- Do not interrupt a different DB-connected session. For an uncertain
          -- host with no connected session, make STOP durable before returning.
          IF NOT EXISTS (
               SELECT 1
               FROM androiddb_v0.coin_rental_sessions connected_session
               WHERE connected_session.agent_device_id=d.id
                 AND connected_session.status='connected'
             )
             AND NOT EXISTS (
               SELECT 1
               FROM androiddb_v0.agent_stop_commands pending_stop
               WHERE pending_stop.agent_device_id=d.id
                 AND pending_stop.status='pending'
             ) THEN
            command_id:=private.androiddb_v0_enqueue_agent_stop(
              d.id,d.active_coin_session_id,'db_unconfirmed',
              jsonb_build_object(
                'reason','HOST_NOT_CONFIRMED_IDLE',
                'requested_session_id',s.id,
                'host_state',coalesce(d.stardesk_session_state,'unknown'),
                'event_id',p_event_id,'event_seq',p_event_seq
              )
            );

            UPDATE androiddb_v0.coin_rental_sessions
            SET termination_status='pending',
                termination_requested_at=coalesce(termination_requested_at,clock_timestamp()),
                stop_command_id=coalesce(stop_command_id,command_id),
                updated_at=clock_timestamp()
            WHERE id=d.active_coin_session_id
              AND agent_device_id=d.id
              AND status IN ('ended','failed');

            UPDATE androiddb_v0.agent_devices
            SET stardesk_session_state='unknown',
                last_stardesk_session_state_at=clock_timestamp(),
                updated_at=clock_timestamp()
            WHERE id=d.id;
          END IF;

          result:=jsonb_build_object(
            'ok',true,
            'ignored',true,
            'reason','ACTIVE_SESSION_GUARD_BLOCKED',
            'session_id',s.id,
            'active_coin_session_id',d.active_coin_session_id,
            'stop_command_id',coalesce(
              command_id,
              (SELECT pending_stop.id
               FROM androiddb_v0.agent_stop_commands pending_stop
               WHERE pending_stop.agent_device_id=d.id
                 AND pending_stop.status='pending'
               ORDER BY pending_stop.requested_at
               LIMIT 1)
            ),
            'stop_session_required',command_id IS NOT NULL OR EXISTS (
              SELECT 1
              FROM androiddb_v0.agent_stop_commands pending_stop
              WHERE pending_stop.agent_device_id=d.id
                AND pending_stop.status='pending'
            ),
            'last_session_event_seq',p_event_seq,
            'host_state',coalesce(d.stardesk_session_state,'unknown')
          );

          UPDATE androiddb_v0.agent_devices
          SET last_session_event_seq=p_event_seq,
              updated_at=clock_timestamp()
          WHERE id=d.id;

          INSERT INTO androiddb_v0.agent_session_event_receipts(
            agent_device_id,event_id,event_seq,session_id,event_type,result
          ) VALUES(
            d.id,p_event_id,p_event_seq,p_session_id,event_name,result
          );

          RETURN result;
        END IF;

        -- A reservation is not a billing guarantee. Revalidate the account and
$new$;

  IF position(v_new IN v_definition)>0 THEN
    NULL;
  ELSE
    v_rewritten:=replace(v_definition,v_old,v_new);
    IF v_rewritten=v_definition OR position(v_new IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'SESSION055_SINGLE_ACTIVE_SESSION_REPAIR_MARKER_MISSING';
    END IF;
    EXECUTE v_rewritten;
  END IF;
END;
$single_active_session_guard$;

-- DB042 tick repair: do not end billing just because monitor state is UNKNOWN
-- or last_billed_at is older than 45 seconds. Agent-confirmed STOP is authoritative.
DO $coin_meter_continuity$
DECLARE
  v_definition text;
  v_rewritten text;
  v_old_host text := $old$IF coalesce(d.stardesk_session_state,'unknown')<>'active' THEN$old$;
  v_new_host text := $new$IF FALSE THEN$new$;
  v_old_timeout text := $old$IF clock_timestamp()-s.last_billed_at>interval '45 seconds' THEN$old$;
  v_new_timeout text := $new$IF FALSE THEN$new$;
BEGIN
  v_definition:=pg_get_functiondef(
    'api.androiddb_v0_agent_stardesk_session_tick(text,uuid)'::regprocedure
  );
  IF position(v_new_host IN v_definition)>0
     AND position(v_new_timeout IN v_definition)>0 THEN
    NULL;
  ELSE
    v_rewritten:=replace(v_definition,v_old_host,v_new_host);
    v_rewritten:=replace(v_rewritten,v_old_timeout,v_new_timeout);
    IF v_rewritten=v_definition
       OR position(v_new_host IN v_rewritten)=0
       OR position(v_new_timeout IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'SESSION055_COIN_METER_REPAIR_MARKER_MISSING';
    END IF;
    EXECUTE v_rewritten;
  END IF;
END;
$coin_meter_continuity$;

-- enqueue_agent_stop uses ON CONFLICT(agent_device_id) WHERE status='pending'.
-- Install its matching arbiter before creating the trigger or running recovery.
-- Existing pending commands are preserved; duplicate pending commands per Agent
-- intentionally fail closed rather than being deleted or merged automatically.
CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_one_pending_agent_stop
  ON androiddb_v0.agent_stop_commands(agent_device_id)
  WHERE status='pending';

-- Ensure every DB040 transition to unsafe-ended state keeps a durable Stop row.
CREATE OR REPLACE FUNCTION private.androiddb_v0_coin_session_stop_trigger()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  v_command_id uuid;
BEGIN
  IF OLD.status='connected'
     AND NEW.status='ended'
     AND NEW.end_reason IN (
       'coin_exhausted','agent_heartbeat_timeout','agent_state_unconfirmed',
       'unreserved_connection','monitor_lost','db_unconfirmed'
     ) THEN
    v_command_id:=private.androiddb_v0_enqueue_agent_stop(
      NEW.agent_device_id,NEW.id,NEW.end_reason,
      jsonb_build_object('session_id',NEW.id,'end_reason',NEW.end_reason)
    );

    UPDATE androiddb_v0.coin_rental_sessions
    SET termination_status='pending',
        termination_requested_at=coalesce(termination_requested_at,clock_timestamp()),
        stop_command_id=v_command_id,
        updated_at=clock_timestamp()
    WHERE id=NEW.id;
  END IF;

  RETURN NEW;
END;
$function$;

-- Remove the earlier manually installed compatibility trigger before replacing it
-- with the canonical DB055 trigger; both call the same enqueue function.
DROP TRIGGER IF EXISTS trg_coin_session_stop_after_end
  ON androiddb_v0.coin_rental_sessions;
DROP TRIGGER IF EXISTS androiddb_v0_coin_session_stop_required
  ON androiddb_v0.coin_rental_sessions;
CREATE TRIGGER androiddb_v0_coin_session_stop_required
AFTER UPDATE OF status,end_reason ON androiddb_v0.coin_rental_sessions
FOR EACH ROW
EXECUTE FUNCTION private.androiddb_v0_coin_session_stop_trigger();

-- Repair missed historical exact-zero Stop rows without affecting any active
-- rental, wallet, Coin balance, pairing identity, or other session status.
DO $recover_missed_coin_stops$
DECLARE
  s record;
  pending record;
  v_command_id uuid;
BEGIN
  UPDATE androiddb_v0.coin_rental_sessions rs
  SET termination_status='confirmed',
      termination_confirmed_at=coalesce(rs.termination_confirmed_at,c.confirmed_at),
      stop_command_id=coalesce(rs.stop_command_id,c.id),
      updated_at=clock_timestamp()
  FROM androiddb_v0.agent_stop_commands c
  WHERE c.session_id=rs.id
    AND c.status='confirmed'
    AND rs.status='ended'
    AND rs.end_reason='coin_exhausted'
    AND rs.termination_status<>'confirmed';

  FOR s IN
    SELECT rs.id,rs.agent_device_id
    FROM androiddb_v0.coin_rental_sessions rs
    WHERE rs.status='ended'
      AND rs.end_reason='coin_exhausted'
      AND rs.termination_status<>'confirmed'
      AND NOT EXISTS (
        SELECT 1 FROM androiddb_v0.agent_stop_commands c
        WHERE c.session_id=rs.id AND c.status='confirmed'
      )
    ORDER BY rs.ended_at DESC NULLS LAST
  LOOP
    SELECT c.id,c.session_id,c.reason INTO pending
    FROM androiddb_v0.agent_stop_commands c
    WHERE c.agent_device_id=s.agent_device_id
      AND c.status='pending'
    ORDER BY c.requested_at
    LIMIT 1
    FOR UPDATE;

    IF FOUND THEN
      -- Never repurpose a sessionless command for a different reason (for
      -- example unreserved_connection). Keep that durable request untouched.
      IF pending.session_id IS NOT NULL AND pending.session_id<>s.id THEN
        CONTINUE;
      END IF;
      IF pending.session_id IS NULL AND pending.reason IS DISTINCT FROM 'coin_exhausted' THEN
        CONTINUE;
      END IF;
      v_command_id:=pending.id;
      UPDATE androiddb_v0.agent_stop_commands
      SET session_id=s.id,
          details=details||jsonb_build_object(
            'recovered_by','SESSION_SAFETY_REPAIR_055',
            'reason','coin_exhausted'
          ),
          updated_at=clock_timestamp()
      WHERE id=v_command_id AND status='pending';
    ELSE
      v_command_id:=private.androiddb_v0_enqueue_agent_stop(
        s.agent_device_id,s.id,'coin_exhausted',
        jsonb_build_object('recovered_by','SESSION_SAFETY_REPAIR_055','reason','coin_exhausted')
      );
    END IF;

    UPDATE androiddb_v0.coin_rental_sessions
    SET termination_status='pending',
        termination_requested_at=coalesce(termination_requested_at,clock_timestamp()),
        stop_command_id=v_command_id,
        updated_at=clock_timestamp()
    WHERE id=s.id AND termination_status<>'confirmed';
  END LOOP;
END;
$recover_missed_coin_stops$;

-- Queue STOP for stale active pointers, but never rewrite an existing pending
-- command (especially a sessionless unreserved_connection command).
DO $recover_stale_active_bindings$
DECLARE
  d record;
  s record;
  pending record;
  v_command_id uuid;
BEGIN
  FOR d IN
    SELECT ad.id,ad.active_coin_session_id
    FROM androiddb_v0.agent_devices ad
    WHERE ad.active_coin_session_id IS NOT NULL
      AND NOT EXISTS (
        SELECT 1
        FROM androiddb_v0.coin_rental_sessions connected_session
        WHERE connected_session.id=ad.active_coin_session_id
          AND connected_session.agent_device_id=ad.id
          AND connected_session.status='connected'
      )
    ORDER BY ad.id
    FOR UPDATE OF ad
  LOOP
    SELECT rs.id,rs.status,rs.end_reason
      INTO s
    FROM androiddb_v0.coin_rental_sessions rs
    WHERE rs.id=d.active_coin_session_id
      AND rs.agent_device_id=d.id
    FOR UPDATE;

    IF s.id IS NULL OR s.status NOT IN ('ended','failed') THEN
      RAISE EXCEPTION
        'SESSION055_STALE_ACTIVE_POINTER_NOT_SAFE_TO_RECOVER: agent %, session %',
        d.id,d.active_coin_session_id;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM androiddb_v0.coin_rental_sessions connected_session
      WHERE connected_session.agent_device_id=d.id
        AND connected_session.status='connected'
    ) THEN
      RAISE EXCEPTION
        'SESSION055_STALE_POINTER_CONFLICTS_WITH_CONNECTED_SESSION: agent %, pointer %',
        d.id,d.active_coin_session_id;
    END IF;

    SELECT c.id,c.session_id,c.reason
      INTO pending
    FROM androiddb_v0.agent_stop_commands c
    WHERE c.agent_device_id=d.id
      AND c.status='pending'
    ORDER BY c.requested_at
    LIMIT 1
    FOR UPDATE;

    IF FOUND THEN
      v_command_id:=pending.id;
    ELSE
      v_command_id:=private.androiddb_v0_enqueue_agent_stop(
        d.id,s.id,'db_unconfirmed',
        jsonb_build_object(
          'recovered_by','SESSION_SAFETY_REPAIR_055',
          'reason','STALE_ACTIVE_SESSION_POINTER',
          'session_status',s.status,
          'end_reason',s.end_reason
        )
      );
    END IF;

    UPDATE androiddb_v0.coin_rental_sessions
    SET termination_status='pending',
        termination_requested_at=coalesce(termination_requested_at,clock_timestamp()),
        stop_command_id=coalesce(stop_command_id,v_command_id),
        updated_at=clock_timestamp()
    WHERE id=s.id
      AND agent_device_id=d.id
      AND status IN ('ended','failed');

    UPDATE androiddb_v0.agent_devices
    SET stardesk_session_state='unknown',
        last_stardesk_session_state_at=clock_timestamp(),
        updated_at=clock_timestamp()
    WHERE id=d.id;
  END LOOP;
END;
$recover_stale_active_bindings$;

-- A host not proven IDLE must have one durable STOP before it can accept a rental.
DO $recover_unknown_agent_states$
DECLARE
  d record;
  v_command_id uuid;
BEGIN
  FOR d IN
    SELECT ad.id,ad.active_coin_session_id,ad.stardesk_session_state
    FROM androiddb_v0.agent_devices ad
    WHERE (
      coalesce(ad.stardesk_session_active,false)
      OR coalesce(ad.stardesk_session_state,'unknown')<>'idle'
    )
      AND NOT EXISTS (
        SELECT 1 FROM androiddb_v0.coin_rental_sessions rs
        WHERE rs.agent_device_id=ad.id AND rs.status='connected'
      )
      AND NOT EXISTS (
        SELECT 1 FROM androiddb_v0.agent_stop_commands c
        WHERE c.agent_device_id=ad.id AND c.status='pending'
      )
    ORDER BY ad.id
    FOR UPDATE OF ad
  LOOP
    v_command_id:=private.androiddb_v0_enqueue_agent_stop(
      d.id,d.active_coin_session_id,'db_unconfirmed',
      jsonb_build_object(
        'recovered_by','SESSION_SAFETY_REPAIR_055',
        'reason','HOST_NOT_CONFIRMED_IDLE',
        'host_state',coalesce(d.stardesk_session_state,'unknown')
      )
    );

    UPDATE androiddb_v0.agent_devices
    SET stardesk_session_state='unknown',
        last_stardesk_session_state_at=clock_timestamp(),
        updated_at=clock_timestamp()
    WHERE id=d.id;
  END LOOP;
END;
$recover_unknown_agent_states$;

-- A host-wide authenticated STOP acknowledgement confirms all terminal
-- sessions belonging to that Agent, not just the session id on the command.
DO $confirm_stop_terminal_sessions$
DECLARE
  v_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'api.androiddb_v0_agent_confirm_stop(text,uuid,uuid)'::regprocedure
  );

  v_old := $old$
  IF d.active_coin_session_id IS NOT NULL
     AND d.active_coin_session_id IS DISTINCT FROM c.session_id THEN
$old$;
  v_new := $new$
  IF d.active_coin_session_id IS NOT NULL
     AND d.active_coin_session_id IS DISTINCT FROM c.session_id
     AND NOT EXISTS (
       SELECT 1
       FROM androiddb_v0.coin_rental_sessions pointer_session
       WHERE pointer_session.id=d.active_coin_session_id
         AND pointer_session.agent_device_id=d.id
         AND pointer_session.status IN ('ended','failed')
     ) THEN
$new$;

  v_rewritten:=replace(v_definition,v_old,v_new);
  IF v_rewritten=v_definition OR position(v_new IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'SESSION055_CONFIRM_STOP_POINTER_GUARD_MARKER_MISSING';
  END IF;
  v_definition:=v_rewritten;

  v_old := $old$
      OR active_coin_session_id=c.session_id
    )
  RETURNING * INTO updated_d;
$old$;
  v_new := $new$
      OR active_coin_session_id=c.session_id
      OR EXISTS (
        SELECT 1
        FROM androiddb_v0.coin_rental_sessions pointer_session
        WHERE pointer_session.id=androiddb_v0.agent_devices.active_coin_session_id
          AND pointer_session.agent_device_id=androiddb_v0.agent_devices.id
          AND pointer_session.status IN ('ended','failed')
      )
    )
  RETURNING * INTO updated_d;
$new$;

  v_rewritten:=replace(v_definition,v_old,v_new);
  IF v_rewritten=v_definition OR position(v_new IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'SESSION055_CONFIRM_STOP_CLEAR_POINTER_MARKER_MISSING';
  END IF;
  v_definition:=v_rewritten;

  v_old := $old$
  IF c.session_id IS NOT NULL THEN
    UPDATE androiddb_v0.coin_rental_sessions
    SET termination_status='confirmed',
        termination_confirmed_at=coalesce(termination_confirmed_at,clock_timestamp()),
        updated_at=clock_timestamp()
    WHERE id=c.session_id
      AND agent_device_id=d.id
      AND status<>'connected';
  END IF;
$old$;
  v_new := $new$
  -- SESSION055_CONFIRM_TERMINAL_SESSIONS: authenticated host-idle ACK is device-wide.
  UPDATE androiddb_v0.coin_rental_sessions
  SET termination_status='confirmed',
      termination_confirmed_at=coalesce(termination_confirmed_at,clock_timestamp()),
      stop_command_id=coalesce(stop_command_id,c.id),
      updated_at=clock_timestamp()
  WHERE agent_device_id=d.id
    AND status IN ('ended','failed')
    AND termination_status<>'confirmed';
$new$;

  v_rewritten:=replace(v_definition,v_old,v_new);
  IF v_rewritten=v_definition OR position(v_new IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'SESSION055_CONFIRM_STOP_TERMINAL_SESSIONS_MARKER_MISSING';
  END IF;

  EXECUTE v_rewritten;
END;
$confirm_stop_terminal_sessions$;

-- DB-authoritative Agent session context. Do not trust the device pointer alone:
-- a session counts as authorized only while its matching rental row remains CONNECTED.
-- Lock order is Agent device first, then session, matching the billing tick/event paths.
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

  SELECT * INTO c
  FROM androiddb_v0.agent_stop_commands
  WHERE agent_device_id=d.id AND status='pending'
  ORDER BY requested_at
  LIMIT 1;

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
    'host_state',coalesce(d.stardesk_session_state,'unknown'),
    'stop_session_required',c.id IS NOT NULL,
    'stop_command_id',c.id,
    'session_id',c.session_id,
    'stop_reason',c.reason,
    'server_time',clock_timestamp()
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_agent_session_context(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_session_context(text) TO stardesk_v0_runtime;

-- Extend the existing 15-second pulse with the authoritative DB session context.
-- This lets the Windows Service cache durable STOP state and relay it locally to
-- Tray without issuing another Cloudflare request for every local monitor poll.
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
  v_session_context jsonb;
  v_sqlstate text;
BEGIN
  v_heartbeat:=api.androiddb_v0_agent_heartbeat(
    p_agent_token,p_agent_version,p_computer_name,p_windows_version,p_gpu_name
  );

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

  BEGIN
    v_meter:=api.androiddb_v0_agent_stardesk_session_tick(p_agent_token,p_event_id);
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_sqlstate=RETURNED_SQLSTATE;
    v_meter:=jsonb_build_object(
      'ok',false,'error','SESSION_METER_TICK_FAILED','sqlstate',v_sqlstate
    );
  END;

  BEGIN
    -- Includes active_coin_session_id and the first durable pending STOP command.
    v_session_context:=api.androiddb_v0_agent_session_context(p_agent_token);
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_sqlstate=RETURNED_SQLSTATE;
    v_session_context:=jsonb_build_object(
      'ok',false,'error','SESSION_CONTEXT_FAILED','sqlstate',v_sqlstate
    );
  END;

  RETURN v_heartbeat || jsonb_build_object(
    'ui_monitor',v_monitor,
    'monitor_lost',v_monitor_lost,
    'session_meter',v_meter,
    'session_context',v_session_context,
    'coin_exhausted',
      CASE WHEN lower(coalesce(v_meter->>'coin_exhausted','false'))='true'
           THEN true ELSE false END
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)
  TO stardesk_v0_runtime;

DO $postflight$
DECLARE
  v_meta text;
  v_event text;
  v_tick text;
  v_charge text;
  v_pulse text;
  v_session_context text;
  v_confirm text;
BEGIN
  SELECT schema_version||'|'||source_ref
    INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_meta NOT IN (
    'androiddb_v0_048_agent_pulse_request_batch|AGENT_PULSE_REQUEST_BATCH_048',
    'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056'
  ) THEN
    RAISE EXCEPTION 'SESSION055_INSTALL_METADATA_CHANGED: %',v_meta;
  END IF;

  v_event:=pg_get_functiondef(
    'api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)'::regprocedure
  );
  v_tick:=pg_get_functiondef(
    'api.androiddb_v0_agent_stardesk_session_tick(text,uuid)'::regprocedure
  );
  v_charge:=pg_get_functiondef(
    'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'::regprocedure
  );
  v_pulse:=pg_get_functiondef(
    'api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)'::regprocedure
  );
  v_session_context:=pg_get_functiondef(
    'api.androiddb_v0_agent_session_context(text)'::regprocedure
  );
  v_confirm:=pg_get_functiondef(
    'api.androiddb_v0_agent_confirm_stop(text,uuid,uuid)'::regprocedure
  );

  IF position('ACTIVE_SESSION_GUARD_BLOCKED' IN v_event)=0
     OR position('SESSION055_CONFIRM_TERMINAL_SESSIONS' IN v_confirm)=0
     OR position('v_exhausted:=v_due>=v_available;' IN v_charge)=0
     OR position('continue_until_agent_disconnect_confirmation' IN v_event)=0
     OR position('IF FALSE THEN' IN v_tick)=0
     OR (length(v_tick)-length(replace(v_tick,'IF FALSE THEN','')))/length('IF FALSE THEN')<>2
     OR position('agent_stop_commands' IN pg_get_functiondef(
       'api.androiddb_v0_agent_pending_stop(text)'::regprocedure
     ))=0
     OR position('androiddb_v0_agent_stardesk_session_tick' IN v_pulse)=0
     OR position('androiddb_v0_agent_session_context' IN v_pulse)=0
     OR position('private.androiddb_v0_coin_projected_end_at' IN v_session_context)=0 THEN
    RAISE EXCEPTION 'SESSION055_SAFETY_POSTFLIGHT_FAILED';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_trigger t
    WHERE t.tgrelid='androiddb_v0.coin_rental_sessions'::regclass
      AND t.tgname='androiddb_v0_coin_session_stop_required'
      AND t.tgenabled IN ('O','A')
      AND NOT t.tgisinternal
  ) THEN
    RAISE EXCEPTION 'SESSION055_DURABLE_STOP_TRIGGER_NOT_ACTIVE';
  END IF;

  IF to_regclass('androiddb_v0.androiddb_v0_one_pending_agent_stop') IS NULL
     OR position('WHERE (status = ''pending''::text)' IN pg_get_indexdef(
       to_regclass('androiddb_v0.androiddb_v0_one_pending_agent_stop')
     ))=0 THEN
    RAISE EXCEPTION 'SESSION055_PENDING_STOP_UNIQUE_INDEX_MISSING';
  END IF;

  IF to_regclass('androiddb_v0.androiddb_v0_one_connected_coin_session_per_agent') IS NULL
     OR position('WHERE (status = ''connected''::text)' IN pg_get_indexdef(
       to_regclass('androiddb_v0.androiddb_v0_one_connected_coin_session_per_agent')
     ))=0 THEN
    RAISE EXCEPTION 'SESSION055_SINGLE_ACTIVE_SESSION_INDEX_MISSING';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM androiddb_v0.agent_devices ad
    WHERE (
      coalesce(ad.stardesk_session_active,false)
      OR coalesce(ad.stardesk_session_state,'unknown')<>'idle'
    )
      AND NOT EXISTS (
        SELECT 1 FROM androiddb_v0.coin_rental_sessions rs
        WHERE rs.agent_device_id=ad.id AND rs.status='connected'
      )
      AND NOT EXISTS (
        SELECT 1 FROM androiddb_v0.agent_stop_commands c
        WHERE c.agent_device_id=ad.id AND c.status='pending'
      )
  ) THEN
    RAISE EXCEPTION 'SESSION055_NON_IDLE_AGENT_WITHOUT_PENDING_STOP';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM androiddb_v0.agent_devices ad
    WHERE ad.active_coin_session_id IS NOT NULL
      AND NOT EXISTS (
        SELECT 1
        FROM androiddb_v0.coin_rental_sessions rs
        WHERE rs.id=ad.active_coin_session_id
          AND rs.agent_device_id=ad.id
          AND rs.status='connected'
      )
      AND NOT EXISTS (
        SELECT 1 FROM androiddb_v0.agent_stop_commands c
        WHERE c.agent_device_id=ad.id AND c.status='pending'
      )
  ) THEN
    RAISE EXCEPTION 'SESSION055_STALE_ACTIVE_POINTER_WITHOUT_PENDING_STOP';
  END IF;
END;
$postflight$;

COMMIT;
