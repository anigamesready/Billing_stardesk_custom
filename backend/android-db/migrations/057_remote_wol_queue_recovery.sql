-- StarDesk Custom 057: Remote WoL request recovery and bounded shared-relay queue.
-- Additive function-only repair. Preserve DB056 binding, Coin ledger, login,
-- rental session guard, Agent/Relay identities, secrets, and schema metadata.
BEGIN;

SET LOCAL lock_timeout = '8s';
SET LOCAL statement_timeout = '2min';

DO $remote_wol_057_preflight$
DECLARE
  v_schema text;
  v_source text;
BEGIN
  SELECT schema_version,source_ref INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_schema IS DISTINCT FROM 'androiddb_v0_048_agent_pulse_request_batch'
     OR v_source IS DISTINCT FROM 'WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_REQUIRES_DB056 (schema %, source %)',v_schema,v_source;
  END IF;

  IF to_regclass('androiddb_v0.remote_wol_power_requests') IS NULL
     OR to_regclass('androiddb_v0.remote_wol_power_audit_events') IS NULL
     OR to_regclass('androiddb_v0.wol_relay_commands') IS NULL
     OR to_regclass('androiddb_v0.wol_relays') IS NULL
     OR to_regclass('androiddb_v0.rental_pcs') IS NULL
     OR to_regclass('androiddb_v0.agent_devices') IS NULL
     OR to_regclass('androiddb_v0.stardesk_pairings') IS NULL
     OR to_regprocedure('private.androiddb_v0_get_client(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_wol_relay_poll(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_REQUIRED_OBJECT_MISSING';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_index i
    JOIN pg_class x ON x.oid=i.indexrelid
    JOIN pg_namespace n ON n.oid=x.relnamespace
    WHERE n.nspname='androiddb_v0'
      AND x.relname='androiddb_v0_remote_wol_one_active_pc_idx'
      AND i.indisunique
      AND i.indisvalid
  ) THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_PC_ACTIVE_GUARD_MISSING';
  END IF;
END;
$remote_wol_057_preflight$;

