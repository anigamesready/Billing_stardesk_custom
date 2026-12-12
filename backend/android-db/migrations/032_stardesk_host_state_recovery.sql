-- StarDesk Custom 032: explicit host-session state + stale-state recovery.
-- Additive only. Does not import/share data with the legacy Ani Games Ready installation.
BEGIN;

ALTER TABLE androiddb_v0.agent_devices
  ADD COLUMN IF NOT EXISTS stardesk_session_state text NOT NULL DEFAULT 'unknown';

ALTER TABLE androiddb_v0.agent_devices
  DROP CONSTRAINT IF EXISTS androiddb_v0_agent_devices_stardesk_session_state_check;
ALTER TABLE androiddb_v0.agent_devices
  ADD CONSTRAINT androiddb_v0_agent_devices_stardesk_session_state_check
  CHECK (stardesk_session_state IN ('unknown','idle','active'));

-- A true boolean without a recent trustworthy UI transition is not proof of an active
-- StarDesk stream. Reclassify old sticky flags as UNKNOWN (locked, but not "DIPAKAI").
UPDATE androiddb_v0.agent_devices
SET stardesk_session_active=false,
    stardesk_session_state='unknown',
    last_stardesk_session_state_at=clock_timestamp(),
    updated_at=clock_timestamp()
WHERE stardesk_session_active IS TRUE;

UPDATE androiddb_v0.agent_devices
SET stardesk_session_state='unknown'
WHERE stardesk_session_state IS NULL
   OR stardesk_session_state NOT IN ('unknown','idle','active');

