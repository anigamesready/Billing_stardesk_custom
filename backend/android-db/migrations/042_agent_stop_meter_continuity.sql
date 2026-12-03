-- StarDesk Custom 042: preserve Coin billing across UI/monitor UNKNOWN.
-- Meter settlement now waits for the actual Agent-confirmed host disconnect, not UI/monitor freshness.
BEGIN;

DO $agent_monitor_lost_continuity$
DECLARE
  v_oid oid;
  v_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
BEGIN
  v_oid := to_regprocedure(
    'api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)'
  );
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_SESSION_EVENT_V2_MISSING';
  END IF;

  v_definition := pg_get_functiondef(v_oid);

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

  IF position(v_new IN v_definition) > 0 THEN
    NULL; -- Idempotent rerun.
  ELSE
    v_rewritten := replace(v_definition, v_old, v_new);
    IF v_rewritten = v_definition
       OR position(v_new IN v_rewritten) = 0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_MONITOR_LOST_CONTINUITY_MARKER_MISSING';
    END IF;
    EXECUTE v_rewritten;
  END IF;
END;
$agent_monitor_lost_continuity$;


-- The 032 tick routine used to end a live Coin session whenever the Tray
-- marked host_state UNKNOWN, and also capped the meter at last_billed_at+45s.
-- Both are unsafe: a UI/read/monitor failure is not evidence of disconnect.
-- Keep billing CONNECTED until api.androiddb_v0_agent_confirm_stop receives
-- positive Agent confirmation of the actual StarDesk host state.
DO $agent_coin_tick_continuity$
DECLARE
  v_oid oid;
  v_definition text;
  v_rewritten text;
  v_old_host text := $old$IF coalesce(d.stardesk_session_state,'unknown')<>'active' THEN$old$;
  v_new_host text := $new$IF FALSE THEN$new$;
  v_old_timeout text := $old$IF clock_timestamp()-s.last_billed_at>interval '45 seconds' THEN$old$;
  v_new_timeout text := $new$IF FALSE THEN$new$;
BEGIN
  v_oid := to_regprocedure(
    'api.androiddb_v0_agent_stardesk_session_tick(text,uuid)'
  );
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_SESSION_TICK_FUNCTION_MISSING';
  END IF;

  v_definition := pg_get_functiondef(v_oid);

  IF position(v_new_host IN v_definition)>0
     AND position(v_new_timeout IN v_definition)>0 THEN
    NULL; -- Idempotent rerun.
  ELSE
    v_rewritten := replace(v_definition,v_old_host,v_new_host);
    v_rewritten := replace(v_rewritten,v_old_timeout,v_new_timeout);

    IF v_rewritten=v_definition
       OR position(v_new_host IN v_rewritten)=0
       OR position(v_new_timeout IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_COIN_METER_CONTINUITY_MARKER_MISSING';
    END IF;

    EXECUTE v_rewritten;
  END IF;
END;
$agent_coin_tick_continuity$;

UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_042_agent_stop_meter_continuity',
    source_ref='AGENT_STOP_METER_CONTINUITY_042'
WHERE singleton
  AND runtime_role='stardesk_v0_runtime'
  AND api_login_role='stardesk_v0_login';

COMMIT;
