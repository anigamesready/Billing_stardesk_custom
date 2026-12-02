-- StarDesk Custom 040: Coin exact-zero settlement, durable stop queue and
-- session-bound Agent events. Additive to native Coin 036 + Agent pairing 039.
BEGIN;

-- A stop request must survive Agent Tray/Service restart. It is acknowledged only
-- after the Windows Agent confirms the StarDesk desktop process has stopped.
CREATE TABLE IF NOT EXISTS androiddb_v0.agent_stop_commands (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  rental_pc_id uuid NOT NULL REFERENCES androiddb_v0.rental_pcs(id) ON DELETE RESTRICT,
  agent_device_id uuid NOT NULL REFERENCES androiddb_v0.agent_devices(id) ON DELETE RESTRICT,
  session_id uuid REFERENCES androiddb_v0.coin_rental_sessions(id) ON DELETE SET NULL,
  reason text NOT NULL CHECK (reason IN (
    'coin_exhausted','agent_heartbeat_timeout','agent_state_unconfirmed',
    'unreserved_connection','monitor_lost','db_unconfirmed'
  )),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','confirmed','failed')),
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  last_attempt_at timestamptz,
  attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count>=0),
  confirmed_at timestamptz,
  confirmation_event_id uuid,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_one_pending_agent_stop
  ON androiddb_v0.agent_stop_commands(agent_device_id)
  WHERE status='pending';
CREATE INDEX IF NOT EXISTS androiddb_v0_agent_stop_commands_recent
  ON androiddb_v0.agent_stop_commands(agent_device_id,status,requested_at DESC);

ALTER TABLE androiddb_v0.agent_stop_commands ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE androiddb_v0.agent_stop_commands FROM PUBLIC,stardesk_v0_runtime;

ALTER TABLE androiddb_v0.agent_devices
  ADD COLUMN IF NOT EXISTS active_coin_session_id uuid,
  ADD COLUMN IF NOT EXISTS last_session_event_seq bigint NOT NULL DEFAULT 0;

ALTER TABLE androiddb_v0.coin_rental_sessions
  ADD COLUMN IF NOT EXISTS last_agent_event_seq bigint NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS termination_status text NOT NULL DEFAULT 'not_required',
  ADD COLUMN IF NOT EXISTS termination_requested_at timestamptz,
  ADD COLUMN IF NOT EXISTS termination_confirmed_at timestamptz,
  ADD COLUMN IF NOT EXISTS stop_command_id uuid;

DO $constraints$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='androiddb_v0.agent_devices'::regclass
      AND conname='agent_devices_active_coin_session_fk'
  ) THEN
    ALTER TABLE androiddb_v0.agent_devices
      ADD CONSTRAINT agent_devices_active_coin_session_fk
      FOREIGN KEY(active_coin_session_id)
      REFERENCES androiddb_v0.coin_rental_sessions(id)
      ON DELETE SET NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='androiddb_v0.coin_rental_sessions'::regclass
      AND conname='coin_rental_sessions_termination_status_check'
  ) THEN
    ALTER TABLE androiddb_v0.coin_rental_sessions
      ADD CONSTRAINT coin_rental_sessions_termination_status_check
      CHECK (termination_status IN ('not_required','pending','confirmed','unconfirmed'));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='androiddb_v0.coin_rental_sessions'::regclass
      AND conname='coin_rental_sessions_stop_command_fk'
  ) THEN
    ALTER TABLE androiddb_v0.coin_rental_sessions
      ADD CONSTRAINT coin_rental_sessions_stop_command_fk
      FOREIGN KEY(stop_command_id)
      REFERENCES androiddb_v0.agent_stop_commands(id)
      ON DELETE SET NULL;
  END IF;
END;
$constraints$;

-- Backfill the active host/session binding without changing any rental status or balance.
UPDATE androiddb_v0.agent_devices d
SET active_coin_session_id=s.id
FROM androiddb_v0.coin_rental_sessions s
WHERE s.agent_device_id=d.id
  AND s.status='connected'
  AND d.active_coin_session_id IS NULL;

CREATE TABLE IF NOT EXISTS androiddb_v0.agent_session_event_receipts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  agent_device_id uuid NOT NULL REFERENCES androiddb_v0.agent_devices(id) ON DELETE CASCADE,
  event_id uuid NOT NULL,
  event_seq bigint NOT NULL CHECK (event_seq>0),
  session_id uuid REFERENCES androiddb_v0.coin_rental_sessions(id) ON DELETE SET NULL,
  event_type text NOT NULL CHECK (event_type IN ('connected','ended','monitor_lost')),
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(agent_device_id,event_id),
  UNIQUE(agent_device_id,event_seq)
);
ALTER TABLE androiddb_v0.agent_session_event_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE androiddb_v0.agent_session_event_receipts FROM PUBLIC,stardesk_v0_runtime;
CREATE INDEX IF NOT EXISTS androiddb_v0_agent_event_receipts_session
  ON androiddb_v0.agent_session_event_receipts(agent_device_id,session_id,created_at DESC);

