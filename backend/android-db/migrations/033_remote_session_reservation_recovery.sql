-- StarDesk Custom 033: release abandoned PLAY reservations and explain host readiness.
-- Additive only. Keeps the StarDesk Custom Android DB isolated from the legacy billing DB.
BEGIN;

-- A PLAY reservation is only a short-lived hand-off, not proof that StarDesk connected.
-- Reduce abandoned-request blocking from five minutes to 90 seconds.
ALTER TABLE androiddb_v0.coin_rental_sessions
  ALTER COLUMN request_expires_at SET DEFAULT (clock_timestamp() + interval '90 seconds');

UPDATE androiddb_v0.coin_rental_sessions
SET status='failed',
    ended_at=coalesce(ended_at,request_expires_at),
    end_reason=coalesce(end_reason,'request_timeout'),
    updated_at=clock_timestamp()
WHERE status='requested'
  AND requested_at<=clock_timestamp()-interval '90 seconds';

UPDATE androiddb_v0.coin_rental_sessions
SET request_expires_at=least(request_expires_at,clock_timestamp()+interval '90 seconds'),
    updated_at=clock_timestamp()
WHERE status='requested';

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_cancel_session(
  p_session_token text,
  p_session_id uuid,
  p_reason text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
  safe_reason text;
BEGIN
  IF p_session_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_SESSION_ID_REQUIRED';
  END IF;

  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT * INTO s
  FROM androiddb_v0.coin_rental_sessions
  WHERE id=p_session_id
    AND rental_account_id=c.rental_account_id
    AND client_session_id=c.id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status','not_found');
  END IF;

  -- Follow the same lock order as the Agent event handler (device, then session).
  -- This prevents a client cancellation from racing a confirmed StarDesk CONNECTED event.
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE id=s.agent_device_id
  FOR UPDATE;

  SELECT * INTO s
  FROM androiddb_v0.coin_rental_sessions
  WHERE id=p_session_id
    AND rental_account_id=c.rental_account_id
    AND client_session_id=c.id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status','not_found');
  END IF;

  IF s.status='connected' THEN
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status','connected',
      'host_state',coalesce(d.stardesk_session_state,'unknown'));
  END IF;

  IF s.status<>'requested' THEN
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status',s.status,
      'host_state',coalesce(d.stardesk_session_state,'unknown'));
  END IF;

  -- Positive Agent evidence wins over a client returning to the Remote dashboard.
  IF coalesce(d.stardesk_session_state,'unknown')='active'
      OR coalesce(d.stardesk_session_active,false) THEN
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status','requested',
      'host_state','active','reason','HOST_ACTIVE_AWAITING_AGENT_EVENT');
  END IF;

  IF s.request_expires_at<=clock_timestamp() THEN
    UPDATE androiddb_v0.coin_rental_sessions
    SET status='failed',ended_at=coalesce(ended_at,request_expires_at),
        end_reason=coalesce(end_reason,'request_timeout'),updated_at=clock_timestamp()
    WHERE id=s.id
    RETURNING * INTO s;
    RETURN jsonb_build_object('ok',true,'cancelled',false,'status',s.status,
      'host_state',coalesce(d.stardesk_session_state,'unknown'));
  END IF;

  safe_reason:=CASE
    WHEN lower(coalesce(p_reason,''))='client_cancelled' THEN 'client_cancelled'
    ELSE 'client_returned_without_connect'
  END;

  UPDATE androiddb_v0.coin_rental_sessions
  SET status='cancelled',ended_at=clock_timestamp(),
      end_reason=safe_reason,updated_at=clock_timestamp()
  WHERE id=s.id
  RETURNING * INTO s;

  RETURN jsonb_build_object('ok',true,'cancelled',true,'status',s.status,
    'session_id',s.id,'rental_pc_id',s.rental_pc_id,
    'host_state',coalesce(d.stardesk_session_state,'unknown'),
    'end_reason',s.end_reason,'server_time',clock_timestamp());
END;
$function$;

