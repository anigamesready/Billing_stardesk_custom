-- StarDesk Custom 049: authenticated Android WoL multi-relay and explicit PC binding.
-- Additive only. This migration stays inside the isolated androiddb_v0 domain.
BEGIN;

CREATE TABLE IF NOT EXISTS androiddb_v0.wol_relays (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  relay_name text NOT NULL CHECK (length(btrim(relay_name)) BETWEEN 1 AND 100),
  installation_id text NOT NULL CHECK (length(btrim(installation_id)) BETWEEN 8 AND 128),
  token_hash text NOT NULL UNIQUE CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  app_version text NOT NULL DEFAULT '',
  model text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'offline' CHECK (status IN ('online','offline','revoked')),
  last_seen_at timestamptz,
  battery_percent integer CHECK (battery_percent BETWEEN 0 AND 100),
  battery_temp_c numeric(5,2),
  charging boolean,
  last_packet_at timestamptz,
  last_error text,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (org_id, installation_id)
);

CREATE TABLE IF NOT EXISTS androiddb_v0.wol_relay_enrollments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  code_hash text NOT NULL UNIQUE CHECK (code_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS androiddb_v0.wol_relay_pair_codes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  relay_id uuid NOT NULL REFERENCES androiddb_v0.wol_relays(id) ON DELETE CASCADE,
  code_hash text NOT NULL UNIQUE CHECK (code_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS androiddb_v0.wol_relay_commands (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  relay_id uuid NOT NULL REFERENCES androiddb_v0.wol_relays(id) ON DELETE RESTRICT,
  rental_pc_id uuid NOT NULL REFERENCES androiddb_v0.rental_pcs(id) ON DELETE CASCADE,
  target_mac text NOT NULL CHECK (target_mac ~ '^([0-9A-F]{2}:){5}[0-9A-F]{2}$'),
  broadcast_address inet NOT NULL,
  udp_port integer NOT NULL DEFAULT 9 CHECK (udp_port BETWEEN 1 AND 65535),
  target_device_name text NOT NULL,
  status text NOT NULL DEFAULT 'queued'
    CHECK (status IN ('queued','delivered','packet_sent','failed','expired')),
  expires_at timestamptz NOT NULL,
  created_by uuid,
  delivered_at timestamptz,
  packet_sent_at timestamptz,
  result jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS androiddb_v0.wol_relay_binding_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  rental_pc_id uuid NOT NULL REFERENCES androiddb_v0.rental_pcs(id) ON DELETE CASCADE,
  previous_relay_id uuid,
  relay_id uuid,
  actor_family text NOT NULL CHECK (actor_family IN ('agent','admin','relay')),
  actor_id text NOT NULL,
  event_name text NOT NULL CHECK (event_name IN ('paired','rebound','unpaired','relay_revoked')),
  created_at timestamptz NOT NULL DEFAULT now(),
  payload jsonb NOT NULL DEFAULT '{}'::jsonb
);

ALTER TABLE androiddb_v0.rental_pcs
  ADD COLUMN IF NOT EXISTS wol_relay_id uuid REFERENCES androiddb_v0.wol_relays(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS wol_mac_address text,
  ADD COLUMN IF NOT EXISTS wol_broadcast_address inet,
  ADD COLUMN IF NOT EXISTS wol_udp_port integer NOT NULL DEFAULT 9,
  ADD COLUMN IF NOT EXISTS wol_network_updated_at timestamptz;

-- One physical relay installation must serve exactly one PC. A PC itself stores
-- exactly one selected relay in rental_pcs.wol_relay_id.
CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_wol_relay_one_pc_uq
  ON androiddb_v0.rental_pcs(wol_relay_id)
  WHERE wol_relay_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS androiddb_v0_wol_relays_org_seen_idx
  ON androiddb_v0.wol_relays(org_id,last_seen_at DESC) WHERE revoked_at IS NULL;
CREATE INDEX IF NOT EXISTS androiddb_v0_wol_pair_codes_pending_idx
  ON androiddb_v0.wol_relay_pair_codes(relay_id,expires_at) WHERE used_at IS NULL;
CREATE INDEX IF NOT EXISTS androiddb_v0_wol_commands_queue_idx
  ON androiddb_v0.wol_relay_commands(relay_id,status,created_at)
  WHERE status IN ('queued','delivered');
CREATE INDEX IF NOT EXISTS androiddb_v0_wol_commands_pc_recent_idx
  ON androiddb_v0.wol_relay_commands(rental_pc_id,created_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_wol_pc_relay_idx
  ON androiddb_v0.rental_pcs(wol_relay_id) WHERE wol_relay_id IS NOT NULL;

ALTER TABLE androiddb_v0.wol_relays ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.wol_relay_enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.wol_relay_pair_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.wol_relay_commands ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.wol_relay_binding_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE androiddb_v0.wol_relays,androiddb_v0.wol_relay_enrollments,
  androiddb_v0.wol_relay_pair_codes,androiddb_v0.wol_relay_commands,
  androiddb_v0.wol_relay_binding_events FROM PUBLIC,stardesk_v0_runtime;

-- Owner creates a one-time 12-hex-digit enrollment code.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_wol_create_enrollment(p_session_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','extensions','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; v_code text; v_expires timestamptz:=now()+interval '10 minutes';
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  v_code:=upper(encode(extensions.gen_random_bytes(6),'hex'));
  INSERT INTO androiddb_v0.wol_relay_enrollments(org_id,code_hash,expires_at,created_by)
  VALUES(a.org_id,encode(extensions.digest(convert_to(v_code,'UTF8'),'sha256'),'hex'),v_expires,a.auth_user_id);
  RETURN jsonb_build_object('ok',true,'code',v_code,'expires_at',v_expires);
END;
$function$;

-- Relay enrollment consumes an Owner code and rotates the bearer token even when
-- the same installation is being re-enrolled after a prior explicit revoke.
CREATE OR REPLACE FUNCTION api.androiddb_v0_wol_relay_register(
  p_enrollment_code text,p_relay_name text,p_installation_id text,p_app_version text,p_model text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE v_org uuid; v_token text; v_relay_id uuid; v_name text;
BEGIN
  IF length(btrim(coalesce(p_installation_id,'')))<8 OR length(btrim(p_installation_id))>128 THEN
    RAISE EXCEPTION 'INVALID_WOL_RELAY_INSTALLATION_ID';
  END IF;
  IF length(btrim(coalesce(p_enrollment_code,'')))<>12 OR upper(btrim(p_enrollment_code)) !~ '^[A-F0-9]{12}$' THEN
    RAISE EXCEPTION 'WOL_RELAY_ENROLLMENT_INVALID';
  END IF;
  v_name:=left(coalesce(nullif(btrim(p_relay_name),''),'Ani WoL Relay'),100);
  UPDATE androiddb_v0.wol_relay_enrollments SET used_at=now()
   WHERE code_hash=encode(extensions.digest(convert_to(upper(btrim(p_enrollment_code)),'UTF8'),'sha256'),'hex')
     AND used_at IS NULL AND expires_at>now()
   RETURNING org_id INTO v_org;
  IF v_org IS NULL THEN RAISE EXCEPTION 'WOL_RELAY_ENROLLMENT_INVALID'; END IF;
  v_token:=encode(extensions.gen_random_bytes(32),'hex');
  INSERT INTO androiddb_v0.wol_relays(
    org_id,relay_name,installation_id,token_hash,app_version,model,status,last_seen_at
  ) VALUES (
    v_org,v_name,btrim(p_installation_id),
    encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex'),
    left(coalesce(p_app_version,''),64),left(coalesce(p_model,''),100),'online',now()
  )
  ON CONFLICT(org_id,installation_id) DO UPDATE SET
    relay_name=EXCLUDED.relay_name,token_hash=EXCLUDED.token_hash,
    app_version=EXCLUDED.app_version,model=EXCLUDED.model,status='online',
    last_seen_at=now(),revoked_at=NULL,last_error=NULL,updated_at=now()
  RETURNING id INTO v_relay_id;
  RETURN jsonb_build_object('ok',true,'relay_id',v_relay_id,'relay_token',v_token,'relay_name',v_name);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_wol_relay_create_pairing_code(p_relay_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE r androiddb_v0.wol_relays%ROWTYPE; v_code text; v_expires timestamptz:=now()+interval '10 minutes';
BEGIN
  SELECT * INTO r FROM androiddb_v0.wol_relays
   WHERE token_hash=encode(extensions.digest(convert_to(p_relay_token,'UTF8'),'sha256'),'hex')
     AND revoked_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVALID_WOL_RELAY_TOKEN'; END IF;
  UPDATE androiddb_v0.wol_relay_pair_codes SET used_at=now()
   WHERE relay_id=r.id AND used_at IS NULL;
  v_code:=upper(encode(extensions.gen_random_bytes(4),'hex'));
  INSERT INTO androiddb_v0.wol_relay_pair_codes(org_id,relay_id,code_hash,expires_at)
  VALUES(r.org_id,r.id,encode(extensions.digest(convert_to(v_code,'UTF8'),'sha256'),'hex'),v_expires);
  RETURN jsonb_build_object('ok',true,'code',v_code,'expires_at',v_expires);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_pair_wol_relay(p_agent_token text,p_pair_code text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE d androiddb_v0.agent_devices%ROWTYPE; pc androiddb_v0.rental_pcs%ROWTYPE;
  c androiddb_v0.wol_relay_pair_codes%ROWTYPE; r androiddb_v0.wol_relays%ROWTYPE;
  v_previous uuid; v_event text;
BEGIN
  IF coalesce(p_pair_code,'') !~ '^[A-Fa-f0-9]{8}$' THEN RAISE EXCEPTION 'WOL_RELAY_PAIR_CODE_INVALID'; END IF;
  SELECT * INTO d FROM androiddb_v0.agent_devices
   WHERE agent_token_hash=encode(extensions.digest(convert_to(p_agent_token,'UTF8'),'sha256'),'hex')
     AND revoked_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED'; END IF;
  SELECT * INTO pc FROM androiddb_v0.rental_pcs
   WHERE id=d.rental_pc_id AND org_id=d.org_id AND enabled IS TRUE FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_NOT_AVAILABLE'; END IF;
  SELECT * INTO c FROM androiddb_v0.wol_relay_pair_codes
   WHERE code_hash=encode(extensions.digest(convert_to(upper(btrim(p_pair_code)),'UTF8'),'sha256'),'hex')
     AND org_id=d.org_id AND used_at IS NULL AND expires_at>now()
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'WOL_RELAY_PAIR_CODE_INVALID_OR_EXPIRED'; END IF;
  SELECT * INTO r FROM androiddb_v0.wol_relays
   WHERE id=c.relay_id AND org_id=d.org_id AND revoked_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'WOL_RELAY_NOT_AVAILABLE'; END IF;
  IF EXISTS (
    SELECT 1 FROM androiddb_v0.rental_pcs
    WHERE wol_relay_id=r.id AND id<>pc.id
  ) THEN
    RAISE EXCEPTION 'WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC';
  END IF;
  v_previous:=pc.wol_relay_id;
  v_event:=CASE WHEN v_previous IS NULL THEN 'paired'
                WHEN v_previous=c.relay_id THEN 'paired' ELSE 'rebound' END;
  UPDATE androiddb_v0.rental_pcs SET wol_relay_id=r.id,updated_at=now()
   WHERE id=pc.id;
  UPDATE androiddb_v0.wol_relay_pair_codes SET used_at=now() WHERE id=c.id;
  INSERT INTO androiddb_v0.wol_relay_binding_events(
    org_id,rental_pc_id,previous_relay_id,relay_id,actor_family,actor_id,event_name,payload
  ) VALUES(d.org_id,pc.id,v_previous,r.id,'agent',d.id::text,v_event,
    jsonb_build_object('relay_name',r.relay_name,'relay_installation_id',r.installation_id));
  INSERT INTO androiddb_v0.audit_events(org_id,actor_family,actor_id,event_name,target_id,payload)
  VALUES(d.org_id,'agent',d.id::text,'pc_wol_relay_paired',pc.id::text,
    jsonb_build_object('relay_id',r.id,'previous_relay_id',v_previous,'relay_name',r.relay_name));
  RETURN jsonb_build_object('ok',true,'paired',true,'rental_pc_id',pc.id,
    'relay_id',r.id,'relay_name',r.relay_name,'relay_status',r.status);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_unpair_wol_relay(p_agent_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE d androiddb_v0.agent_devices%ROWTYPE; pc androiddb_v0.rental_pcs%ROWTYPE; v_previous uuid;
BEGIN
  SELECT * INTO d FROM androiddb_v0.agent_devices
   WHERE agent_token_hash=encode(extensions.digest(convert_to(p_agent_token,'UTF8'),'sha256'),'hex')
     AND revoked_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED'; END IF;
  SELECT * INTO pc FROM androiddb_v0.rental_pcs WHERE id=d.rental_pc_id AND org_id=d.org_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_NOT_FOUND'; END IF;
  v_previous:=pc.wol_relay_id;
  IF v_previous IS NOT NULL THEN
    UPDATE androiddb_v0.rental_pcs SET wol_relay_id=NULL,updated_at=now() WHERE id=pc.id;
    INSERT INTO androiddb_v0.wol_relay_binding_events(
      org_id,rental_pc_id,previous_relay_id,relay_id,actor_family,actor_id,event_name
    ) VALUES(d.org_id,pc.id,v_previous,NULL,'agent',d.id::text,'unpaired');
    INSERT INTO androiddb_v0.audit_events(org_id,actor_family,actor_id,event_name,target_id,payload)
    VALUES(d.org_id,'agent',d.id::text,'pc_wol_relay_unpaired',pc.id::text,jsonb_build_object('relay_id',v_previous));
  END IF;
  RETURN jsonb_build_object('ok',true,'unpaired',true,'previous_relay_id',v_previous);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_wol_relay_status(p_agent_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE d androiddb_v0.agent_devices%ROWTYPE; pc androiddb_v0.rental_pcs%ROWTYPE; r androiddb_v0.wol_relays%ROWTYPE;
BEGIN
  SELECT * INTO d FROM androiddb_v0.agent_devices
   WHERE agent_token_hash=encode(extensions.digest(convert_to(p_agent_token,'UTF8'),'sha256'),'hex')
     AND revoked_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED'; END IF;
  SELECT * INTO pc FROM androiddb_v0.rental_pcs WHERE id=d.rental_pc_id AND org_id=d.org_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_NOT_FOUND'; END IF;
  IF pc.wol_relay_id IS NULL THEN RETURN jsonb_build_object('ok',true,'paired',false); END IF;
  SELECT * INTO r FROM androiddb_v0.wol_relays WHERE id=pc.wol_relay_id;
  RETURN jsonb_build_object('ok',true,'paired',true,'relay_id',r.id,'relay_name',r.relay_name,
    'relay_status',CASE WHEN r.revoked_at IS NOT NULL THEN 'revoked'
      WHEN r.last_seen_at>now()-interval '90 seconds' THEN 'online' ELSE 'offline' END,
    'last_seen_at',r.last_seen_at,'pc_mac_address',pc.wol_mac_address,
    'pc_broadcast_address',CASE WHEN pc.wol_broadcast_address IS NULL THEN NULL ELSE host(pc.wol_broadcast_address) END);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_update_wol_network(
  p_agent_token text,p_mac_address text,p_broadcast_address inet,p_udp_port integer DEFAULT 9
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE d androiddb_v0.agent_devices%ROWTYPE; v_mac text:=upper(btrim(coalesce(p_mac_address,'')));
BEGIN
  IF v_mac !~ '^([0-9A-F]{2}:){5}[0-9A-F]{2}$'
     OR v_mac IN ('00:00:00:00:00:00','FF:FF:FF:FF:FF:FF')
     OR (get_byte(decode(replace(v_mac,':',''),'hex'),0)&1)=1
     OR p_broadcast_address IS NULL OR family(p_broadcast_address)<>4
     OR NOT (p_broadcast_address <<= inet '10.0.0.0/8'
          OR p_broadcast_address <<= inet '172.16.0.0/12'
          OR p_broadcast_address <<= inet '192.168.0.0/16')
     OR p_udp_port NOT BETWEEN 1 AND 65535 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_WOL_NETWORK_INVALID';
  END IF;
  SELECT * INTO d FROM androiddb_v0.agent_devices
   WHERE agent_token_hash=encode(extensions.digest(convert_to(p_agent_token,'UTF8'),'sha256'),'hex')
     AND revoked_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED'; END IF;
  UPDATE androiddb_v0.rental_pcs SET wol_mac_address=v_mac,
    wol_broadcast_address=p_broadcast_address,wol_udp_port=p_udp_port,
    wol_network_updated_at=now(),updated_at=now()
  WHERE id=d.rental_pc_id AND org_id=d.org_id;
  RETURN jsonb_build_object('ok',true,'updated',true,'mac_address',v_mac,
    'broadcast_address',host(p_broadcast_address),'udp_port',p_udp_port,'updated_at',now());
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_wol_relays(p_session_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; v_relays jsonb;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT coalesce(jsonb_agg(x.item ORDER BY x.last_seen DESC NULLS LAST,x.relay_name),'[]'::jsonb)
  INTO v_relays
  FROM (
    SELECT r.last_seen_at AS last_seen,r.relay_name,
      jsonb_build_object('relay_id',r.id,'relay_name',r.relay_name,
        'status',CASE WHEN r.revoked_at IS NOT NULL THEN 'revoked'
          WHEN r.last_seen_at>now()-interval '90 seconds' THEN 'online' ELSE 'offline' END,
        'app_version',r.app_version,'model',r.model,'last_seen_at',r.last_seen_at,
        'battery_percent',r.battery_percent,'battery_temp_c',r.battery_temp_c,'charging',r.charging,
        'last_packet_at',r.last_packet_at,'last_error',r.last_error,
        'paired_pcs',(SELECT coalesce(jsonb_agg(jsonb_build_object('rental_pc_id',pc.id,
          'display_name',pc.display_name,'mac_address',pc.wol_mac_address) ORDER BY pc.display_name),'[]'::jsonb)
          FROM androiddb_v0.rental_pcs pc WHERE pc.wol_relay_id=r.id AND pc.org_id=a.org_id)
      ) AS item
    FROM androiddb_v0.wol_relays r WHERE r.org_id=a.org_id
  ) x;
  RETURN jsonb_build_object('ok',true,'relays',v_relays);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_wol_revoke(p_session_token text,p_relay_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; r androiddb_v0.wol_relays%ROWTYPE; n integer;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO r FROM androiddb_v0.wol_relays WHERE id=p_relay_id AND org_id=a.org_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'WOL_RELAY_NOT_FOUND'; END IF;
  UPDATE androiddb_v0.wol_relays SET status='revoked',revoked_at=coalesce(revoked_at,now()),updated_at=now()
    WHERE id=r.id;
  WITH detached AS (
    UPDATE androiddb_v0.rental_pcs SET wol_relay_id=NULL,updated_at=now()
      WHERE wol_relay_id=r.id AND org_id=a.org_id RETURNING id
  )
  INSERT INTO androiddb_v0.wol_relay_binding_events(
    org_id,rental_pc_id,previous_relay_id,relay_id,actor_family,actor_id,event_name,payload
  )
  SELECT a.org_id,detached.id,r.id,NULL,'admin',a.auth_user_id::text,'relay_revoked',
    jsonb_build_object('relay_name',r.relay_name)
  FROM detached;
  UPDATE androiddb_v0.wol_relay_commands SET status='expired'
    WHERE relay_id=r.id AND status IN ('queued','delivered');
  UPDATE androiddb_v0.wol_relay_pair_codes SET used_at=coalesce(used_at,now())
    WHERE relay_id=r.id AND used_at IS NULL;
  INSERT INTO androiddb_v0.audit_events(org_id,actor_family,actor_id,event_name,target_id,payload)
  VALUES(a.org_id,'admin',a.auth_user_id::text,'wol_relay_revoked',r.id::text,
    jsonb_build_object('relay_name',r.relay_name));
  RETURN jsonb_build_object('ok',true,'revoked',true,'relay_id',r.id);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_wol_relay_self_revoke(p_relay_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE r androiddb_v0.wol_relays%ROWTYPE; v_count integer;
BEGIN
  SELECT * INTO r FROM androiddb_v0.wol_relays
   WHERE token_hash=encode(extensions.digest(convert_to(p_relay_token,'UTF8'),'sha256'),'hex')
     AND revoked_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVALID_WOL_RELAY_TOKEN'; END IF;
  UPDATE androiddb_v0.wol_relays SET status='revoked',revoked_at=now(),updated_at=now() WHERE id=r.id;
  WITH detached AS (
    UPDATE androiddb_v0.rental_pcs SET wol_relay_id=NULL,updated_at=now()
      WHERE wol_relay_id=r.id AND org_id=r.org_id RETURNING id
  )
  INSERT INTO androiddb_v0.wol_relay_binding_events(
    org_id,rental_pc_id,previous_relay_id,relay_id,actor_family,actor_id,event_name,payload
  )
  SELECT r.org_id, detached.id,r.id,NULL,'relay',r.id::text,'relay_revoked',
    jsonb_build_object('relay_name',r.relay_name)
  FROM detached;
  GET DIAGNOSTICS v_count=ROW_COUNT;
  UPDATE androiddb_v0.wol_relay_commands SET status='expired'
    WHERE relay_id=r.id AND status IN ('queued','delivered');
  UPDATE androiddb_v0.wol_relay_pair_codes SET used_at=coalesce(used_at,now())
    WHERE relay_id=r.id AND used_at IS NULL;
  RETURN jsonb_build_object('ok',true,'revoked',true,'unpaired_pcs',v_count);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_wol_relay_heartbeat(p_relay_token text,p_metrics jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE v_hash text:=encode(extensions.digest(convert_to(p_relay_token,'UTF8'),'sha256'),'hex'); n integer;
BEGIN
  UPDATE androiddb_v0.wol_relays SET status='online',last_seen_at=now(),
    app_version=left(coalesce(p_metrics->>'appVersion',app_version),64),
    model=left(coalesce(p_metrics->>'model',model),100),
    battery_percent=CASE WHEN (p_metrics->>'batteryPercent')~'^[0-9]{1,3}$'
      THEN least(100,greatest(0,(p_metrics->>'batteryPercent')::integer)) ELSE battery_percent END,
    battery_temp_c=CASE WHEN (p_metrics->>'batteryTemperatureC')~'^-?[0-9]{1,3}(\\.[0-9]{1,2})?$'
      THEN (p_metrics->>'batteryTemperatureC')::numeric ELSE battery_temp_c END,
    charging=CASE WHEN p_metrics?'charging' THEN (p_metrics->>'charging')::boolean ELSE charging END,
    last_error=NULL,updated_at=now()
  WHERE token_hash=v_hash AND revoked_at IS NULL;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 THEN RAISE EXCEPTION 'INVALID_WOL_RELAY_TOKEN'; END IF;
  RETURN jsonb_build_object('ok',true,'server_time',now());
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_wol_relay_poll(p_relay_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE v_hash text:=encode(extensions.digest(convert_to(p_relay_token,'UTF8'),'sha256'),'hex');
  v_relay androiddb_v0.wol_relays%ROWTYPE; c androiddb_v0.wol_relay_commands%ROWTYPE;
BEGIN
  SELECT * INTO v_relay FROM androiddb_v0.wol_relays
   WHERE token_hash=v_hash AND revoked_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVALID_WOL_RELAY_TOKEN'; END IF;
  UPDATE androiddb_v0.wol_relays SET status='online',last_seen_at=now(),updated_at=now()
   WHERE id=v_relay.id;
  UPDATE androiddb_v0.wol_relay_commands SET status='expired'
   WHERE relay_id=v_relay.id AND status IN ('queued','delivered') AND expires_at<=now();
  UPDATE androiddb_v0.wol_relay_commands SET status='queued',delivered_at=NULL
   WHERE relay_id=v_relay.id AND status='delivered'
     AND delivered_at<now()-interval '30 seconds' AND expires_at>now();
  SELECT * INTO c FROM androiddb_v0.wol_relay_commands
   WHERE relay_id=v_relay.id AND status='queued' AND expires_at>now()
   ORDER BY created_at ASC LIMIT 1 FOR UPDATE SKIP LOCKED;
  IF FOUND THEN
    UPDATE androiddb_v0.wol_relay_commands SET status='delivered',delivered_at=now() WHERE id=c.id;
  ELSE c:=NULL; END IF;
  RETURN jsonb_build_object('ok',true,'command',
    CASE WHEN c.id IS NULL THEN NULL ELSE jsonb_build_object('id',c.id,'targetMac',c.target_mac,
      'broadcastAddress',host(c.broadcast_address),'udpPort',c.udp_port,
      'targetDeviceName',c.target_device_name,'expiresAt',c.expires_at) END);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_wol_relay_ack(
  p_relay_token text,p_command_id uuid,p_status text,p_result jsonb DEFAULT '{}'::jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE v_hash text:=encode(extensions.digest(convert_to(p_relay_token,'UTF8'),'sha256'),'hex');
  v_relay_id uuid; n integer;
BEGIN
  IF p_status NOT IN ('packet_sent','failed') THEN RAISE EXCEPTION 'INVALID_WOL_RELAY_ACK_STATUS'; END IF;
  SELECT id INTO v_relay_id FROM androiddb_v0.wol_relays
   WHERE token_hash=v_hash AND revoked_at IS NULL;
  IF v_relay_id IS NULL THEN RAISE EXCEPTION 'INVALID_WOL_RELAY_TOKEN'; END IF;
  UPDATE androiddb_v0.wol_relay_commands SET status=p_status,
    packet_sent_at=CASE WHEN p_status='packet_sent' THEN now() ELSE packet_sent_at END,
    result=coalesce(p_result,'{}'::jsonb)
  WHERE id=p_command_id AND relay_id=v_relay_id AND status='delivered';
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 THEN RAISE EXCEPTION 'WOL_RELAY_ACK_REJECTED'; END IF;
  UPDATE androiddb_v0.wol_relays SET last_packet_at=
    CASE WHEN p_status='packet_sent' THEN now() ELSE last_packet_at END,
    last_error=CASE WHEN p_status='failed' THEN left(coalesce(p_result->>'message','WoL failed'),240) ELSE NULL END,
    updated_at=now() WHERE id=v_relay_id;
  RETURN jsonb_build_object('ok',true,'status',p_status);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_wol_enqueue(p_session_token text,p_rental_pc_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; pc androiddb_v0.rental_pcs%ROWTYPE;
  r androiddb_v0.wol_relays%ROWTYPE; v_command uuid; v_expires timestamptz:=now()+interval '90 seconds';
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO pc FROM androiddb_v0.rental_pcs
   WHERE id=p_rental_pc_id AND org_id=a.org_id AND enabled IS TRUE FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'WOL_TARGET_PC_NOT_AVAILABLE'; END IF;
  IF pc.wol_relay_id IS NULL THEN RAISE EXCEPTION 'WOL_PC_RELAY_NOT_PAIRED'; END IF;
  IF coalesce(pc.wol_mac_address,'') !~ '^([0-9A-F]{2}:){5}[0-9A-F]{2}$'
     OR pc.wol_broadcast_address IS NULL THEN RAISE EXCEPTION 'WOL_PC_NETWORK_NOT_REPORTED'; END IF;
  SELECT * INTO r FROM androiddb_v0.wol_relays
   WHERE id=pc.wol_relay_id AND org_id=a.org_id AND revoked_at IS NULL
     AND last_seen_at>now()-interval '90 seconds' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'WOL_PC_ASSIGNED_RELAY_OFFLINE'; END IF;
  IF EXISTS(SELECT 1 FROM androiddb_v0.wol_relay_commands
    WHERE rental_pc_id=pc.id AND status IN ('queued','delivered')
      AND created_at>now()-interval '120 seconds') THEN
    RAISE EXCEPTION 'WOL_COMMAND_ALREADY_PENDING';
  END IF;
  INSERT INTO androiddb_v0.wol_relay_commands(
    org_id,relay_id,rental_pc_id,target_mac,broadcast_address,udp_port,target_device_name,
    status,expires_at,created_by
  ) VALUES(a.org_id,r.id,pc.id,pc.wol_mac_address,pc.wol_broadcast_address,pc.wol_udp_port,
    left(pc.display_name,100),'queued',v_expires,a.auth_user_id)
  RETURNING id INTO v_command;
  INSERT INTO androiddb_v0.audit_events(org_id,actor_family,actor_id,event_name,target_id,payload)
  VALUES(a.org_id,'admin',a.auth_user_id::text,'androiddb_v0_wol_queued',pc.id::text,
    jsonb_build_object('command_id',v_command,'relay_id',r.id,'relay_name',r.relay_name));
  RETURN jsonb_build_object('ok',true,'command_id',v_command,'relay_id',r.id,
    'relay_name',r.relay_name,'target_pc_id',pc.id,'target_pc_name',pc.display_name,
    'expires_at',v_expires);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_wol_command_status(p_session_token text,p_command_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; c androiddb_v0.wol_relay_commands%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO c FROM androiddb_v0.wol_relay_commands
   WHERE id=p_command_id AND org_id=a.org_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'WOL_COMMAND_NOT_FOUND'; END IF;
  RETURN jsonb_build_object('ok',true,'command_id',c.id,
    'status',CASE WHEN c.status IN ('queued','delivered') AND c.expires_at<=now() THEN 'expired' ELSE c.status END,
    'target_pc_id',c.rental_pc_id,'target_pc_name',c.target_device_name,
    'relay_id',c.relay_id,'created_at',c.created_at,'expires_at',c.expires_at,
    'packet_sent_at',c.packet_sent_at,'result',c.result);
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_wol_create_enrollment(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_wol_relay_register(text,text,text,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_wol_relay_create_pairing_code(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_pair_wol_relay(text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_unpair_wol_relay(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_wol_relay_status(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_agent_update_wol_network(text,text,inet,integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_wol_relays(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_wol_revoke(text,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_wol_relay_self_revoke(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_wol_relay_heartbeat(text,jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_wol_relay_poll(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_wol_enqueue(text,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_wol_command_status(text,uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_wol_create_enrollment(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_wol_relay_register(text,text,text,text,text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_wol_relay_create_pairing_code(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_pair_wol_relay(text,text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_unpair_wol_relay(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_wol_relay_status(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_update_wol_network(text,text,inet,integer) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_wol_relays(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_wol_revoke(text,uuid) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_wol_relay_self_revoke(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_wol_relay_heartbeat(text,jsonb) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_wol_relay_poll(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_wol_enqueue(text,uuid) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_wol_command_status(text,uuid) TO stardesk_v0_runtime;

COMMIT;