-- One stop command per Agent is enough to close the one StarDesk desktop process.
-- Additional reasons are appended instead of creating competing pending commands.
CREATE OR REPLACE FUNCTION private.androiddb_v0_enqueue_agent_stop(
  p_agent_device_id uuid,
  p_session_id uuid,
  p_reason text,
  p_details jsonb DEFAULT '{}'::jsonb
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  command_id uuid;
BEGIN
  -- Deliberately do not lock agent_devices here. Billing settles a locked
  -- coin_rental_sessions row; other Agent paths lock device then session.
  -- Taking a device lock from this AFTER trigger would invert that order and
  -- can deadlock a live Coin tick against an Agent event.
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE id=p_agent_device_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  INSERT INTO androiddb_v0.agent_stop_commands AS current_stop(
    org_id,rental_pc_id,agent_device_id,session_id,reason,details
  ) VALUES(
    d.org_id,d.rental_pc_id,d.id,p_session_id,p_reason,
    coalesce(p_details,'{}'::jsonb)
  )
  ON CONFLICT (agent_device_id) WHERE status='pending'
  DO UPDATE SET
    session_id=coalesce(current_stop.session_id,EXCLUDED.session_id),
    details=current_stop.details||EXCLUDED.details,
    updated_at=clock_timestamp()
  RETURNING id INTO command_id;

  RETURN command_id;
END;
$function$;

REVOKE ALL ON FUNCTION private.androiddb_v0_enqueue_agent_stop(uuid,uuid,text,jsonb) FROM PUBLIC,stardesk_v0_runtime;

-- Any server-side transition from CONNECTED to an unsafe-ended state creates
-- a durable Stop command in the same database transaction.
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
        stop_command_id=coalesce(stop_command_id,v_command_id),
        updated_at=clock_timestamp()
    WHERE id=NEW.id;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS androiddb_v0_coin_session_stop_required
  ON androiddb_v0.coin_rental_sessions;
CREATE TRIGGER androiddb_v0_coin_session_stop_required
AFTER UPDATE OF status,end_reason ON androiddb_v0.coin_rental_sessions
FOR EACH ROW
EXECUTE FUNCTION private.androiddb_v0_coin_session_stop_trigger();

REVOKE ALL ON FUNCTION private.androiddb_v0_coin_session_stop_trigger() FROM PUBLIC,stardesk_v0_runtime;

-- Keep the Agent tick lock order consistent: Agent device first, then rental session.
-- The Coin charge trigger inserts a stop command with foreign keys back to the
-- Agent device. Locking the device before the session prevents tick/event deadlocks.
DO $agent_tick_lock_order$
DECLARE
  v_oid oid;
  v_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
BEGIN
  v_oid:=to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)');
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_SESSION_TICK_FUNCTION_MISSING';
  END IF;

  v_definition:=pg_get_functiondef(v_oid);
  v_old:=$old$SELECT * INTO d FROM androiddb_v0.agent_devices
    WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
      AND revoked_at IS NULL;$old$;
  v_new:=$new$SELECT * INTO d FROM androiddb_v0.agent_devices
    WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
      AND revoked_at IS NULL FOR UPDATE;$new$;

  IF position(v_new IN v_definition)>0 THEN
    NULL;
  ELSE
    v_rewritten:=replace(v_definition,v_old,v_new);
    IF v_rewritten=v_definition THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_TICK_LOCK_ORDER_MARKER_MISSING';
    END IF;
    EXECUTE v_rewritten;
  END IF;
END;
$agent_tick_lock_order$;

-- Critical billing correction:
-- if the interval charge exactly consumes the remaining wallet, the session
-- must end on this same tick. '>' incorrectly left a zero-balance stream open
-- for one more Agent tick.
DO $exact_zero$
DECLARE
  v_oid oid;
  v_definition text;
  v_rewritten text;
