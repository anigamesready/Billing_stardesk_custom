-- StarDesk Custom 052: Remote-client Wake-on-LAN through the PC's existing bound Relay.
-- The function never debits Coin or creates a rental/session reservation.
BEGIN;

DO $remote_wol_052_preflight$
BEGIN
  IF to_regprocedure('private.androiddb_v0_get_client(text)') IS NULL
     OR to_regprocedure('private.androiddb_v0_expire_wallet(uuid)') IS NULL
     OR to_regprocedure('api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)') IS NULL
     OR to_regclass('androiddb_v0.wol_relays') IS NULL
     OR to_regclass('androiddb_v0.wol_relay_commands') IS NULL
     OR to_regclass('androiddb_v0.rental_pcs') IS NULL
     OR to_regclass('androiddb_v0.agent_devices') IS NULL
     OR to_regclass('androiddb_v0.coin_rental_sessions') IS NULL THEN
    RAISE EXCEPTION 'REMOTE_WOL_052_REQUIRED_OBJECT_MISSING';
  END IF;
END;
$remote_wol_052_preflight$;

CREATE TABLE IF NOT EXISTS androiddb_v0.remote_wol_power_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id) ON DELETE CASCADE,
  client_session_id uuid NOT NULL REFERENCES androiddb_v0.client_sessions(id) ON DELETE CASCADE,
  rental_pc_id uuid NOT NULL REFERENCES androiddb_v0.rental_pcs(id) ON DELETE CASCADE,
  relay_id uuid NOT NULL REFERENCES androiddb_v0.wol_relays(id) ON DELETE RESTRICT,
  wol_command_id uuid NOT NULL UNIQUE REFERENCES androiddb_v0.wol_relay_commands(id) ON DELETE RESTRICT,
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 8 AND 128),
  balance_snapshot numeric(28,8) NOT NULL CHECK (balance_snapshot>=1000),
  status text NOT NULL DEFAULT 'queued'
    CHECK (status IN ('queued','delivered','packet_sent','waiting_for_pc','pc_ready','failed','expired','sent_not_confirmed')),
  requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  packet_sent_at timestamptz,
  completed_at timestamptz,
  expires_at timestamptz NOT NULL,
  failure_reason text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(client_session_id,idempotency_key)
);

CREATE TABLE IF NOT EXISTS androiddb_v0.remote_wol_power_audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  request_id uuid NOT NULL REFERENCES androiddb_v0.remote_wol_power_requests(id) ON DELETE CASCADE,
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id) ON DELETE CASCADE,
  client_session_id uuid NOT NULL REFERENCES androiddb_v0.client_sessions(id) ON DELETE CASCADE,
  rental_pc_id uuid NOT NULL REFERENCES androiddb_v0.rental_pcs(id) ON DELETE CASCADE,
  relay_id uuid NOT NULL REFERENCES androiddb_v0.wol_relays(id) ON DELETE RESTRICT,
  event_name text NOT NULL CHECK (event_name IN ('requested','status_changed')),
  status text NOT NULL CHECK (status IN ('queued','delivered','packet_sent','waiting_for_pc','pc_ready','failed','expired','sent_not_confirmed')),
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX IF NOT EXISTS androiddb_v0_remote_wol_audit_request_idx
  ON androiddb_v0.remote_wol_power_audit_events(request_id,created_at);
ALTER TABLE androiddb_v0.remote_wol_power_audit_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON androiddb_v0.remote_wol_power_audit_events FROM PUBLIC,stardesk_v0_login,stardesk_v0_runtime;