-- Readiness diagnostics mirror the exact predicates used by remote_dashboard.
-- "Agent ONLINE" and "StarDesk UI monitor READY" are deliberately separate signals.
CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_host_readiness(
  p_session_token text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  active_row androiddb_v0.coin_rental_sessions%ROWTYPE;
  hosts jsonb;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT * INTO r
  FROM androiddb_v0.rental_accounts
  WHERE id=c.rental_account_id;

  SELECT * INTO active_row
  FROM androiddb_v0.coin_rental_sessions
  WHERE rental_account_id=r.id
    AND status IN ('requested','connected')
  ORDER BY requested_at DESC
  LIMIT 1;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'device_id',pc.id,
    'device_name',pc.display_name,
    'pc_enabled',pc.enabled,
    'agent_paired',d.id IS NOT NULL AND d.revoked_at IS NULL,
    'agent_revoked',d.revoked_at IS NOT NULL,
    'host_agent_online',coalesce(d.status='online'
      AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds',false),
    'host_monitor_online',coalesce(d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds',false),
    'host_state_fresh',coalesce(d.last_stardesk_session_state_at>clock_timestamp()-interval '45 seconds',false),
    'session_state',coalesce(d.stardesk_session_state,'unknown'),
    'stardesk_session_active',coalesce(d.stardesk_session_active,false),
    'stardesk_linked',coalesce(sp.status='captured'
      AND sp.invite_url_ciphertext IS NOT NULL,false),
    'rate_configured',pc.hourly_coin_units>0,
    'pending_session_status',(
      SELECT rs.status
      FROM androiddb_v0.coin_rental_sessions rs
      WHERE rs.rental_pc_id=pc.id
        AND rs.rental_account_id=r.id
        AND rs.status='requested'
      ORDER BY rs.requested_at DESC
      LIMIT 1
    ),
    'active_coin_session',EXISTS(
      SELECT 1
      FROM androiddb_v0.coin_rental_sessions rs
      WHERE rs.rental_pc_id=pc.id
        AND rs.status='connected'
    ),
    'account_reservation_status',active_row.status,
    'account_reservation_pc_id',active_row.rental_pc_id,
    'availability_reason',CASE
      WHEN NOT coalesce(pc.enabled,false) THEN 'PC_DISABLED'
      WHEN d.id IS NULL THEN 'AGENT_NOT_PAIRED'
      WHEN d.revoked_at IS NOT NULL THEN 'AGENT_REVOKED'
      WHEN NOT coalesce(d.status='online'
        AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds',false)
        THEN 'AGENT_OFFLINE'
      WHEN NOT coalesce(d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds',false)
        THEN 'AGENT_MONITOR_OFFLINE'
      WHEN NOT coalesce(d.last_stardesk_session_state_at>clock_timestamp()-interval '45 seconds',false)
        THEN 'SESSION_STATE_STALE'
      WHEN coalesce(d.stardesk_session_state,'unknown')='active'
        OR coalesce(d.stardesk_session_active,false) THEN 'SESSION_ACTIVE'
      WHEN coalesce(d.stardesk_session_state,'unknown')<>'idle' THEN 'SESSION_STATE_UNKNOWN'
      WHEN sp.status IS DISTINCT FROM 'captured' THEN 'STARDESK_PAIRING_NOT_CAPTURED'
      WHEN sp.invite_url_ciphertext IS NULL THEN 'STARDESK_INVITE_NOT_CAPTURED'
      WHEN pc.hourly_coin_units<=0 THEN 'TARIFF_NOT_CONFIGURED'
      WHEN active_row.id IS NOT NULL AND active_row.status='requested'
        AND active_row.rental_pc_id=pc.id THEN 'RESERVATION_PENDING'
      WHEN active_row.id IS NOT NULL AND active_row.status='requested'
        THEN 'OTHER_PC_RESERVATION_PENDING'
      WHEN active_row.id IS NOT NULL AND active_row.status='connected'
        THEN 'ACCOUNT_SESSION_ACTIVE'
      ELSE 'READY'
    END
  ) ORDER BY pc.display_name),'[]'::jsonb)
  INTO hosts
  FROM androiddb_v0.rental_pcs pc
  LEFT JOIN androiddb_v0.agent_devices d
    ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id
  LEFT JOIN androiddb_v0.stardesk_pairings sp
    ON sp.rental_pc_id=pc.id AND sp.org_id=pc.org_id
  WHERE pc.org_id=r.org_id;

  RETURN jsonb_build_object(
    'ok',true,
    'hosts',hosts,
    'account_reservation',CASE WHEN active_row.id IS NULL THEN NULL ELSE
      jsonb_build_object('session_id',active_row.id,'status',active_row.status,
        'rental_pc_id',active_row.rental_pc_id,
        'requested_at',active_row.requested_at,
        'request_expires_at',active_row.request_expires_at)
    END,
    'server_time',clock_timestamp()
  );
END;
$function$;


DO $rename_event$
BEGIN
 IF to_regprocedure('api.androiddb_v0_agent_stardesk_session_event_v032(text,text,uuid)') IS NULL THEN
  ALTER FUNCTION api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)
   RENAME TO androiddb_v0_agent_stardesk_session_event_v032;
 END IF;
END;
$rename_event$;

REVOKE ALL ON FUNCTION api.androiddb_v0_agent_stardesk_session_event_v032(text,text,uuid)
 FROM PUBLIC, stardesk_v0_runtime;

-- Preserve the tested 032 implementations; these wrappers add a 45-second UI-state lease.
DO $rename$
BEGIN
 IF to_regprocedure('api.androiddb_v0_remote_request_session_v032(text,uuid,text)') IS NULL THEN
  ALTER FUNCTION api.androiddb_v0_remote_request_session(text,uuid,text)
   RENAME TO androiddb_v0_remote_request_session_v032;
 END IF;
 IF to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick_v032(text,uuid)') IS NULL THEN
  ALTER FUNCTION api.androiddb_v0_agent_stardesk_session_tick(text,uuid)
   RENAME TO androiddb_v0_agent_stardesk_session_tick_v032;
 END IF;
END;
$rename$;

REVOKE ALL ON FUNCTION api.androiddb_v0_remote_request_session_v032(text,uuid,text)
 FROM PUBLIC, stardesk_v0_runtime;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_stardesk_session_tick_v032(text,uuid)
 FROM PUBLIC, stardesk_v0_runtime;


CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_stardesk_session_event(
 p_agent_token text,p_event_type text,p_event_id uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE d androiddb_v0.agent_devices%ROWTYPE;
 event_name text:=lower(btrim(coalesce(p_event_type,'')));
BEGIN
 IF p_event_id IS NULL OR event_name NOT IN ('connected','ended','monitor_lost','state_active','state_idle') THEN
  RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_SESSION_EVENT_INVALID';
 END IF;
 IF event_name IN ('state_active','state_idle') THEN
  SELECT * INTO d FROM androiddb_v0.agent_devices
   WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED'; END IF;
  IF event_name='state_active' AND
     (d.last_ui_monitor_at IS NULL OR d.last_ui_monitor_at<=clock_timestamp()-interval '45 seconds') THEN
   RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_MONITOR_OFFLINE';
  END IF;
  UPDATE androiddb_v0.agent_devices SET
   stardesk_session_active=(event_name='state_active'),
   stardesk_session_state=CASE WHEN event_name='state_active' THEN 'active' ELSE 'idle' END,
   last_stardesk_session_state_at=clock_timestamp(),updated_at=clock_timestamp()
  WHERE id=d.id;
  -- A state heartbeat must never reset coin_rental_sessions.last_billed_at.
  RETURN jsonb_build_object('ok',true,'idempotent',true,'status','state_heartbeat',
   'host_state',CASE WHEN event_name='state_active' THEN 'active' ELSE 'idle' END);
 END IF;
 RETURN api.androiddb_v0_agent_stardesk_session_event_v032(p_agent_token,event_name,p_event_id);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_request_session(
 p_session_token text,p_rental_pc_id uuid,p_idempotency_key text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE c androiddb_v0.client_sessions%ROWTYPE;
 r androiddb_v0.rental_accounts%ROWTYPE; d androiddb_v0.agent_devices%ROWTYPE;
BEGIN
 c:=private.androiddb_v0_get_client(p_session_token);
 -- Keep the original account -> device lock ordering.
 SELECT * INTO r FROM androiddb_v0.rental_accounts WHERE id=c.rental_account_id FOR UPDATE;
 IF NOT FOUND OR r.status<>'active' THEN RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_ACTIVE'; END IF;
 SELECT * INTO d FROM androiddb_v0.agent_devices
  WHERE rental_pc_id=p_rental_pc_id AND org_id=r.org_id AND revoked_at IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_AGENT_OFFLINE'; END IF;
 IF d.last_stardesk_session_state_at IS NULL
  OR d.last_stardesk_session_state_at<=clock_timestamp()-interval '45 seconds' THEN
  RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_SESSION_STATE_STALE';
 END IF;
 IF d.stardesk_session_state='active' OR d.stardesk_session_active THEN
  RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_ALREADY_ACTIVE';
 END IF;
 IF coalesce(d.stardesk_session_state,'unknown')<>'idle' THEN
  RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_SESSION_STATE_UNKNOWN';
 END IF;
 RETURN api.androiddb_v0_remote_request_session_v032(p_session_token,p_rental_pc_id,p_idempotency_key);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_stardesk_session_tick(
 p_agent_token text,p_event_id uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE d androiddb_v0.agent_devices%ROWTYPE;
BEGIN
 SELECT * INTO d FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
   AND revoked_at IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED'; END IF;
 -- Agent transport being online is not proof that the StarDesk UI is still ACTIVE.
 IF d.last_stardesk_session_state_at IS NULL
  OR d.last_stardesk_session_state_at<=clock_timestamp()-interval '45 seconds' THEN
  UPDATE androiddb_v0.agent_devices SET stardesk_session_active=false,
   stardesk_session_state='unknown',last_stardesk_session_state_at=clock_timestamp(),
   updated_at=clock_timestamp() WHERE id=d.id;
 END IF;
 RETURN api.androiddb_v0_agent_stardesk_session_tick_v032(p_agent_token,p_event_id);
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_remote_cancel_session(text,uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_remote_host_readiness(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_stardesk_session_event(text,text,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_remote_request_session(text,uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_stardesk_session_tick(text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_cancel_session(text,uuid,text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_host_readiness(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_stardesk_session_event(text,text,uuid) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_request_session(text,uuid,text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_stardesk_session_tick(text,uuid) TO stardesk_v0_runtime;

COMMIT;