BEGIN
  v_oid:=to_regprocedure(
    'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'
  );
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_CHARGE_FUNCTION_MISSING';
  END IF;

  v_definition:=pg_get_functiondef(v_oid);
  IF position('v_exhausted:=v_due>=v_available;' IN v_definition)>0 THEN
    NULL; -- idempotent source-level guard; no rewrite needed
  ELSE
    v_rewritten:=replace(
      v_definition,
      'v_exhausted:=v_due>v_available;',
      'v_exhausted:=v_due>=v_available;'
    );
    IF v_rewritten=v_definition
       OR position('v_exhausted:=v_due>=v_available;' IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_EXACT_ZERO_REWRITE_MARKER_MISSING';
    END IF;
    EXECUTE v_rewritten;
  END IF;
END;
$exact_zero$;

-- Projection is display-only. It mirrors the billing order (earliest expiry,
-- then creation/id) and discards a lot's unspent remainder at its expiry.
-- The server's real Coin debit still comes exclusively from the billing tick.
CREATE OR REPLACE FUNCTION private.androiddb_v0_coin_projected_end_at(p_session_id uuid)
RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  v_wallet_id uuid;
  v_now timestamptz:=clock_timestamp();
  v_unbilled numeric(28,8);
  v_available numeric(28,8);
  v_cursor timestamptz;
  lot_row record;
  v_seconds_to_expiry numeric;
  v_seconds_to_spend numeric;
BEGIN
  SELECT * INTO s
  FROM androiddb_v0.coin_rental_sessions
  WHERE id=p_session_id;

  IF NOT FOUND OR s.status<>'connected'
     OR s.hourly_coin_units<=0 OR s.last_billed_at IS NULL THEN
    RETURN NULL;
  END IF;

  SELECT id INTO v_wallet_id
  FROM androiddb_v0.coin_wallets
  WHERE rental_account_id=s.rental_account_id;

  IF v_wallet_id IS NULL THEN
    RETURN v_now;
  END IF;

  SELECT coalesce(sum(l.remaining_coins),0)
  INTO v_available
  FROM androiddb_v0.coin_lots l
  WHERE l.wallet_id=v_wallet_id
    AND l.remaining_coins>0
    AND l.expires_at>v_now;

  IF v_available<=0 THEN
    RETURN v_now;
  END IF;

  v_unbilled:=round(
    s.hourly_coin_units::numeric
    *greatest(0,extract(epoch FROM (v_now-s.last_billed_at)))/3600,8
  );

  IF v_unbilled>=v_available THEN
    RETURN v_now;
  END IF;

  v_cursor:=v_now;

  FOR lot_row IN
    WITH ordered_lots AS (
      SELECT
        l.expires_at,
        l.remaining_coins,
        coalesce(
          sum(l.remaining_coins) OVER (
            ORDER BY l.expires_at,l.created_at,l.id
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
          ),0
        ) AS prior_remaining
      FROM androiddb_v0.coin_lots l
      WHERE l.wallet_id=v_wallet_id
        AND l.remaining_coins>0
        AND l.expires_at>v_now
    )
    SELECT
      expires_at,
      greatest(
        0,
        remaining_coins-greatest(0,v_unbilled-prior_remaining)
      ) AS remaining_after_unbilled
    FROM ordered_lots
    WHERE remaining_coins>greatest(0,v_unbilled-prior_remaining)
    ORDER BY expires_at,prior_remaining
  LOOP
    IF lot_row.remaining_after_unbilled<=0 THEN
      CONTINUE;
    END IF;

    v_seconds_to_expiry:=greatest(
      0,extract(epoch FROM (lot_row.expires_at-v_cursor))
    );

    IF v_seconds_to_expiry<=0 THEN
      CONTINUE;
    END IF;

    v_seconds_to_spend:=
      lot_row.remaining_after_unbilled*3600/s.hourly_coin_units::numeric;

    IF v_seconds_to_spend<=v_seconds_to_expiry THEN
      RETURN v_cursor+
        make_interval(secs=>v_seconds_to_spend::double precision);
    END IF;

    -- FIFO lot was not fully consumed before its expiry. Its remainder expires;
    -- the next lot becomes spendable at this timestamp.
    v_cursor:=lot_row.expires_at;
  END LOOP;

  RETURN v_cursor;
END;
$function$;

REVOKE ALL ON FUNCTION private.androiddb_v0_coin_projected_end_at(uuid) FROM PUBLIC,stardesk_v0_runtime;

-- Global host projection: every renter sees the same PC status and the same
-- server-derived active-session start/duration/end estimate, without the
-- other renter's account or session identifiers.
DO $remote_projection$
DECLARE
  v_oid oid;
  v_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
BEGIN
  v_oid:=to_regprocedure('api.androiddb_v0_remote_dashboard(text)');
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_DASHBOARD_FUNCTION_MISSING';
  END IF;
  v_definition:=pg_get_functiondef(v_oid);
  v_rewritten:=v_definition;

  v_old:=$needle$'active_session',coalesce(d.stardesk_session_state,'unknown')='active'$needle$;
  v_new:=$replacement$
    'active_session',coalesce(d.stardesk_session_state,'unknown')='active',
    'active_coin_session',coalesce(active_pc_session.status='connected',false),
    'active_session_started_at',active_pc_session.connected_at,
    'active_session_duration_seconds',CASE
      WHEN active_pc_session.status='connected'
        THEN greatest(0,extract(epoch FROM (clock_timestamp()-active_pc_session.connected_at)))
      ELSE NULL END,
    'active_session_projected_end_at',CASE
      WHEN active_pc_session.status='connected'
        THEN private.androiddb_v0_coin_projected_end_at(active_pc_session.id)
      ELSE NULL END,
    'pending_session_status',CASE
      WHEN active_pc_session.status='requested' THEN 'requested' ELSE NULL END,
    'request_expires_at',CASE
      WHEN active_pc_session.status='requested' THEN active_pc_session.request_expires_at
      ELSE NULL END,
    'availability_reason',CASE
      WHEN NOT coalesce(pc.enabled,false) THEN 'PC_DISABLED'
      WHEN d.id IS NULL THEN 'AGENT_NOT_PAIRED'
      WHEN d.revoked_at IS NOT NULL THEN 'AGENT_REVOKED'
      WHEN NOT coalesce(d.status='online'
        AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds',false)
        THEN 'AGENT_OFFLINE'
      WHEN NOT coalesce(d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds',false)
        THEN 'AGENT_MONITOR_OFFLINE'
      WHEN coalesce(d.stardesk_session_state,'unknown')='active'
        OR coalesce(d.stardesk_session_active,false)
        OR active_pc_session.status='connected' THEN 'SESSION_ACTIVE'
      WHEN active_pc_session.status='requested' THEN 'RESERVATION_PENDING'
      WHEN coalesce(d.stardesk_session_state,'unknown')<>'idle' THEN 'SESSION_STATE_UNKNOWN'
      WHEN sp.status IS DISTINCT FROM 'captured' THEN 'STARDESK_PAIRING_NOT_CAPTURED'
      WHEN sp.invite_url_ciphertext IS NULL THEN 'STARDESK_INVITE_NOT_CAPTURED'
      WHEN pc.hourly_coin_units<=0 THEN 'TARIFF_NOT_CONFIGURED'
      ELSE 'READY'
    END
  $replacement$;

  IF position(v_old IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_DASHBOARD_HOST_MARKER_MISSING';
  END IF;
  v_rewritten:=replace(v_rewritten,v_old,v_new);

  v_old:=$needle$  LEFT JOIN androiddb_v0.stardesk_pairings sp ON sp.rental_pc_id=pc.id AND sp.org_id=pc.org_id$needle$;
  v_new:=$replacement$  LEFT JOIN LATERAL (
    SELECT rs.id,rs.status,rs.connected_at,rs.request_expires_at
    FROM androiddb_v0.coin_rental_sessions rs
    WHERE rs.rental_pc_id=pc.id
      AND rs.agent_device_id=d.id
      AND rs.status IN ('requested','connected')
    ORDER BY rs.requested_at DESC
    LIMIT 1
  ) active_pc_session ON TRUE
  LEFT JOIN androiddb_v0.stardesk_pairings sp ON sp.rental_pc_id=pc.id AND sp.org_id=pc.org_id$replacement$;

  IF position(v_old IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_DASHBOARD_LATERAL_MARKER_MISSING';
  END IF;
  v_rewritten:=replace(v_rewritten,v_old,v_new);

  v_old:=$needle$'debited_coins',active_row.debited_coin_units) END,$needle$;
  v_new:=$replacement$'debited_coins',active_row.debited_coin_units,
        'requested_at',active_row.requested_at,
        'request_expires_at',active_row.request_expires_at,
        'projected_end_at',CASE WHEN active_row.status='connected'
          THEN private.androiddb_v0_coin_projected_end_at(active_row.id) ELSE NULL END,
        'termination_status',active_row.termination_status,
        'termination_requested_at',active_row.termination_requested_at) END,$replacement$;

  IF position(v_old IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_DASHBOARD_ACTIVE_SESSION_MARKER_MISSING';
  END IF;
  v_rewritten:=replace(v_rewritten,v_old,v_new);

  EXECUTE v_rewritten;
END;
$remote_projection$;

-- Add expiry and projection fields to the authenticated per-account session read.
DO $session_status_output$
DECLARE
  v_oid oid;
  v_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
BEGIN
  v_oid:=to_regprocedure('api.androiddb_v0_remote_session_status(text)');
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_SESSION_STATUS_FUNCTION_MISSING';
  END IF;

  v_definition:=pg_get_functiondef(v_oid);
  v_old:=$needle$'end_reason',s.end_reason) END,$needle$;
  v_new:=$replacement$'end_reason',s.end_reason,
      'request_expires_at',s.request_expires_at,
      'projected_end_at',CASE WHEN s.status='connected'
        THEN private.androiddb_v0_coin_projected_end_at(s.id) ELSE NULL END,
      'termination_status',s.termination_status,
      'termination_requested_at',s.termination_requested_at) END,$replacement$;

  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_SESSION_STATUS_OUTPUT_MARKER_MISSING';
  END IF;

  v_rewritten:=replace(v_definition,v_old,v_new);
  EXECUTE v_rewritten;
END;
$session_status_output$;

-- The Remote reservation response must carry the server's exact 90-second expiry.
DO $request_expiry_output$
DECLARE
  v_oid oid;
  v_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
BEGIN
  v_oid:=to_regprocedure('api.androiddb_v0_remote_request_session(text,uuid,text)');
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_REQUEST_FUNCTION_MISSING';
  END IF;

  v_definition:=pg_get_functiondef(v_oid);
  v_old:=$needle$'coin_price_rupiah',v_coin_price_rupiah,'server_time',clock_timestamp())$needle$;
  v_new:=$replacement$'coin_price_rupiah',v_coin_price_rupiah,
      'request_expires_at',s.request_expires_at,
      'server_time',clock_timestamp())$replacement$;

  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_REQUEST_EXPIRY_OUTPUT_MARKER_MISSING';
  END IF;

  v_rewritten:=replace(v_definition,v_old,v_new);
  EXECUTE v_rewritten;