CREATE INDEX IF NOT EXISTS androiddb_v0_remote_wol_account_created_idx
  ON androiddb_v0.remote_wol_power_requests(rental_account_id,created_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_remote_wol_pc_created_idx
  ON androiddb_v0.remote_wol_power_requests(rental_pc_id,created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_remote_wol_one_active_pc_idx
  ON androiddb_v0.remote_wol_power_requests(rental_pc_id)
  WHERE status IN ('queued','delivered','packet_sent','waiting_for_pc');

ALTER TABLE androiddb_v0.remote_wol_power_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON androiddb_v0.remote_wol_power_requests FROM PUBLIC,stardesk_v0_login,stardesk_v0_runtime;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_wol_power_on(
  p_session_token text,p_rental_pc_id uuid,p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','extensions','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
  relay androiddb_v0.wol_relays%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  existing androiddb_v0.remote_wol_power_requests%ROWTYPE;
  command_id uuid;
  request_row androiddb_v0.remote_wol_power_requests%ROWTYPE;
  balance numeric(28,8);
  v_coin_scale integer;
  command_expiry timestamptz:=clock_timestamp()+interval '90 seconds';
BEGIN
  IF p_rental_pc_id IS NULL OR length(coalesce(p_idempotency_key,'')) NOT BETWEEN 8 AND 128 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_REQUEST_INVALID';
  END IF;
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT * INTO r FROM androiddb_v0.rental_accounts WHERE id=c.rental_account_id FOR UPDATE;
  IF NOT FOUND OR r.status<>'active' THEN RAISE EXCEPTION 'ANDROIDDB_V0_ACCOUNT_DISABLED'; END IF;

  SELECT * INTO existing FROM androiddb_v0.remote_wol_power_requests
    WHERE client_session_id=c.id AND idempotency_key=p_idempotency_key;
  IF FOUND THEN
    IF existing.rental_pc_id<>p_rental_pc_id THEN RAISE EXCEPTION 'ANDROIDDB_V0_IDEMPOTENCY_CONFLICT'; END IF;
    RETURN jsonb_build_object('ok',true,'idempotent',true,'request_id',existing.id,
      'status',existing.status,'rental_pc_id',existing.rental_pc_id,
      'expires_at',existing.expires_at,'coin_debited',0,'balance_snapshot',existing.balance_snapshot);
  END IF;

  SELECT * INTO pc FROM androiddb_v0.rental_pcs
    WHERE id=p_rental_pc_id AND org_id=r.org_id AND enabled IS TRUE FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_NOT_AVAILABLE'; END IF;

  SELECT * INTO d FROM androiddb_v0.agent_devices
    WHERE rental_pc_id=pc.id AND org_id=pc.org_id AND revoked_at IS NULL
    ORDER BY last_heartbeat_at DESC NULLS LAST LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_NOT_PAIRED'; END IF;
  IF d.last_heartbeat_at>clock_timestamp()-interval '60 seconds' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_NOT_OFFLINE';
  END IF;
  IF coalesce(d.stardesk_session_active,false) OR EXISTS(
    SELECT 1 FROM androiddb_v0.coin_rental_sessions s
    WHERE s.rental_pc_id=pc.id AND s.status IN ('requested','connected')
  ) OR EXISTS(
    SELECT 1 FROM androiddb_v0.coin_rental_sessions s
    WHERE s.rental_account_id=r.id AND s.status IN ('requested','connected')
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_SESSION_BUSY';
  END IF;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
    VALUES(r.id) ON CONFLICT(rental_account_id) DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets WHERE rental_account_id=r.id FOR UPDATE;
  balance:=private.androiddb_v0_expire_wallet(w.id);
  SELECT coin_scale INTO v_coin_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF balance<1000*coalesce(v_coin_scale,1) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_BALANCE_BELOW_MINIMUM';
  END IF;

  IF pc.wol_relay_id IS NULL THEN RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_PC_NOT_PAIRED'; END IF;
  IF coalesce(pc.wol_mac_address,'') !~ '^([0-9A-F]{2}:){5}[0-9A-F]{2}$'
     OR pc.wol_broadcast_address IS NULL OR pc.wol_udp_port NOT BETWEEN 1 AND 65535 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_NETWORK_NOT_CONFIGURED';
  END IF;
  SELECT * INTO relay FROM androiddb_v0.wol_relays
    WHERE id=pc.wol_relay_id AND org_id=pc.org_id AND revoked_at IS NULL
      AND status='online' AND last_seen_at>clock_timestamp()-interval '90 seconds'
    FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_RELAY_OFFLINE'; END IF;

  IF EXISTS(
    SELECT 1 FROM androiddb_v0.remote_wol_power_requests q
    WHERE q.rental_pc_id=pc.id
      AND q.status IN ('queued','delivered','packet_sent','waiting_for_pc')
      AND q.created_at>clock_timestamp()-interval '120 seconds'
  ) OR EXISTS(
    SELECT 1 FROM androiddb_v0.wol_relay_commands q
    WHERE q.rental_pc_id=pc.id AND q.status IN ('queued','delivered')
      AND q.created_at>clock_timestamp()-interval '120 seconds'
  ) THEN RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_SESSION_BUSY'; END IF;
  IF (SELECT count(*) FROM androiddb_v0.remote_wol_power_requests q
      WHERE q.rental_account_id=r.id AND q.created_at>clock_timestamp()-interval '10 minutes')>=5 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_RATE_LIMITED';
  END IF;

  INSERT INTO androiddb_v0.wol_relay_commands(
    org_id,relay_id,rental_pc_id,target_mac,broadcast_address,udp_port,target_device_name,
    status,expires_at,created_by
  ) VALUES(
    r.org_id,relay.id,pc.id,pc.wol_mac_address,pc.wol_broadcast_address,pc.wol_udp_port,
    left(pc.display_name,100),'queued',command_expiry,NULL
  ) RETURNING id INTO command_id;

  INSERT INTO androiddb_v0.remote_wol_power_requests(
    org_id,rental_account_id,client_session_id,rental_pc_id,relay_id,wol_command_id,
    idempotency_key,balance_snapshot,status,expires_at
  ) VALUES(
    r.org_id,r.id,c.id,pc.id,relay.id,command_id,p_idempotency_key,balance,'queued',command_expiry
  ) RETURNING * INTO request_row;

  INSERT INTO androiddb_v0.remote_wol_power_audit_events(
    org_id,request_id,rental_account_id,client_session_id,rental_pc_id,relay_id,event_name,status,payload
  ) VALUES(
    r.org_id,request_row.id,r.id,c.id,pc.id,relay.id,'requested','queued',
    jsonb_build_object('command_id',command_id,'balance_snapshot',balance,'coin_debited',0)
  );

  RETURN jsonb_build_object('ok',true,'idempotent',false,'request_id',request_row.id,
    'command_id',command_id,'rental_pc_id',pc.id,'status','queued',
    'expires_at',command_expiry,'balance_snapshot',balance,'coin_debited',0,
    'server_time',clock_timestamp());
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_wol_power_status(
  p_session_token text,p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  q androiddb_v0.remote_wol_power_requests%ROWTYPE;
  cmd androiddb_v0.wol_relay_commands%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
  sp androiddb_v0.stardesk_pairings%ROWTYPE;
  next_status text;
  reason text;
  previous_status text;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT * INTO q FROM androiddb_v0.remote_wol_power_requests
    WHERE id=p_request_id AND client_session_id=c.id AND rental_account_id=c.rental_account_id
    FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_REQUEST_NOT_FOUND'; END IF;
  SELECT * INTO cmd FROM androiddb_v0.wol_relay_commands WHERE id=q.wol_command_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_WOL_COMMAND_NOT_FOUND'; END IF;
  SELECT * INTO d FROM androiddb_v0.agent_devices
    WHERE rental_pc_id=q.rental_pc_id AND org_id=q.org_id AND revoked_at IS NULL
    ORDER BY last_heartbeat_at DESC NULLS LAST LIMIT 1;
  SELECT * INTO sp FROM androiddb_v0.stardesk_pairings
    WHERE rental_pc_id=q.rental_pc_id AND org_id=q.org_id AND status='captured'
      AND invite_url_ciphertext IS NOT NULL;

  next_status:=q.status;
  previous_status:=q.status;
  reason:=q.failure_reason;
  IF cmd.status='failed' THEN
    next_status:='failed'; reason:=coalesce(cmd.result->>'message','RELAY_PACKET_SEND_FAILED');
  ELSIF cmd.status='expired' OR (cmd.status IN ('queued','delivered') AND cmd.expires_at<=clock_timestamp()) THEN
    next_status:='expired'; reason:='WOL_COMMAND_EXPIRED';
  ELSIF cmd.status='packet_sent' THEN
    IF d.id IS NOT NULL
       AND d.last_heartbeat_at>coalesce(cmd.packet_sent_at,q.requested_at)
       AND d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds'
       AND sp.rental_pc_id IS NOT NULL
       AND d.stardesk_session_state='idle'
       AND NOT coalesce(d.stardesk_session_active,false) THEN
      next_status:='pc_ready'; reason:=NULL;
    ELSIF cmd.packet_sent_at<=clock_timestamp()-interval '120 seconds' THEN
      next_status:='sent_not_confirmed'; reason:='PACKET_SENT_BUT_AGENT_NOT_READY';
    ELSE
      next_status:='waiting_for_pc'; reason:=NULL;
    END IF;
  ELSIF cmd.status='delivered' THEN
    next_status:='delivered';
  ELSE
    next_status:='queued';
  END IF;

  UPDATE androiddb_v0.remote_wol_power_requests
  SET status=next_status,failure_reason=reason,
      packet_sent_at=cmd.packet_sent_at,
      completed_at=CASE WHEN next_status IN ('pc_ready','failed','expired','sent_not_confirmed') THEN
        coalesce(completed_at,clock_timestamp()) ELSE completed_at END,
      updated_at=clock_timestamp()
  WHERE id=q.id RETURNING * INTO q;

  IF q.status IS DISTINCT FROM previous_status THEN
    INSERT INTO androiddb_v0.remote_wol_power_audit_events(
      org_id,request_id,rental_account_id,client_session_id,rental_pc_id,relay_id,event_name,status,payload
    ) VALUES(
      q.org_id,q.id,q.rental_account_id,q.client_session_id,q.rental_pc_id,q.relay_id,
      'status_changed',q.status,jsonb_build_object('relay_ack',cmd.status,'failure_reason',q.failure_reason)
    );
  END IF;

  RETURN jsonb_build_object('ok',true,'request_id',q.id,'rental_pc_id',q.rental_pc_id,
    'status',q.status,'relay_ack',cmd.status,'packet_sent_at',cmd.packet_sent_at,
    'failure_reason',q.failure_reason,'coin_debited',0,'server_time',clock_timestamp());
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_remote_wol_power_on(text,uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_remote_wol_power_status(text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_wol_power_on(text,uuid,text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_wol_power_status(text,uuid) TO stardesk_v0_runtime;

COMMIT;
