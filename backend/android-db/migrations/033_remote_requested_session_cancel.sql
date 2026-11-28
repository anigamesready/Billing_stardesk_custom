-- StarDesk Custom 033: safe client-abandon recovery for unconnected remote reservations.
-- A requested session is never "DIPAKAI" and may be cancelled only by its own rental account.
-- Agent ACTIVE events and client cancellation serialize on the agent row to avoid racing a connect.

BEGIN;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_cancel_requested_session(
  p_session_token text,
  p_session_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
BEGIN
  IF p_session_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_SESSION_ID_REQUIRED';
  END IF;

  c:=private.androiddb_v0_get_client(p_session_token);

  -- Resolve ownership first, without locking in the opposite order to the Agent event path.
  SELECT * INTO s
  FROM androiddb_v0.coin_rental_sessions
  WHERE id=p_session_id AND rental_account_id=c.rental_account_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status','not_found');
  END IF;

  -- Agent connected/ended events lock the agent row before the session row.
  -- Use the same order so a late CONNECTED event cannot be silently cancelled.
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE id=s.agent_device_id AND revoked_at IS NULL
  FOR UPDATE;

  SELECT * INTO s
  FROM androiddb_v0.coin_rental_sessions
  WHERE id=p_session_id AND rental_account_id=c.rental_account_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status','not_found');
  END IF;

  IF s.status='connected' THEN
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status','connected',
      'host_state',coalesce(d.stardesk_session_state,'unknown'));
  END IF;

  IF s.status<>'requested' THEN
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status',s.status);
  END IF;

  -- Cancellation is safe only after a live Agent explicitly proves StarDesk is IDLE.
  -- UNKNOWN/offline is never treated as free: it may hide a still-running remote session.
  IF d.id IS NULL OR d.status<>'online'
     OR d.last_heartbeat_at IS NULL
     OR d.last_heartbeat_at<=clock_timestamp()-interval '60 seconds'
     OR d.last_ui_monitor_at IS NULL
     OR d.last_ui_monitor_at<=clock_timestamp()-interval '45 seconds'
     OR coalesce(d.stardesk_session_state,'unknown')<>'idle'
     OR coalesce(d.stardesk_session_active,false) THEN
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status','requested',
      'host_state',coalesce(d.stardesk_session_state,'unknown'),
      'reason',CASE
        WHEN d.id IS NULL OR d.status<>'online'
          OR d.last_heartbeat_at IS NULL
          OR d.last_heartbeat_at<=clock_timestamp()-interval '60 seconds'
          THEN 'HOST_AGENT_OFFLINE'
        WHEN d.last_ui_monitor_at IS NULL
          OR d.last_ui_monitor_at<=clock_timestamp()-interval '45 seconds'
          THEN 'HOST_MONITOR_STALE'
        WHEN coalesce(d.stardesk_session_state,'unknown')='active'
          OR coalesce(d.stardesk_session_active,false)
          THEN 'HOST_CONNECTING'
        ELSE 'HOST_STATE_UNKNOWN'
      END);
  END IF;

  UPDATE androiddb_v0.coin_rental_sessions
  SET status='cancelled',
      ended_at=clock_timestamp(),
      end_reason='client_returned_before_stardesk_connected',
      updated_at=clock_timestamp()
  WHERE id=s.id AND status='requested'
  RETURNING * INTO s;

  RETURN jsonb_build_object('ok',true,'cancelled',true,'status',s.status,
    'session_id',s.id,'end_reason',s.end_reason);
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_remote_cancel_requested_session(text,uuid)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_cancel_requested_session(text,uuid)
  TO stardesk_v0_runtime;

COMMIT;