-- Reconcile the durable Remote request from the authoritative Relay command.
-- Terminal states release the existing partial unique index for that PC.
CREATE OR REPLACE FUNCTION private.androiddb_v0_remote_wol_sync_request(
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
-- REMOTE_WOL_QUEUE_057
DECLARE
  q androiddb_v0.remote_wol_power_requests%ROWTYPE;
  cmd androiddb_v0.wol_relay_commands%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
  sp androiddb_v0.stardesk_pairings%ROWTYPE;
  v_next_status text;
  v_reason text;
  v_previous_status text;
BEGIN
  SELECT * INTO q
  FROM androiddb_v0.remote_wol_power_requests
  WHERE id=p_request_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  SELECT * INTO cmd
  FROM androiddb_v0.wol_relay_commands
  WHERE id=q.wol_command_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_COMMAND_NOT_FOUND';
  END IF;

  v_previous_status:=q.status;
  v_next_status:=q.status;
  v_reason:=q.failure_reason;

  IF q.status IN ('queued','delivered','packet_sent','waiting_for_pc') THEN
    IF cmd.status='failed' THEN
      v_next_status:='failed';
      v_reason:=coalesce(cmd.result->>'message','RELAY_PACKET_SEND_FAILED');
    ELSIF cmd.status='expired'
       OR (cmd.status IN ('queued','delivered') AND cmd.expires_at<=clock_timestamp()) THEN
      v_next_status:='expired';
      v_reason:='WOL_COMMAND_EXPIRED';
    ELSIF cmd.status='packet_sent' THEN
      SELECT * INTO d
      FROM androiddb_v0.agent_devices
      WHERE rental_pc_id=q.rental_pc_id
        AND org_id=q.org_id
        AND revoked_at IS NULL
      ORDER BY last_heartbeat_at DESC NULLS LAST,id DESC
      LIMIT 1;

      SELECT * INTO sp
      FROM androiddb_v0.stardesk_pairings
      WHERE rental_pc_id=q.rental_pc_id
        AND org_id=q.org_id
        AND status='captured'
        AND invite_url_ciphertext IS NOT NULL
      LIMIT 1;

      IF d.id IS NOT NULL
         AND d.last_heartbeat_at>coalesce(cmd.packet_sent_at,q.requested_at)
         AND d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds'
         AND sp.rental_pc_id IS NOT NULL
         AND d.stardesk_session_state='idle'
         AND NOT coalesce(d.stardesk_session_active,false) THEN
        v_next_status:='pc_ready';
        v_reason:=NULL;
      ELSIF cmd.packet_sent_at IS NOT NULL
         AND cmd.packet_sent_at<=clock_timestamp()-interval '120 seconds' THEN
        v_next_status:='sent_not_confirmed';
        v_reason:='PACKET_SENT_BUT_AGENT_NOT_READY';
      ELSE
        v_next_status:='waiting_for_pc';
        v_reason:=NULL;
      END IF;
    ELSIF cmd.status='delivered' THEN
      v_next_status:='delivered';
    ELSE
      v_next_status:='queued';
    END IF;
  END IF;

  UPDATE androiddb_v0.remote_wol_power_requests
  SET status=v_next_status,
      failure_reason=v_reason,
      packet_sent_at=cmd.packet_sent_at,
      completed_at=CASE
        WHEN v_next_status IN ('pc_ready','failed','expired','sent_not_confirmed')
          THEN coalesce(completed_at,clock_timestamp())
        ELSE completed_at
      END,
      updated_at=clock_timestamp()
  WHERE id=q.id
  RETURNING * INTO q;

  IF q.status IS DISTINCT FROM v_previous_status THEN
    INSERT INTO androiddb_v0.remote_wol_power_audit_events(
      org_id,request_id,rental_account_id,client_session_id,rental_pc_id,relay_id,
      event_name,status,payload
    ) VALUES (
      q.org_id,q.id,q.rental_account_id,q.client_session_id,q.rental_pc_id,q.relay_id,
      'status_changed',q.status,
      jsonb_build_object(
        'relay_ack',cmd.status,
        'command_id',cmd.id,
        'failure_reason',q.failure_reason,
        'source','REMOTE_WOL_QUEUE_057'
      )
    );
  END IF;

  RETURN jsonb_build_object(
    'request_id',q.id,
    'rental_pc_id',q.rental_pc_id,
    'relay_id',q.relay_id,
    'status',q.status,
    'failure_reason',q.failure_reason,
    'expires_at',q.expires_at,
    'packet_sent_at',q.packet_sent_at
  );
END;
$function$;

REVOKE ALL ON FUNCTION private.androiddb_v0_remote_wol_sync_request(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.androiddb_v0_remote_wol_sync_request(uuid) TO stardesk_v0_owner;

-- One active request per PC remains enforced by the 052 partial unique index.
-- A repeated tap or uncertain HTTP response reuses the existing request row.
CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_wol_power_on(
  p_session_token text,p_rental_pc_id uuid,p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','extensions','pg_catalog'
AS $function$
-- REMOTE_WOL_QUEUE_057
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
  relay androiddb_v0.wol_relays%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  existing androiddb_v0.remote_wol_power_requests%ROWTYPE;
  request_row androiddb_v0.remote_wol_power_requests%ROWTYPE;
  command_id uuid;
  balance numeric(28,8);
  v_coin_scale integer;
  v_active_status jsonb;
  v_queue_depth integer;
  v_queue_limit constant integer:=32;
  v_queue_position integer;
  v_command_expiry timestamptz:=clock_timestamp()+interval '30 minutes';
BEGIN
  IF p_rental_pc_id IS NULL OR length(coalesce(p_idempotency_key,'')) NOT BETWEEN 8 AND 128 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_REQUEST_INVALID';
  END IF;

  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT * INTO r
  FROM androiddb_v0.rental_accounts
  WHERE id=c.rental_account_id
  FOR UPDATE;

  IF NOT FOUND OR r.status<>'active' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_ACCOUNT_DISABLED';
  END IF;

  -- Exact idempotency key wins first, including after a terminal result.
  SELECT * INTO existing
  FROM androiddb_v0.remote_wol_power_requests
  WHERE client_session_id=c.id
    AND idempotency_key=p_idempotency_key
  FOR UPDATE;

  IF FOUND THEN
    IF existing.rental_pc_id<>p_rental_pc_id THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_IDEMPOTENCY_CONFLICT';
    END IF;
    v_active_status:=private.androiddb_v0_remote_wol_sync_request(existing.id);
    SELECT * INTO existing
    FROM androiddb_v0.remote_wol_power_requests
    WHERE id=existing.id;

    RETURN jsonb_build_object(
      'ok',true,'idempotent',true,'reused_pending',existing.status IN
        ('queued','delivered','packet_sent','waiting_for_pc'),
      'request_id',existing.id,'status',existing.status,
      'rental_pc_id',existing.rental_pc_id,'relay_id',existing.relay_id,
      'expires_at',existing.expires_at,'failure_reason',existing.failure_reason,
      'coin_debited',0,'balance_snapshot',existing.balance_snapshot
    );
  END IF;

  -- Lock the PC before checking active requests. This serializes competing
  -- accounts and prevents a raw 23505 from the one-active-PC unique index.
  SELECT * INTO pc
  FROM androiddb_v0.rental_pcs
  WHERE id=p_rental_pc_id
    AND org_id=r.org_id
    AND enabled IS TRUE
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_NOT_AVAILABLE';
  END IF;

  -- Recover an active request for this PC even if the client session or
  -- idempotency key changed after an app restart, timeout, or re-login.
  SELECT * INTO existing
  FROM androiddb_v0.remote_wol_power_requests
  WHERE rental_pc_id=pc.id
    AND status IN ('queued','delivered','packet_sent','waiting_for_pc')
  ORDER BY created_at DESC,id DESC
  LIMIT 1
  FOR UPDATE;

  IF FOUND THEN
    v_active_status:=private.androiddb_v0_remote_wol_sync_request(existing.id);
    SELECT * INTO existing
    FROM androiddb_v0.remote_wol_power_requests
    WHERE id=existing.id;

    IF existing.status IN ('queued','delivered','packet_sent','waiting_for_pc') THEN
      IF existing.rental_account_id<>r.id THEN
        RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_POWER_ON_PENDING';
      END IF;

      RETURN jsonb_build_object(
        'ok',true,'idempotent',true,'reused_pending',true,
        'request_id',existing.id,'status',existing.status,
        'rental_pc_id',existing.rental_pc_id,'relay_id',existing.relay_id,
        'expires_at',existing.expires_at,'failure_reason',existing.failure_reason,
        'coin_debited',0,'balance_snapshot',existing.balance_snapshot
      );
    END IF;
  END IF;

  -- Do not let a Remote request duplicate an Admin/Owner command already
  -- waiting for this same PC. The PC row lock serializes both enqueue paths.
  IF EXISTS (
    SELECT 1 FROM androiddb_v0.wol_relay_commands
    WHERE rental_pc_id=pc.id
      AND status IN ('queued','delivered')
      AND expires_at>clock_timestamp()
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_POWER_ON_PENDING';
  END IF;

  -- A rental account may warm one target PC at a time. Other accounts can
  -- independently enqueue their own PCs onto the same shared Relay.
  SELECT * INTO existing
  FROM androiddb_v0.remote_wol_power_requests
  WHERE rental_account_id=r.id
    AND rental_pc_id<>pc.id
    AND status IN ('queued','delivered','packet_sent','waiting_for_pc')
  ORDER BY created_at DESC,id DESC
  LIMIT 1
  FOR UPDATE;

  IF FOUND THEN
    v_active_status:=private.androiddb_v0_remote_wol_sync_request(existing.id);
    SELECT * INTO existing
    FROM androiddb_v0.remote_wol_power_requests
    WHERE id=existing.id;
    IF existing.status IN ('queued','delivered','packet_sent','waiting_for_pc') THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_ACCOUNT_POWER_ON_PENDING';
    END IF;
  END IF;

  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE rental_pc_id=pc.id
    AND org_id=pc.org_id
    AND revoked_at IS NULL
  ORDER BY last_heartbeat_at DESC NULLS LAST,id DESC
  LIMIT 1
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_NOT_PAIRED';
  END IF;

  IF d.last_heartbeat_at>clock_timestamp()-interval '60 seconds' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_NOT_OFFLINE';
  END IF;

  IF coalesce(d.stardesk_session_active,false)
     OR EXISTS (
       SELECT 1 FROM androiddb_v0.coin_rental_sessions s
       WHERE s.rental_pc_id=pc.id AND s.status IN ('requested','connected')
     )
     OR EXISTS (
       SELECT 1 FROM androiddb_v0.coin_rental_sessions s
       WHERE s.rental_account_id=r.id AND s.status IN ('requested','connected')
     ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_SESSION_BUSY';
  END IF;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
  VALUES(r.id)
  ON CONFLICT(rental_account_id) DO NOTHING;

  SELECT * INTO w
  FROM androiddb_v0.coin_wallets
  WHERE rental_account_id=r.id
  FOR UPDATE;

  balance:=private.androiddb_v0_expire_wallet(w.id);
  SELECT coin_scale INTO v_coin_scale
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE;

  IF balance<1000*coalesce(v_coin_scale,1) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_BALANCE_BELOW_MINIMUM';
  END IF;

  IF pc.wol_relay_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_NOT_PAIRED';
  END IF;

  IF coalesce(pc.wol_mac_address,'') !~ '^([0-9A-F]{2}:){5}[0-9A-F]{2}$'
     OR pc.wol_broadcast_address IS NULL
     OR pc.wol_udp_port NOT BETWEEN 1 AND 65535 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_NETWORK_NOT_CONFIGURED';
  END IF;

  SELECT * INTO relay
  FROM androiddb_v0.wol_relays
  WHERE id=pc.wol_relay_id
    AND org_id=pc.org_id
    AND revoked_at IS NULL
    AND status='online'
    AND last_seen_at>clock_timestamp()-interval '90 seconds'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_RELAY_OFFLINE';
  END IF;

  SELECT count(*) INTO v_queue_depth
  FROM androiddb_v0.wol_relay_commands q
  WHERE q.relay_id=relay.id
    AND q.status IN ('queued','delivered')
    AND q.expires_at>clock_timestamp();

  IF v_queue_depth>=v_queue_limit THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_RELAY_QUEUE_FULL';
  END IF;

  IF (
    SELECT count(*)
    FROM androiddb_v0.remote_wol_power_requests q
    WHERE q.rental_account_id=r.id
      AND q.created_at>clock_timestamp()-interval '10 minutes'
  )>=5 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_RATE_LIMITED';
  END IF;

  INSERT INTO androiddb_v0.wol_relay_commands(
    org_id,relay_id,rental_pc_id,target_mac,broadcast_address,udp_port,target_device_name,
    status,expires_at,created_by
  ) VALUES (
    r.org_id,relay.id,pc.id,pc.wol_mac_address,pc.wol_broadcast_address,pc.wol_udp_port,
    left(pc.display_name,100),'queued',v_command_expiry,NULL
  )
  RETURNING id INTO command_id;

  INSERT INTO androiddb_v0.remote_wol_power_requests(
    org_id,rental_account_id,client_session_id,rental_pc_id,relay_id,wol_command_id,
    idempotency_key,balance_snapshot,status,expires_at
  ) VALUES (
    r.org_id,r.id,c.id,pc.id,relay.id,command_id,p_idempotency_key,balance,
    'queued',v_command_expiry
  )
  RETURNING * INTO request_row;

  v_queue_position:=v_queue_depth+1;

  INSERT INTO androiddb_v0.remote_wol_power_audit_events(
    org_id,request_id,rental_account_id,client_session_id,rental_pc_id,relay_id,
    event_name,status,payload
  ) VALUES (
    r.org_id,request_row.id,r.id,c.id,pc.id,relay.id,'requested','queued',
    jsonb_build_object(
      'command_id',command_id,
      'balance_snapshot',balance,
      'coin_debited',0,
      'queue_position',v_queue_position,
      'queue_limit',v_queue_limit,
      'queue_ttl_seconds',1800
    )
  );

  RETURN jsonb_build_object(
    'ok',true,'idempotent',false,'reused_pending',false,
    'request_id',request_row.id,'command_id',command_id,
    'rental_pc_id',pc.id,'relay_id',relay.id,'relay_name',relay.relay_name,
    'status','queued','expires_at',v_command_expiry,
    'balance_snapshot',balance,'coin_debited',0,
    'queue_position',v_queue_position,'queue_depth',v_queue_depth+1,
    'queue_limit',v_queue_limit,
    'estimated_wait_seconds',v_queue_depth*12,
    'server_time',clock_timestamp()
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_wol_power_status(
  p_session_token text,p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
-- REMOTE_WOL_QUEUE_057
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  q androiddb_v0.remote_wol_power_requests%ROWTYPE;
  v_synced jsonb;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);

  -- Scope to the rental account, not the exact client-session row. This makes
  -- a pending command recoverable after a new login/session on the same account.
  SELECT * INTO q
  FROM androiddb_v0.remote_wol_power_requests
  WHERE id=p_request_id
    AND rental_account_id=c.rental_account_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_REQUEST_NOT_FOUND';
  END IF;

  v_synced:=private.androiddb_v0_remote_wol_sync_request(q.id);
  SELECT * INTO q
  FROM androiddb_v0.remote_wol_power_requests
  WHERE id=p_request_id;

  RETURN jsonb_build_object(
    'ok',true,'request_id',q.id,'rental_pc_id',q.rental_pc_id,
    'relay_id',q.relay_id,'status',q.status,'relay_ack',(
      SELECT cmd.status FROM androiddb_v0.wol_relay_commands cmd
      WHERE cmd.id=q.wol_command_id
    ),
    'packet_sent_at',q.packet_sent_at,
    'failure_reason',q.failure_reason,
    'expires_at',q.expires_at,
    'coin_debited',0,'server_time',clock_timestamp()
  );
END;
$function$;

-- Recovery endpoint: active requests survive WebView/process restarts and new
-- client session tokens. It returns only requests owned by this rental account.
CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_wol_power_pending(
  p_session_token text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
-- REMOTE_WOL_QUEUE_057
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  v_request_id uuid;
  v_requests jsonb;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);

  FOR v_request_id IN
    SELECT q.id
    FROM androiddb_v0.remote_wol_power_requests q
    WHERE q.rental_account_id=c.rental_account_id
      AND q.status IN ('queued','delivered','packet_sent','waiting_for_pc')
    ORDER BY q.created_at,q.id
  LOOP
    PERFORM private.androiddb_v0_remote_wol_sync_request(v_request_id);
  END LOOP;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'request_id',q.id,
      'pc_id',q.rental_pc_id,
      'pc_name',pc.display_name,
      'relay_id',q.relay_id,
      'status',q.status,
      'failure_reason',q.failure_reason,
      'expires_at',q.expires_at,
      'queue_position',(
        SELECT count(*)::integer
        FROM androiddb_v0.wol_relay_commands earlier
        JOIN androiddb_v0.wol_relay_commands current_command
          ON current_command.id=q.wol_command_id
        WHERE earlier.relay_id=q.relay_id
          AND earlier.status IN ('queued','delivered')
          AND earlier.expires_at>clock_timestamp()
          AND (earlier.created_at,earlier.id) <= (current_command.created_at,current_command.id)
      ),
      'server_time',clock_timestamp()
    )
    ORDER BY q.created_at,q.id
  ),'[]'::jsonb)
  INTO v_requests
  FROM androiddb_v0.remote_wol_power_requests q
  JOIN androiddb_v0.rental_pcs pc ON pc.id=q.rental_pc_id
  WHERE q.rental_account_id=c.rental_account_id
    AND q.status IN ('queued','delivered','packet_sent','waiting_for_pc');

  RETURN jsonb_build_object(
    'ok',true,
    'requests',v_requests,
    'server_time',clock_timestamp()
  );
END;
$function$;

-- The Admin/Owner queue shares the same Relay worker; align its TTL and cap so
-- older 90-second admin commands cannot block later customer Remote requests.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_wol_enqueue(
  p_session_token text,p_rental_pc_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
-- REMOTE_WOL_QUEUE_057
DECLARE
  a public.admin_accounts%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
  r androiddb_v0.wol_relays%ROWTYPE;
  v_command uuid;
  v_expires timestamptz:=clock_timestamp()+interval '30 minutes';
  v_queue_depth integer;
  v_queue_limit constant integer:=32;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);

  SELECT * INTO pc
  FROM androiddb_v0.rental_pcs
  WHERE id=p_rental_pc_id
    AND org_id=a.org_id
    AND enabled IS TRUE
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'WOL_TARGET_PC_NOT_AVAILABLE';
  END IF;

  IF pc.wol_relay_id IS NULL THEN
    RAISE EXCEPTION 'WOL_PC_RELAY_NOT_PAIRED';
  END IF;

  IF coalesce(pc.wol_mac_address,'') !~ '^([0-9A-F]{2}:){5}[0-9A-F]{2}$'
     OR pc.wol_broadcast_address IS NULL
     OR pc.wol_udp_port NOT BETWEEN 1 AND 65535 THEN
    RAISE EXCEPTION 'WOL_PC_NETWORK_NOT_REPORTED';
  END IF;

  FOR v_request_id IN
    SELECT id FROM androiddb_v0.remote_wol_power_requests
    WHERE rental_pc_id=pc.id
      AND status IN ('queued','delivered','packet_sent','waiting_for_pc')
    ORDER BY created_at,id
  LOOP
    PERFORM private.androiddb_v0_remote_wol_sync_request(v_request_id);
  END LOOP;

  IF EXISTS (
    SELECT 1 FROM androiddb_v0.wol_relay_commands
    WHERE rental_pc_id=pc.id
      AND status IN ('queued','delivered')
      AND expires_at>clock_timestamp()
  ) OR EXISTS (
    SELECT 1 FROM androiddb_v0.remote_wol_power_requests
    WHERE rental_pc_id=pc.id
      AND status IN ('queued','delivered','packet_sent','waiting_for_pc')
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_POWER_ON_PENDING';
  END IF;

  SELECT * INTO r
  FROM androiddb_v0.wol_relays
  WHERE id=pc.wol_relay_id
    AND org_id=a.org_id
    AND revoked_at IS NULL
    AND last_seen_at>clock_timestamp()-interval '90 seconds'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'WOL_PC_ASSIGNED_RELAY_OFFLINE';
  END IF;

  SELECT count(*) INTO v_queue_depth
  FROM androiddb_v0.wol_relay_commands
  WHERE relay_id=r.id
    AND status IN ('queued','delivered')
    AND expires_at>clock_timestamp();

  IF v_queue_depth>=v_queue_limit THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_RELAY_QUEUE_FULL';
  END IF;

  INSERT INTO androiddb_v0.wol_relay_commands(
    org_id,relay_id,rental_pc_id,target_mac,broadcast_address,udp_port,target_device_name,
    status,expires_at,created_by
  ) VALUES (
    a.org_id,r.id,pc.id,pc.wol_mac_address,pc.wol_broadcast_address,pc.wol_udp_port,
    left(pc.display_name,100),'queued',v_expires,a.auth_user_id
  )
  RETURNING id INTO v_command;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES (
    a.org_id,'admin',a.auth_user_id::text,'androiddb_v0_wol_queued',pc.id::text,
    jsonb_build_object(
      'command_id',v_command,
      'relay_id',r.id,
      'relay_name',r.relay_name,
      'queue_depth',v_queue_depth+1,
      'queue_ttl_seconds',1800
    )
  );

  RETURN jsonb_build_object(
    'ok',true,
    'command_id',v_command,
    'relay_id',r.id,
    'relay_name',r.relay_name,
    'target_pc_id',pc.id,
    'target_pc_name',pc.display_name,
    'queue_position',v_queue_depth+1,
    'queue_depth',v_queue_depth+1,
    'queue_limit',v_queue_limit,
    'expires_at',v_expires
  );
END;
$function$;

-- Deterministic FIFO order for commands created in the same transaction tick.
CREATE OR REPLACE FUNCTION api.androiddb_v0_wol_relay_poll(
  p_relay_token text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
-- REMOTE_WOL_QUEUE_057
DECLARE
  v_hash text:=encode(extensions.digest(convert_to(p_relay_token,'UTF8'),'sha256'),'hex');
  v_relay androiddb_v0.wol_relays%ROWTYPE;
  c androiddb_v0.wol_relay_commands%ROWTYPE;
  v_now timestamptz:=clock_timestamp();
BEGIN
  SELECT * INTO v_relay
  FROM androiddb_v0.wol_relays
  WHERE token_hash=v_hash
    AND revoked_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'INVALID_WOL_RELAY_TOKEN';
  END IF;

  UPDATE androiddb_v0.wol_relays
  SET status='online',last_seen_at=v_now,updated_at=v_now
  WHERE id=v_relay.id;

  UPDATE androiddb_v0.wol_relay_commands
  SET status='expired'
  WHERE relay_id=v_relay.id
    AND status IN ('queued','delivered')
    AND expires_at<=v_now;

  UPDATE androiddb_v0.wol_relay_commands
  SET status='queued',delivered_at=NULL
  WHERE relay_id=v_relay.id
    AND status='delivered'
    AND delivered_at<v_now-interval '30 seconds'
    AND expires_at>v_now;

  SELECT * INTO c
  FROM androiddb_v0.wol_relay_commands
  WHERE relay_id=v_relay.id
    AND status='queued'
    AND expires_at>v_now
  ORDER BY created_at ASC,id ASC
  LIMIT 1
  FOR UPDATE SKIP LOCKED;

  IF FOUND THEN
    UPDATE androiddb_v0.wol_relay_commands
    SET status='delivered',delivered_at=v_now
    WHERE id=c.id;
  ELSE
    c:=NULL;
  END IF;

  RETURN jsonb_build_object(
    'ok',true,
    'command',CASE
      WHEN c.id IS NULL THEN NULL
      ELSE jsonb_build_object(
        'id',c.id,
        'targetMac',c.target_mac,
        'broadcastAddress',host(c.broadcast_address),
        'udpPort',c.udp_port,
        'targetDeviceName',c.target_device_name,
        'expiresAt',c.expires_at
      )
    END
  );
END;
$function$;

-- A lost HTTP ACK can be retried safely. It must never downgrade a command
-- that has already reached packet_sent/failed or accept a stale foreign Relay.
CREATE OR REPLACE FUNCTION api.androiddb_v0_wol_relay_ack(
  p_relay_token text,p_command_id uuid,p_status text,p_result jsonb DEFAULT '{}'::jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
-- REMOTE_WOL_QUEUE_057
DECLARE
  v_hash text:=encode(extensions.digest(convert_to(p_relay_token,'UTF8'),'sha256'),'hex');
  v_relay_id uuid;
  v_current_status text;
  n integer;
BEGIN
  IF p_status IS NULL OR p_status NOT IN ('packet_sent','failed') THEN
    RAISE EXCEPTION 'INVALID_WOL_RELAY_ACK_STATUS';
  END IF;

  SELECT id INTO v_relay_id
  FROM androiddb_v0.wol_relays
  WHERE token_hash=v_hash
    AND revoked_at IS NULL;

  IF v_relay_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_WOL_RELAY_TOKEN';
  END IF;

  SELECT status INTO v_current_status
  FROM androiddb_v0.wol_relay_commands
  WHERE id=p_command_id
    AND relay_id=v_relay_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'WOL_RELAY_ACK_REJECTED';
  END IF;

  IF v_current_status=p_status THEN
    RETURN jsonb_build_object('ok',true,'status',p_status,'idempotent',true);
  END IF;

  IF v_current_status<>'delivered' THEN
    RAISE EXCEPTION 'WOL_RELAY_ACK_REJECTED';
  END IF;

  UPDATE androiddb_v0.wol_relay_commands
  SET status=p_status,
      packet_sent_at=CASE
        WHEN p_status='packet_sent' THEN clock_timestamp()
        ELSE packet_sent_at
      END,
      result=coalesce(p_result,'{}'::jsonb)
  WHERE id=p_command_id
    AND relay_id=v_relay_id
    AND status='delivered';

  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 THEN
    RAISE EXCEPTION 'WOL_RELAY_ACK_REJECTED';
  END IF;

  UPDATE androiddb_v0.wol_relays
  SET last_packet_at=CASE
        WHEN p_status='packet_sent' THEN clock_timestamp()
        ELSE last_packet_at
      END,
      last_error=CASE
        WHEN p_status='failed' THEN left(coalesce(p_result->>'message','WoL failed'),240)
        ELSE NULL
      END,
      updated_at=clock_timestamp()
  WHERE id=v_relay_id;

  RETURN jsonb_build_object('ok',true,'status',p_status,'idempotent',false);
END;
$function$;

-- Preserve the release metadata marker exactly; function source carries this
-- independently auditable DB057 marker so later updaters never downgrade DB056.
COMMENT ON FUNCTION private.androiddb_v0_remote_wol_sync_request(uuid)
  IS 'REMOTE_WOL_QUEUE_057: reconcile the durable request against Relay command and Agent readiness.';
COMMENT ON FUNCTION api.androiddb_v0_remote_wol_power_on(text,uuid,text)
  IS 'REMOTE_WOL_QUEUE_057: idempotent per-PC Power On recovery and bounded shared-Relay queue.';
COMMENT ON FUNCTION api.androiddb_v0_remote_wol_power_status(text,uuid)
  IS 'REMOTE_WOL_QUEUE_057: same-account recovery across client-session rotations.';
COMMENT ON FUNCTION api.androiddb_v0_remote_wol_power_pending(text)
  IS 'REMOTE_WOL_QUEUE_057: list only this rental account active Power On requests.';
COMMENT ON FUNCTION api.androiddb_v0_admin_wol_enqueue(text,uuid)
  IS 'REMOTE_WOL_QUEUE_057: bounded shared-Relay queue for Admin/Owner requests.';
COMMENT ON FUNCTION api.androiddb_v0_wol_relay_poll(text)
  IS 'REMOTE_WOL_QUEUE_057: deterministic Relay FIFO polling, one command at a time.';
COMMENT ON FUNCTION api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)
  IS 'REMOTE_WOL_QUEUE_057: idempotent ACK for the owning Relay only.';

REVOKE ALL ON FUNCTION api.androiddb_v0_remote_wol_power_on(text,uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_remote_wol_power_status(text,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_remote_wol_power_pending(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_wol_enqueue(text,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_wol_relay_poll(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_wol_power_on(text,uuid,text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_wol_power_status(text,uuid) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_wol_power_pending(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_wol_enqueue(text,uuid) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_wol_relay_poll(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb) TO stardesk_v0_runtime;

DO $remote_wol_057_postflight$
DECLARE
  v_power_on text;
  v_pending text;
  v_poll text;
  v_marker text;
BEGIN
  SELECT pg_get_functiondef(
    'api.androiddb_v0_remote_wol_power_on(text,uuid,text)'::regprocedure
  ) INTO v_power_on;
  SELECT pg_get_functiondef(
    'api.androiddb_v0_remote_wol_power_pending(text)'::regprocedure
  ) INTO v_pending;
  SELECT pg_get_functiondef(
    'api.androiddb_v0_wol_relay_poll(text)'::regprocedure
  ) INTO v_poll;

  IF position('REMOTE_WOL_QUEUE_057' IN v_power_on)=0
     OR position('30 minutes' IN v_power_on)=0
     OR position('v_queue_limit constant integer:=32' IN v_power_on)=0
     OR position('reused_pending' IN v_power_on)=0
     OR position('REMOTE_WOL_QUEUE_057' IN v_pending)=0
     OR position('ORDER BY created_at ASC,id ASC' IN v_poll)=0
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_remote_wol_power_pending(text)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_POSTFLIGHT_FAILED';
  END IF;

  SELECT schema_version||'|'||source_ref INTO v_marker
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_marker IS DISTINCT FROM
    'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_METADATA_CHANGED: %',v_marker;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_index i
    JOIN pg_class x ON x.oid=i.indexrelid
    JOIN pg_namespace n ON n.oid=x.relnamespace
    WHERE n.nspname='androiddb_v0'
      AND x.relname='androiddb_v0_remote_wol_one_active_pc_idx'
      AND i.indisunique AND i.indisvalid
  ) THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_PC_ACTIVE_GUARD_REMOVED';
  END IF;
END;
$remote_wol_057_postflight$;

COMMIT;