END;
$request_expiry_output$;

-- Server-issued Agent context lets the next Agent build resume its event sequence
-- and active session binding after a process/service restart.
CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_session_context(p_agent_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  c androiddb_v0.agent_stop_commands%ROWTYPE;
BEGIN
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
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
    'active_coin_session_id',d.active_coin_session_id,
    'host_state',coalesce(d.stardesk_session_state,'unknown'),
    'stop_session_required',c.id IS NOT NULL,
    'stop_command_id',c.id,
    'stop_reason',c.reason,
    'server_time',clock_timestamp()
  );
END;
$function$;

-- Durable stop polling. Polling does not consume the command; only a confirmed
-- stop acknowledgement changes its status.
CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_pending_stop(p_agent_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  c androiddb_v0.agent_stop_commands%ROWTYPE;
BEGIN
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  SELECT * INTO c
  FROM androiddb_v0.agent_stop_commands
  WHERE agent_device_id=d.id AND status='pending'
  ORDER BY requested_at
  LIMIT 1
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'ok',true,'stop_session_required',false,
      'last_session_event_seq',d.last_session_event_seq,
      'server_time',clock_timestamp()
    );
  END IF;

  UPDATE androiddb_v0.agent_stop_commands
  SET attempt_count=attempt_count+1,
      last_attempt_at=clock_timestamp(),
      updated_at=clock_timestamp()
  WHERE id=c.id
  RETURNING * INTO c;

  RETURN jsonb_build_object(
    'ok',true,'stop_session_required',true,
    'stop_command_id',c.id,'session_id',c.session_id,
    'reason',c.reason,'requested_at',c.requested_at,
    'attempt_count',c.attempt_count,
    'last_session_event_seq',d.last_session_event_seq,
    'server_time',clock_timestamp()
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_confirm_stop(
  p_agent_token text,
  p_command_id uuid,
  p_event_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','extensions','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  updated_d androiddb_v0.agent_devices%ROWTYPE;
  c androiddb_v0.agent_stop_commands%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  charge jsonb;
  remaining_sessions jsonb;
BEGIN
  IF p_command_id IS NULL OR p_event_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_STOP_ACK_INVALID';
  END IF;

  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  SELECT * INTO c
  FROM androiddb_v0.agent_stop_commands
  WHERE id=p_command_id AND agent_device_id=d.id
  FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok',true,'confirmed',false,'reason','STOP_COMMAND_NOT_FOUND');
  END IF;

  IF c.status='confirmed' THEN
    RETURN jsonb_build_object(
      'ok',true,'confirmed',true,'idempotent',true,
      'stop_command_id',c.id,'session_id',c.session_id,
      'host_state',coalesce(d.stardesk_session_state,'unknown')
    );
  END IF;
  IF c.status<>'pending' THEN
    RETURN jsonb_build_object('ok',true,'confirmed',false,'status',c.status);
  END IF;

  IF c.session_id IS NOT NULL THEN
    SELECT * INTO s
    FROM androiddb_v0.coin_rental_sessions
    WHERE id=c.session_id AND agent_device_id=d.id
    FOR UPDATE;
    IF NOT FOUND THEN
      RETURN jsonb_build_object(
        'ok',true,'confirmed',false,'reason','STOP_SESSION_NOT_FOUND',
        'stop_command_id',c.id
      );
    END IF;

    IF s.status='connected' THEN
      IF d.active_coin_session_id IS DISTINCT FROM s.id THEN
        RETURN jsonb_build_object(
          'ok',true,'confirmed',false,'reason','ACTIVE_SESSION_BINDING_MISMATCH',
          'stop_command_id',c.id,'session_id',s.id,
          'active_coin_session_id',d.active_coin_session_id,
          'host_state',coalesce(d.stardesk_session_state,'unknown')
        );
      END IF;

      -- Settle to server time only after Agent reports the desktop stream stopped.
      charge:=private.androiddb_v0_coin_rental_charge(
        s.id,p_event_id,clock_timestamp()
      );
      UPDATE androiddb_v0.coin_rental_sessions
      SET status=CASE WHEN status='connected' THEN 'ended' ELSE status END,
          ended_at=coalesce(ended_at,clock_timestamp()),
          end_reason=coalesce(end_reason,'stardesk_session_ended'),
          updated_at=clock_timestamp()
      WHERE id=s.id
      RETURNING * INTO s;
    END IF;
  END IF;

  -- A single Agent process represents one StarDesk host. Never confirm STOP
  -- while another connected Coin session remains on that host.
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'session_id',rs.id,'status',rs.status,'rental_account_id',rs.rental_account_id
  ) ORDER BY rs.connected_at),'[]'::jsonb)
  INTO remaining_sessions
  FROM androiddb_v0.coin_rental_sessions rs
  WHERE rs.agent_device_id=d.id
    AND rs.status='connected';

  IF jsonb_array_length(remaining_sessions)>0 THEN
    RETURN jsonb_build_object(
      'ok',true,'confirmed',false,'reason','ACTIVE_SESSION_REMAINS',
      'stop_command_id',c.id,'session_id',c.session_id,
      'active_coin_session_id',d.active_coin_session_id,
      'remaining_sessions',remaining_sessions,
      'host_state',coalesce(d.stardesk_session_state,'unknown')
    );
  END IF;

  -- A different non-null pointer may belong to a newer session. Do not clear it.
  IF d.active_coin_session_id IS NOT NULL
     AND d.active_coin_session_id IS DISTINCT FROM c.session_id THEN
    RETURN jsonb_build_object(
      'ok',true,'confirmed',false,'reason','ACTIVE_SESSION_BINDING_MISMATCH',
      'stop_command_id',c.id,'session_id',c.session_id,
      'active_coin_session_id',d.active_coin_session_id,
      'host_state',coalesce(d.stardesk_session_state,'unknown')
    );
  END IF;

  UPDATE androiddb_v0.agent_devices
  SET stardesk_session_active=false,
      stardesk_session_state='idle',
      last_stardesk_session_state_at=clock_timestamp(),
      active_coin_session_id=NULL,
      updated_at=clock_timestamp()
  WHERE id=d.id
    AND NOT EXISTS (
      SELECT 1 FROM androiddb_v0.coin_rental_sessions rs
      WHERE rs.agent_device_id=d.id AND rs.status='connected'
    )
    AND (
      active_coin_session_id IS NULL
      OR active_coin_session_id=c.session_id
    )
  RETURNING * INTO updated_d;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'ok',true,'confirmed',false,'reason','HOST_IDLE_NOT_CONFIRMED',
      'stop_command_id',c.id,'session_id',c.session_id,
      'active_coin_session_id',d.active_coin_session_id,
      'host_state',coalesce(d.stardesk_session_state,'unknown')
    );
  END IF;

  -- Only after positive host-state update do we mark the stop command as confirmed.
  UPDATE androiddb_v0.agent_stop_commands
  SET status='confirmed',
      confirmation_event_id=p_event_id,
      confirmed_at=coalesce(confirmed_at,clock_timestamp()),
      updated_at=clock_timestamp()
  WHERE id=c.id
  RETURNING * INTO c;

  IF c.session_id IS NOT NULL THEN
    UPDATE androiddb_v0.coin_rental_sessions
    SET termination_status='confirmed',
        termination_confirmed_at=coalesce(termination_confirmed_at,clock_timestamp()),
        updated_at=clock_timestamp()
    WHERE id=c.session_id
      AND agent_device_id=d.id
      AND status<>'connected';
  END IF;

  RETURN jsonb_build_object(
    'ok',true,'confirmed',true,'idempotent',false,
    'stop_command_id',c.id,'session_id',c.session_id,
    'settlement',charge,
    'host_state',updated_d.stardesk_session_state,
    'server_time',clock_timestamp()
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_stardesk_session_event_v2(
  p_agent_token text,
  p_event_type text,
  p_session_id uuid,
  p_event_seq bigint,
  p_event_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','extensions','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  receipt androiddb_v0.agent_session_event_receipts%ROWTYPE;
  command_id uuid;
  charge jsonb;
  v_wallet_id uuid;
  v_available numeric(28,8);
  v_account_status text;
  v_billing_until timestamptz;
  v_end_reason text;
  event_name text:=lower(btrim(coalesce(p_event_type,'')));
  result jsonb;
BEGIN
  IF event_name NOT IN ('connected','ended','monitor_lost')
     OR p_event_id IS NULL OR p_event_seq IS NULL OR p_event_seq<=0 THEN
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

  SELECT * INTO receipt
  FROM androiddb_v0.agent_session_event_receipts
  WHERE agent_device_id=d.id AND event_id=p_event_id;
  IF FOUND THEN
    RETURN jsonb_set(receipt.result,'{idempotent}','true'::jsonb,true);
  END IF;

  IF p_event_seq<=d.last_session_event_seq THEN
    RETURN jsonb_build_object(
      'ok',true,'ignored',true,'reason','STALE_EVENT_SEQUENCE',
      'last_session_event_seq',d.last_session_event_seq,
      'event_seq',p_event_seq,'host_state',coalesce(d.stardesk_session_state,'unknown')
    );
  END IF;

  IF event_name='connected' THEN
    IF d.last_ui_monitor_at IS NULL
       OR d.last_ui_monitor_at<=clock_timestamp()-interval '45 seconds' THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_MONITOR_OFFLINE';
    END IF;

    IF p_session_id IS NULL THEN
      command_id:=private.androiddb_v0_enqueue_agent_stop(
        d.id,d.active_coin_session_id,'unreserved_connection',
        jsonb_build_object('reason','NO_SESSION_ID','event_id',p_event_id,'event_seq',p_event_seq)
      );
      UPDATE androiddb_v0.agent_devices
      SET stardesk_session_active=false,
          stardesk_session_state='unknown',
          last_stardesk_session_state_at=clock_timestamp(),
          last_session_event_seq=p_event_seq,
          updated_at=clock_timestamp()
      WHERE id=d.id;

      result:=jsonb_build_object(
        'ok',true,'ignored',true,'stop_session_required',true,
        'stop_command_id',command_id,'reason','NO_PENDING_REQUEST',
        'status','unreserved','host_state','unknown',
        'last_session_event_seq',p_event_seq
      );
    ELSE
      SELECT * INTO s
      FROM androiddb_v0.coin_rental_sessions
      WHERE id=p_session_id
        AND agent_device_id=d.id
        AND rental_pc_id=d.rental_pc_id
      FOR UPDATE;

      IF NOT FOUND OR s.status<>'requested'
         OR s.request_expires_at<=clock_timestamp() THEN
        -- An active same-session replay is harmless; any other unmatched
        -- connection is fail-closed and receives a durable stop command.
        IF FOUND AND s.status='connected'
           AND d.active_coin_session_id=s.id THEN
          result:=jsonb_build_object(
            'ok',true,'idempotent',true,'session_id',s.id,
            'status','connected','host_state','active',
            'last_session_event_seq',p_event_seq
          );
          UPDATE androiddb_v0.agent_devices
          SET last_session_event_seq=p_event_seq,updated_at=clock_timestamp()
          WHERE id=d.id;
        ELSE
          command_id:=private.androiddb_v0_enqueue_agent_stop(
            d.id,d.active_coin_session_id,'unreserved_connection',
            jsonb_build_object(
              'reason','SESSION_RESERVATION_MISMATCH',
              'requested_session_id',p_session_id,
              'event_id',p_event_id,'event_seq',p_event_seq
            )
          );
          UPDATE androiddb_v0.agent_devices
          SET stardesk_session_active=false,
              stardesk_session_state='unknown',
              last_stardesk_session_state_at=clock_timestamp(),
              last_session_event_seq=p_event_seq,
              updated_at=clock_timestamp()
          WHERE id=d.id;

          result:=jsonb_build_object(
            'ok',true,'ignored',true,'stop_session_required',true,
            'stop_command_id',command_id,'reason','NO_PENDING_REQUEST',
            'status','unreserved','host_state','unknown',
            'last_session_event_seq',p_event_seq
          );
        END IF;
      ELSE
        -- A reservation is not a billing guarantee. Revalidate the account and
        -- expire the wallet lots at the exact CONNECTED boundary. A reservation
        -- whose balance expired while the popup was open must never start a free stream.
        SELECT status INTO v_account_status
        FROM androiddb_v0.rental_accounts
        WHERE id=s.rental_account_id;

        INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
        VALUES(s.rental_account_id)
        ON CONFLICT(rental_account_id) DO NOTHING;

        SELECT id INTO v_wallet_id
        FROM androiddb_v0.coin_wallets
        WHERE rental_account_id=s.rental_account_id
        FOR UPDATE;

        v_available:=private.androiddb_v0_expire_wallet(v_wallet_id);

        IF coalesce(v_account_status,'')<>'active' OR coalesce(v_available,0)<=0 THEN
          UPDATE androiddb_v0.coin_rental_sessions
          SET status='failed',
              ended_at=clock_timestamp(),
              end_reason=CASE
                WHEN coalesce(v_account_status,'')<>'active' THEN 'rental_disabled_before_connect'
                ELSE 'coin_exhausted_before_connect' END,
              termination_status='pending',
              termination_requested_at=clock_timestamp(),
              last_agent_event_seq=p_event_seq,
              updated_at=clock_timestamp()
          WHERE id=s.id
          RETURNING * INTO s;

          command_id:=private.androiddb_v0_enqueue_agent_stop(
            d.id,s.id,
            CASE WHEN coalesce(v_account_status,'')<>'active'
              THEN 'unreserved_connection' ELSE 'coin_exhausted' END,
            jsonb_build_object(
              'reason','RESERVATION_REVALIDATION_FAILED',
              'account_status',v_account_status,
              'available_coin',coalesce(v_available,0),
              'event_id',p_event_id,'event_seq',p_event_seq
            )
          );

          UPDATE androiddb_v0.coin_rental_sessions
          SET stop_command_id=command_id
          WHERE id=s.id;

          UPDATE androiddb_v0.agent_devices
          SET stardesk_session_active=false,
              stardesk_session_state='unknown',
              active_coin_session_id=NULL,
              last_stardesk_session_state_at=clock_timestamp(),
              last_session_event_seq=p_event_seq,
              updated_at=clock_timestamp()
          WHERE id=d.id;

          result:=jsonb_build_object(
            'ok',true,'ignored',true,'stop_session_required',true,
            'stop_command_id',command_id,'session_id',s.id,
            'status','failed','reason','RESERVATION_REVALIDATION_FAILED',
            'host_state','unknown','available_coin',coalesce(v_available,0),
            'last_session_event_seq',p_event_seq
          );
        ELSE
          UPDATE androiddb_v0.coin_rental_sessions
          SET status='connected',
              connected_at=clock_timestamp(),
              last_billed_at=clock_timestamp(),
              last_agent_event_seq=p_event_seq,
              updated_at=clock_timestamp()
          WHERE id=s.id
          RETURNING * INTO s;

          UPDATE androiddb_v0.agent_devices
          SET stardesk_session_active=true,
              stardesk_session_state='active',
              active_coin_session_id=s.id,
              last_stardesk_session_state_at=clock_timestamp(),
              last_session_event_seq=p_event_seq,
              updated_at=clock_timestamp()
          WHERE id=d.id;

          result:=jsonb_build_object(
            'ok',true,'idempotent',false,'session_id',s.id,
            'status','connected','started_at',s.connected_at,
            'hourly_coin_units',s.hourly_coin_units,
            'last_session_event_seq',p_event_seq,'host_state','active'
          );
        END IF;
      END IF;
    END IF;

  ELSE
    IF p_session_id IS NULL THEN
      UPDATE androiddb_v0.agent_devices
      SET last_session_event_seq=p_event_seq,updated_at=clock_timestamp()
      WHERE id=d.id;

      result:=jsonb_build_object(
        'ok',true,'ignored',true,'reason','SESSION_ID_REQUIRED_FOR_END_EVENT',
        'last_session_event_seq',p_event_seq,
        'host_state',coalesce(d.stardesk_session_state,'unknown')
      );
    ELSE
      SELECT * INTO s
      FROM androiddb_v0.coin_rental_sessions
      WHERE id=p_session_id AND agent_device_id=d.id
      FOR UPDATE;

      IF NOT FOUND OR d.active_coin_session_id IS DISTINCT FROM p_session_id THEN
        UPDATE androiddb_v0.agent_devices
        SET last_session_event_seq=p_event_seq,updated_at=clock_timestamp()
        WHERE id=d.id;

        result:=jsonb_build_object(
          'ok',true,'ignored',true,'reason','STALE_SESSION_EVENT',
          'session_id',p_session_id,
          'active_coin_session_id',d.active_coin_session_id,
          'last_session_event_seq',p_event_seq,
          'host_state',coalesce(d.stardesk_session_state,'unknown')
        );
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
      ELSE
        -- ENDED is positive Agent evidence that the StarDesk desktop process
        -- has stopped, so it also confirms any previously queued Stop command.
        IF s.status='connected' THEN
          charge:=private.androiddb_v0_coin_rental_charge(
            s.id,p_event_id,clock_timestamp()
          );
          UPDATE androiddb_v0.coin_rental_sessions
          SET status=CASE WHEN status='connected' THEN 'ended' ELSE status END,
              ended_at=coalesce(ended_at,clock_timestamp()),
              end_reason=coalesce(end_reason,'stardesk_session_ended'),
              termination_status='confirmed',
              termination_confirmed_at=coalesce(termination_confirmed_at,clock_timestamp()),
              last_agent_event_seq=p_event_seq,
              updated_at=clock_timestamp()
          WHERE id=s.id
          RETURNING * INTO s;
        ELSE
          UPDATE androiddb_v0.coin_rental_sessions
          SET termination_status='confirmed',
              termination_confirmed_at=coalesce(termination_confirmed_at,clock_timestamp()),
              last_agent_event_seq=p_event_seq,
              updated_at=clock_timestamp()
          WHERE id=s.id
          RETURNING * INTO s;
        END IF;

        UPDATE androiddb_v0.agent_stop_commands
        SET status='confirmed',
            confirmed_at=coalesce(confirmed_at,clock_timestamp()),
            updated_at=clock_timestamp()
        WHERE agent_device_id=d.id
          AND session_id=s.id
          AND status='pending';

        UPDATE androiddb_v0.agent_devices
        SET stardesk_session_active=false,
            stardesk_session_state='idle',
            active_coin_session_id=NULL,
            last_stardesk_session_state_at=clock_timestamp(),
            last_session_event_seq=p_event_seq,
            updated_at=clock_timestamp()
        WHERE id=d.id AND active_coin_session_id=s.id;

        result:=jsonb_build_object(
          'ok',true,'idempotent',false,'active',false,
          'session_id',s.id,'status','ended',
          'end_reason',s.end_reason,'settlement',charge,
          'host_state','idle','termination_status','confirmed',
          'last_session_event_seq',p_event_seq
        );
      END IF;
    END IF;
  END IF;

  INSERT INTO androiddb_v0.agent_session_event_receipts(
    agent_device_id,event_id,event_seq,session_id,event_type,result
  ) VALUES(
    d.id,p_event_id,p_event_seq,p_session_id,event_name,result
  );

  RETURN result;
END;
$function$;

-- Compatibility wrapper for Agent versions that do not yet send session_id/seq.
-- It derives the current pending/active session from DB, then delegates to v2.
-- The next Agent build will call v2 directly and remove this compatibility path.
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
  v_session_id uuid;
  v_event_seq bigint;
BEGIN
  IF lower(btrim(coalesce(p_event_type,''))) NOT IN ('connected','ended','monitor_lost')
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

  IF lower(btrim(p_event_type))='connected' THEN
    SELECT id INTO v_session_id
    FROM androiddb_v0.coin_rental_sessions
    WHERE rental_pc_id=d.rental_pc_id
      AND agent_device_id=d.id
      AND status='requested'
      AND request_expires_at>clock_timestamp()
    ORDER BY requested_at DESC
    LIMIT 1;
  ELSE
    v_session_id:=d.active_coin_session_id;
  END IF;

  v_event_seq:=d.last_session_event_seq+1;

  RETURN api.androiddb_v0_agent_stardesk_session_event_v2(
    p_agent_token,lower(btrim(p_event_type)),v_session_id,v_event_seq,p_event_id
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_session_context(p_agent_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  c androiddb_v0.agent_stop_commands%ROWTYPE;
BEGIN
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  SELECT * INTO c
  FROM androiddb_v0.agent_stop_commands
  WHERE agent_device_id=d.id AND status='pending'
  ORDER BY requested_at
  LIMIT 1;

  RETURN jsonb_build_object(
    'ok',true,'agent_device_id',d.id,
    'last_session_event_seq',d.last_session_event_seq,
    'active_coin_session_id',d.active_coin_session_id,
    'host_state',coalesce(d.stardesk_session_state,'unknown'),
    'stop_session_required',c.id IS NOT NULL,
    'stop_command_id',c.id,'stop_reason',c.reason,
    'server_time',clock_timestamp()
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_pending_stop(p_agent_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  c androiddb_v0.agent_stop_commands%ROWTYPE;
BEGIN
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  SELECT * INTO c
  FROM androiddb_v0.agent_stop_commands
  WHERE agent_device_id=d.id AND status='pending'
  ORDER BY requested_at
  LIMIT 1
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'ok',true,'stop_session_required',false,
      'last_session_event_seq',d.last_session_event_seq,
      'server_time',clock_timestamp()
    );
  END IF;

  UPDATE androiddb_v0.agent_stop_commands
  SET attempt_count=attempt_count+1,
      last_attempt_at=clock_timestamp(),updated_at=clock_timestamp()
  WHERE id=c.id
  RETURNING * INTO c;

  RETURN jsonb_build_object(
    'ok',true,'stop_session_required',true,
    'stop_command_id',c.id,'session_id',c.session_id,
    'reason',c.reason,'requested_at',c.requested_at,
    'attempt_count',c.attempt_count,
    'last_session_event_seq',d.last_session_event_seq,
    'server_time',clock_timestamp()
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_confirm_stop(
  p_agent_token text,p_command_id uuid,p_event_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  c androiddb_v0.agent_stop_commands%ROWTYPE;
BEGIN
  IF p_command_id IS NULL OR p_event_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_STOP_ACK_INVALID';
  END IF;

  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  SELECT * INTO c
  FROM androiddb_v0.agent_stop_commands
  WHERE id=p_command_id AND agent_device_id=d.id
  FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok',true,'confirmed',false,'reason','STOP_COMMAND_NOT_FOUND');
  END IF;

  IF c.status='confirmed' THEN
    RETURN jsonb_build_object(
      'ok',true,'confirmed',true,'idempotent',true,
      'stop_command_id',c.id,'session_id',c.session_id,
      'host_state',coalesce(d.stardesk_session_state,'unknown')
    );
  END IF;

  IF c.status<>'pending' THEN
    RETURN jsonb_build_object('ok',true,'confirmed',false,'status',c.status);
  END IF;

  UPDATE androiddb_v0.agent_stop_commands
  SET status='confirmed',
      confirmation_event_id=p_event_id,
      confirmed_at=clock_timestamp(),updated_at=clock_timestamp()
  WHERE id=c.id;

  IF c.session_id IS NOT NULL THEN
    UPDATE androiddb_v0.coin_rental_sessions
    SET termination_status='confirmed',
        termination_confirmed_at=coalesce(termination_confirmed_at,clock_timestamp()),
        updated_at=clock_timestamp()
    WHERE id=c.session_id AND agent_device_id=d.id;
  END IF;

  UPDATE androiddb_v0.agent_devices
  SET stardesk_session_active=false,
      stardesk_session_state='idle',
      last_stardesk_session_state_at=clock_timestamp(),
      active_coin_session_id=CASE
        WHEN active_coin_session_id IS NOT DISTINCT FROM c.session_id THEN NULL
        ELSE active_coin_session_id END,
      updated_at=clock_timestamp()
  WHERE id=d.id
    AND (
      (c.session_id IS NOT NULL AND active_coin_session_id=c.session_id)
      OR (
        c.session_id IS NULL
        AND active_coin_session_id IS NULL
        AND NOT EXISTS (
          SELECT 1 FROM androiddb_v0.coin_rental_sessions rs
          WHERE rs.agent_device_id=d.id AND rs.status='connected'
        )
      )
    )
  RETURNING * INTO d;

  RETURN jsonb_build_object(
    'ok',true,'confirmed',true,'idempotent',false,
    'stop_command_id',c.id,'session_id',c.session_id,
    'host_state',coalesce(d.stardesk_session_state,'unknown'),
    'server_time',clock_timestamp()
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_stardesk_session_event(text,text,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_session_context(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_pending_stop(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_confirm_stop(text,uuid,uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_stardesk_session_event(text,text,uuid) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_session_context(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_pending_stop(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_confirm_stop(text,uuid,uuid) TO stardesk_v0_runtime;

UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_040_remote_coin_session_safety',
    source_ref='REMOTE_COIN_SESSION_SAFETY_040'
WHERE singleton
  AND runtime_role='stardesk_v0_runtime'
  AND api_login_role='stardesk_v0_login';

COMMIT;
