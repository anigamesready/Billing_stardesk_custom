-- StarDesk Custom 058: allow one rental account to warm multiple PCs concurrently.
-- Additive function-only update over DB057. Preserve per-PC idempotency, shared-Relay FIFO,
-- active rental-session guard, 1,000-Coin eligibility, zero debit, pairing and liveness checks.
BEGIN;
SET LOCAL lock_timeout = '8s';
SET LOCAL statement_timeout = '2min';

DO $remote_wol_058_preflight$
DECLARE
  v_schema text;
  v_source text;
  v_def text;
BEGIN
  SELECT schema_version,source_ref INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE;
  IF v_schema IS DISTINCT FROM 'androiddb_v0_048_agent_pulse_request_batch'
     OR v_source IS DISTINCT FROM 'WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_REQUIRES_DB056 (schema %, source %)',v_schema,v_source;
  END IF;
  IF to_regprocedure('api.androiddb_v0_remote_wol_power_on(text,uuid,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_remote_wol_power_status(text,uuid)') IS NULL
     OR to_regprocedure('private.androiddb_v0_remote_wol_sync_request(uuid)') IS NULL
     OR to_regclass('androiddb_v0.remote_wol_power_requests') IS NULL
     OR to_regclass('androiddb_v0.wol_relay_commands') IS NULL THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_REQUIRED_OBJECT_MISSING';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_index i
    JOIN pg_class x ON x.oid=i.indexrelid
    JOIN pg_namespace n ON n.oid=x.relnamespace
    WHERE n.nspname='androiddb_v0'
      AND x.relname='androiddb_v0_remote_wol_one_active_pc_idx'
      AND i.indisunique AND i.indisvalid
  ) THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_PER_PC_GUARD_MISSING';
  END IF;
  v_def:=pg_get_functiondef('api.androiddb_v0_remote_wol_power_on(text,uuid,text)'::regprocedure);
  IF position('REMOTE_WOL_QUEUE_057' IN v_def)=0 THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_REQUIRES_DB057';
  END IF;
  IF position('REMOTE_WOL_MULTI_PC_058' IN v_def)>0 THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_ALREADY_APPLIED';
  END IF;
  IF position('ANDROIDDB_V0_REMOTE_WOL_ACCOUNT_POWER_ON_PENDING' IN v_def)=0 THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_UNEXPECTED_DB057_FUNCTION';
  END IF;
END;
$remote_wol_058_preflight$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_wol_power_on(
  p_session_token text,p_rental_pc_id uuid,p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','extensions','pg_catalog'
AS $function$
-- REMOTE_WOL_MULTI_PC_058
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
  v_account_request_limit constant integer:=32;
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
  -- The idempotency key is persisted in Android Keystore and scoped by
  -- rental account, so the same request survives client-session rotation.
  SELECT * INTO existing
  FROM androiddb_v0.remote_wol_power_requests
  WHERE rental_account_id=r.id
    AND idempotency_key=p_idempotency_key
  ORDER BY created_at DESC,id DESC
  LIMIT 1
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

  -- MULTI-PC: the account-wide warm-up lock is removed in DB058.
  -- The active-request unique guard remains scoped to each individual PC.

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
  )>=v_account_request_limit THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_RATE_LIMITED';
  END IF;

  -- Relay row was locked above, so stamp queue order only after acquiring
  -- that lock. now() is transaction-start time and can tie across requests.
  INSERT INTO androiddb_v0.wol_relay_commands(
    org_id,relay_id,rental_pc_id,target_mac,broadcast_address,udp_port,target_device_name,
    status,expires_at,created_by,created_at
  ) VALUES (
    r.org_id,relay.id,pc.id,pc.wol_mac_address,pc.wol_broadcast_address,pc.wol_udp_port,
    left(pc.display_name,100),'queued',v_command_expiry,NULL,clock_timestamp()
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

COMMENT ON FUNCTION api.androiddb_v0_remote_wol_power_on(text,uuid,text)
  IS 'REMOTE_WOL_MULTI_PC_058: same account may enqueue independent offline PCs; one active request per PC remains enforced.';
COMMIT;