CREATE INDEX IF NOT EXISTS androiddb_v0_agent_devices_session_state_idx
  ON androiddb_v0.agent_devices(org_id,stardesk_session_state,status,last_heartbeat_at DESC);

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_request_session(
  p_session_token text,
  p_rental_pc_id uuid,
  p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
  sp androiddb_v0.stardesk_pairings%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  bal numeric(20,8);
BEGIN
  IF length(coalesce(p_idempotency_key,'')) NOT BETWEEN 8 AND 128 OR p_rental_pc_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_SESSION_REQUEST_INVALID';
  END IF;
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT * INTO r FROM androiddb_v0.rental_accounts WHERE id=c.rental_account_id FOR UPDATE;
  IF NOT FOUND OR r.status<>'active' THEN RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_ACTIVE'; END IF;

  SELECT * INTO s FROM androiddb_v0.coin_rental_sessions
    WHERE client_session_id=c.id AND idempotency_key=p_idempotency_key;
  IF FOUND THEN
    IF s.rental_pc_id<>p_rental_pc_id THEN RAISE EXCEPTION 'ANDROIDDB_V0_IDEMPOTENCY_CONFLICT'; END IF;
    IF s.status<>'requested' OR s.request_expires_at<=clock_timestamp() THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_COIN_SESSION_NO_LONGER_REQUESTABLE';
    END IF;
    SELECT * INTO sp FROM androiddb_v0.stardesk_pairings WHERE rental_pc_id=s.rental_pc_id;
    RETURN jsonb_build_object('ok',true,'idempotent',true,'session_id',s.id,
      'status',s.status,'rental_pc_id',s.rental_pc_id,'hourly_coin_units',s.hourly_coin_units,
      'stardesk_device_id',sp.stardesk_device_id,
      'verification_ciphertext',sp.verification_ciphertext,
      'verification_nonce',sp.verification_nonce,
      'verification_tag',sp.verification_tag,
      'invite_url_ciphertext',sp.invite_url_ciphertext,'invite_url_nonce',sp.invite_url_nonce,
      'invite_url_tag',sp.invite_url_tag,'coin_unit_scale',100,'server_time',clock_timestamp());
  END IF;

  UPDATE androiddb_v0.coin_rental_sessions SET status='failed',ended_at=clock_timestamp(),
    end_reason='request_timeout',updated_at=clock_timestamp()
  WHERE org_id=r.org_id AND status='requested'
    AND request_expires_at<=clock_timestamp();

  SELECT * INTO pc FROM androiddb_v0.rental_pcs
    WHERE id=p_rental_pc_id AND org_id=r.org_id AND enabled FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_PC_UNAVAILABLE'; END IF;

  SELECT * INTO d FROM androiddb_v0.agent_devices
    WHERE rental_pc_id=pc.id AND org_id=pc.org_id AND revoked_at IS NULL
      AND last_heartbeat_at>clock_timestamp()-interval '60 seconds'
      AND last_ui_monitor_at>clock_timestamp()-interval '45 seconds'
    FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_AGENT_OFFLINE'; END IF;
  IF d.stardesk_session_state='active' OR d.stardesk_session_active THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_ALREADY_ACTIVE';
  END IF;
  IF coalesce(d.stardesk_session_state,'unknown')<>'idle' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_SESSION_STATE_UNKNOWN';
  END IF;

  SELECT * INTO sp FROM androiddb_v0.stardesk_pairings
    WHERE rental_pc_id=pc.id AND org_id=pc.org_id AND status='captured'
      AND invite_url_ciphertext IS NOT NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_INVITE_NOT_READY'; END IF;
  IF pc.hourly_coin_units<=0 THEN RAISE EXCEPTION 'ANDROIDDB_V0_PC_COIN_RATE_INVALID'; END IF;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id) VALUES(r.id)
    ON CONFLICT(rental_account_id) DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets
    WHERE rental_account_id=r.id FOR UPDATE;
  bal:=private.androiddb_v0_expire_wallet(w.id);
  IF bal<=0 THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_BALANCE_EMPTY'; END IF;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    idempotency_key,hourly_coin_units,status
  ) VALUES(
    r.org_id,r.id,pc.id,d.id,c.id,p_idempotency_key,pc.hourly_coin_units,'requested'
  ) RETURNING * INTO s;

  RETURN jsonb_build_object('ok',true,'idempotent',false,'session_id',s.id,
    'status',s.status,'rental_pc_id',pc.id,'device_name',pc.display_name,
    'hourly_coin_units',pc.hourly_coin_units,'hourly_coins',pc.hourly_coin_units::numeric/100,
    'stardesk_device_id',sp.stardesk_device_id,
    'verification_ciphertext',sp.verification_ciphertext,
    'verification_nonce',sp.verification_nonce,
    'verification_tag',sp.verification_tag,
    'invite_url_ciphertext',sp.invite_url_ciphertext,'invite_url_nonce',sp.invite_url_nonce,
    'invite_url_tag',sp.invite_url_tag,'coin_unit_scale',100,'server_time',clock_timestamp());
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_stardesk_session_event(
  p_agent_token text,
  p_event_type text,
  p_event_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','extensions','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  charge jsonb;
  v_billing_until timestamptz;
  v_end_reason text;
  event_name text:=lower(btrim(coalesce(p_event_type,'')));
BEGIN
  IF event_name NOT IN ('connected','ended','monitor_lost') OR p_event_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_SESSION_EVENT_INVALID';
  END IF;
  SELECT * INTO d FROM androiddb_v0.agent_devices
    WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
      AND revoked_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED'; END IF;

  IF event_name='connected' THEN
    IF d.last_ui_monitor_at IS NULL OR
        d.last_ui_monitor_at<=clock_timestamp()-interval '45 seconds' THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_MONITOR_OFFLINE';
    END IF;
    UPDATE androiddb_v0.agent_devices SET
      stardesk_session_active=true,
      stardesk_session_state='active',
      last_stardesk_session_state_at=clock_timestamp(),
      updated_at=clock_timestamp()
    WHERE id=d.id;

    SELECT * INTO s FROM androiddb_v0.coin_rental_sessions
    WHERE rental_pc_id=d.rental_pc_id AND agent_device_id=d.id
      AND status='requested' AND request_expires_at>clock_timestamp()
    ORDER BY requested_at DESC LIMIT 1 FOR UPDATE;
    IF NOT FOUND THEN
      SELECT * INTO s FROM androiddb_v0.coin_rental_sessions
      WHERE rental_pc_id=d.rental_pc_id AND status='connected'
      ORDER BY connected_at DESC LIMIT 1;
      RETURN jsonb_build_object('ok',true,'ignored',true,'reason','NO_PENDING_REQUEST',
        'session_id',s.id,'status',s.status,'host_state','active');
    END IF;
    UPDATE androiddb_v0.coin_rental_sessions SET status='connected',
      connected_at=clock_timestamp(),last_billed_at=clock_timestamp(),updated_at=clock_timestamp()
    WHERE id=s.id RETURNING * INTO s;
    RETURN jsonb_build_object('ok',true,'session_id',s.id,'status','connected',
      'hourly_coin_units',s.hourly_coin_units,'started_at',s.connected_at,'host_state','active');
  END IF;

  IF event_name='ended' THEN
    UPDATE androiddb_v0.agent_devices SET
      stardesk_session_active=false,
      stardesk_session_state='idle',
      last_stardesk_session_state_at=clock_timestamp(),
      updated_at=clock_timestamp()
    WHERE id=d.id;
  ELSE
    -- A lost monitor is neither proof of ACTIVE nor proof of IDLE. Keep the PC
    -- unavailable for new reservations, but never leave a stale DIPAKAI flag.
    UPDATE androiddb_v0.agent_devices SET
      stardesk_session_active=false,
      stardesk_session_state='unknown',
      last_stardesk_session_state_at=clock_timestamp(),
      updated_at=clock_timestamp()
    WHERE id=d.id;
  END IF;

  SELECT * INTO s FROM androiddb_v0.coin_rental_sessions
  WHERE rental_pc_id=d.rental_pc_id AND agent_device_id=d.id
    AND status='connected'
  ORDER BY connected_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok',true,'idempotent',true,'status','no_active_session',
      'host_state',CASE WHEN event_name='ended' THEN 'idle' ELSE 'unknown' END);
  END IF;

  IF event_name='monitor_lost' OR d.last_ui_monitor_at IS NULL OR
      d.last_ui_monitor_at<=clock_timestamp()-interval '45 seconds' THEN
    v_billing_until:=least(clock_timestamp(),s.last_billed_at+interval '45 seconds');
    v_end_reason:='agent_heartbeat_timeout';
  ELSE
    v_billing_until:=clock_timestamp();
    v_end_reason:='stardesk_session_ended';
  END IF;

  charge:=private.androiddb_v0_coin_rental_charge(s.id,p_event_id,v_billing_until);
  UPDATE androiddb_v0.coin_rental_sessions SET
    status=CASE WHEN status='connected' THEN 'ended' ELSE status END,
    ended_at=coalesce(ended_at,v_billing_until),
    end_reason=coalesce(end_reason,v_end_reason),
    updated_at=clock_timestamp()
  WHERE id=s.id RETURNING * INTO s;
  RETURN jsonb_build_object('ok',true,'session_id',s.id,'status',s.status,
    'end_reason',s.end_reason,'settlement',charge,
    'host_state',CASE WHEN event_name='ended' THEN 'idle' ELSE 'unknown' END);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_stardesk_session_tick(
  p_agent_token text,
  p_event_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE d androiddb_v0.agent_devices%ROWTYPE; s androiddb_v0.coin_rental_sessions%ROWTYPE;
  charge jsonb;
BEGIN
  IF p_event_id IS NULL THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_EVENT_ID_REQUIRED'; END IF;
  SELECT * INTO d FROM androiddb_v0.agent_devices
    WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
      AND revoked_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED'; END IF;
  SELECT * INTO s FROM androiddb_v0.coin_rental_sessions
    WHERE rental_pc_id=d.rental_pc_id AND agent_device_id=d.id AND status='connected'
    ORDER BY connected_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok',true,'active',false,'status','no_active_session'); END IF;

  -- An open DB session is not proof that StarDesk is still controlled.
  -- If the UI monitor no longer confirms ACTIVE, stop billing and cap any unconfirmed tail.
  IF coalesce(d.stardesk_session_state,'unknown')<>'active' THEN
    charge:=private.androiddb_v0_coin_rental_charge(
      s.id,p_event_id,least(clock_timestamp(),s.last_billed_at+interval '45 seconds'));
    UPDATE androiddb_v0.coin_rental_sessions SET status='ended',
      ended_at=coalesce(ended_at,least(clock_timestamp(),s.last_billed_at+interval '45 seconds')),
      end_reason=coalesce(end_reason,'agent_state_unconfirmed'),
      updated_at=clock_timestamp()
    WHERE id=s.id AND status='connected' RETURNING * INTO s;
    UPDATE androiddb_v0.agent_devices SET
      stardesk_session_active=false,
      stardesk_session_state='unknown',
      last_stardesk_session_state_at=clock_timestamp(),
      updated_at=clock_timestamp()
    WHERE id=d.id;
    RETURN jsonb_build_object('ok',true,'active',false,'session_id',s.id,
      'status','ended','end_reason','agent_state_unconfirmed','host_state','unknown',
      'charged_coin_units',charge->'charged_coin_units',
      'balance',charge->'balance','billed_until',charge->'billed_until');
  END IF;

  -- Fail closed on a lost Agent heartbeat: cap unconfirmed billing at 45 seconds.
  IF clock_timestamp()-s.last_billed_at>interval '45 seconds' THEN
    charge:=private.androiddb_v0_coin_rental_charge(
      s.id,p_event_id,s.last_billed_at+interval '45 seconds');
    UPDATE androiddb_v0.coin_rental_sessions SET status='ended',
      ended_at=coalesce(ended_at,last_billed_at),end_reason=coalesce(end_reason,'agent_heartbeat_timeout'),
      updated_at=clock_timestamp()
    WHERE id=s.id AND status='connected' RETURNING * INTO s;
    UPDATE androiddb_v0.agent_devices SET
      stardesk_session_active=false,
      stardesk_session_state='unknown',
      last_stardesk_session_state_at=clock_timestamp(),
      updated_at=clock_timestamp()
    WHERE id=d.id;
    RETURN jsonb_build_object('ok',true,'active',false,'session_id',s.id,
      'status','ended','end_reason','agent_heartbeat_timeout','host_state','unknown',
      'charged_coin_units',charge->'charged_coin_units',
      'balance',charge->'balance','billed_until',charge->'billed_until');
  END IF;

  charge:=private.androiddb_v0_coin_rental_charge(s.id,p_event_id,clock_timestamp());
  RETURN jsonb_build_object('ok',true,'active',charge->>'status'='connected',
    'session_id',s.id,'status',charge->>'status',
    'coin_exhausted',coalesce((charge->>'coin_exhausted')::boolean,false),
    'charged_coin_units',charge->'charged_coin_units',
    'balance',charge->'balance','billed_until',charge->'billed_until',
    'host_state',coalesce(d.stardesk_session_state,'unknown'));
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_session_status(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE c androiddb_v0.client_sessions%ROWTYPE; s androiddb_v0.coin_rental_sessions%ROWTYPE;
  bal numeric(20,8); projected numeric(20,8); host_state text;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  INSERT INTO androiddb_v0.coin_wallets(rental_account_id) VALUES(c.rental_account_id)
    ON CONFLICT(rental_account_id) DO NOTHING;
  SELECT balance INTO bal FROM androiddb_v0.coin_wallets
    WHERE rental_account_id=c.rental_account_id;

  UPDATE androiddb_v0.coin_rental_sessions SET status='failed',
    ended_at=request_expires_at,end_reason='request_timeout',updated_at=clock_timestamp()
  WHERE rental_account_id=c.rental_account_id AND status='requested'
    AND request_expires_at<=clock_timestamp();

  SELECT * INTO s FROM androiddb_v0.coin_rental_sessions
    WHERE rental_account_id=c.rental_account_id AND status IN ('requested','connected')
    ORDER BY requested_at DESC LIMIT 1;
  SELECT coalesce(stardesk_session_state,'unknown') INTO host_state
    FROM androiddb_v0.agent_devices WHERE id=s.agent_device_id;
  host_state:=coalesce(host_state,'unknown');
  projected:=coalesce(s.debited_coin_units,0);
  IF s.status='connected' AND s.last_billed_at IS NOT NULL THEN
    projected:=projected+round(s.hourly_coin_units::numeric*
      greatest(0,extract(epoch FROM (clock_timestamp()-s.last_billed_at)))/3600,8);
  END IF;
  RETURN jsonb_build_object('ok',true,'session',CASE WHEN s.id IS NULL THEN NULL ELSE
    jsonb_build_object('id',s.id,'rental_pc_id',s.rental_pc_id,
      'status',CASE WHEN s.status='connected' AND host_state<>'active' THEN 'unconfirmed' ELSE s.status END,
      'host_state',host_state,
      'requested_at',s.requested_at,'connected_at',s.connected_at,'hourly_coin_units',s.hourly_coin_units,
      'hourly_coins',s.hourly_coin_units::numeric/100,'debited_coin_units',s.debited_coin_units,
      'estimated_debited_coin_units',projected,'estimated_debited_coins',projected/100,
      'end_reason',s.end_reason) END,
    'wallet_balance',bal,
    'estimated_wallet_balance',greatest(0,bal-(projected-coalesce(s.debited_coin_units,0))),
    'wallet_balance_coins',bal/100,
    'estimated_wallet_balance_coins',greatest(0,bal-(projected-coalesce(s.debited_coin_units,0)))/100,
    'coin_unit_scale',100,'server_time',clock_timestamp());
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_dashboard(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE c androiddb_v0.client_sessions%ROWTYPE; r androiddb_v0.rental_accounts%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE; bal numeric(20,8); hosts jsonb; active_row androiddb_v0.coin_rental_sessions%ROWTYPE;
  active_host_state text; unit_scale integer;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT * INTO r FROM androiddb_v0.rental_accounts WHERE id=c.rental_account_id;
  SELECT coin_scale INTO unit_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  INSERT INTO androiddb_v0.coin_wallets(rental_account_id) VALUES(r.id)
    ON CONFLICT(rental_account_id) DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets WHERE rental_account_id=r.id FOR UPDATE;
  bal:=private.androiddb_v0_expire_wallet(w.id);
  UPDATE androiddb_v0.coin_rental_sessions SET status='failed',
    ended_at=request_expires_at,end_reason='request_timeout',updated_at=clock_timestamp()
  WHERE org_id=r.org_id AND status='requested'
    AND request_expires_at<=clock_timestamp();

  SELECT * INTO active_row FROM androiddb_v0.coin_rental_sessions
    WHERE rental_account_id=r.id AND status IN ('requested','connected')
    ORDER BY requested_at DESC LIMIT 1;
  SELECT coalesce(stardesk_session_state,'unknown') INTO active_host_state
    FROM androiddb_v0.agent_devices WHERE id=active_row.agent_device_id;
  active_host_state:=coalesce(active_host_state,'unknown');

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'device_id',pc.id,'client_id',d.id,'device_name',pc.display_name,
    'online',coalesce(d.status='online' AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds',false),
    'host_agent_online',coalesce(d.status='online' AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds',false),
    'host_agent_ready',coalesce(d.status='online' AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds'
      AND d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds',false)
      AND coalesce(sp.status='captured' AND sp.invite_url_ciphertext IS NOT NULL,false),
    'session_state',coalesce(d.stardesk_session_state,'unknown'),
    'available',r.status='active' AND bal>0 AND active_row.id IS NULL AND pc.enabled
      AND d.revoked_at IS NULL
      AND coalesce(d.stardesk_session_state,'unknown')='idle'
      AND NOT coalesce(d.stardesk_session_active,false)
      AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds'
      AND d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds'
      AND sp.status='captured' AND sp.invite_url_ciphertext IS NOT NULL
      AND NOT EXISTS(SELECT 1 FROM androiddb_v0.coin_rental_sessions rs
        WHERE rs.rental_pc_id=pc.id AND rs.status IN ('requested','connected')),
    'remote_play_enabled',pc.enabled,'gpu_class',pc.gpu_class,
    'hourly_rupiah',pc.hourly_rupiah,
    'hourly_coin_units',pc.hourly_coin_units,
    'hourly_coins',pc.hourly_coin_units::numeric/100,
    'rate_configured',pc.hourly_coin_units>0,
    'stardesk_device_id',sp.stardesk_device_id,
    'stardesk_linked',coalesce(sp.status='captured' AND sp.invite_url_ciphertext IS NOT NULL,false),
    'active_session',coalesce(d.stardesk_session_state,'unknown')='active'
  ) ORDER BY pc.display_name),'[]'::jsonb) INTO hosts
  FROM androiddb_v0.rental_pcs pc
  LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id
  LEFT JOIN androiddb_v0.stardesk_pairings sp ON sp.rental_pc_id=pc.id AND sp.org_id=pc.org_id
  WHERE pc.org_id=r.org_id;

  RETURN jsonb_build_object(
    'ok',true,'rental_account',jsonb_build_object('id',r.id,'code',r.code,
      'client_label',r.client_label,'status',r.status),
    'wallet',jsonb_build_object('balance',bal),
    'can_start',r.status='active' AND bal>0 AND active_row.id IS NULL,
    'active_session',CASE WHEN active_row.id IS NULL THEN NULL ELSE
      jsonb_build_object('id',active_row.id,'rental_pc_id',active_row.rental_pc_id,
        'status',CASE WHEN active_row.status='connected' AND active_host_state<>'active'
          THEN 'unconfirmed' ELSE active_row.status END,
        'host_state',active_host_state,'connected_at',active_row.connected_at,
        'hourly_coins',active_row.hourly_coin_units::numeric/100,
        'debited_coins',active_row.debited_coin_units/100) END,
    'hosts',hosts,'coin_unit_scale',unit_scale,'server_time',clock_timestamp()
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_remote_request_session(text,uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_stardesk_session_event(text,text,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_stardesk_session_tick(text,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_remote_session_status(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_remote_dashboard(text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_request_session(text,uuid,text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_stardesk_session_event(text,text,uuid) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_stardesk_session_tick(text,uuid) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_session_status(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_dashboard(text) TO stardesk_v0_runtime;

COMMIT;
