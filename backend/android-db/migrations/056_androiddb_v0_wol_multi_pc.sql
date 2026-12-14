-- StarDesk Custom 056: one authenticated Android WoL Relay may serve many PCs.
-- Each PC still selects exactly one relay. Additive and transactional:
-- - remove the old one-relay-per-PC uniqueness restriction;
-- - permit sequential pairing of multiple Agent PCs to the same relay;
-- - keep command routing explicitly scoped by relay_id + rental_pc_id;
-- - preserve existing bindings, tokens, Agent pairing, sessions, and Coin data.
BEGIN;

SET LOCAL lock_timeout = '8s';
SET LOCAL statement_timeout = '2min';

DO $wol_multi_pc_056_preflight$
BEGIN
  IF to_regclass('androiddb_v0.rental_pcs') IS NULL
     OR to_regclass('androiddb_v0.wol_relays') IS NULL
     OR to_regclass('androiddb_v0.wol_relay_pair_codes') IS NULL
     OR to_regclass('androiddb_v0.wol_relay_binding_events') IS NULL
     OR to_regclass('androiddb_v0.wol_relay_commands') IS NULL
     OR to_regclass('androiddb_v0.agent_devices') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_pair_wol_relay(text,text)') IS NULL
     OR to_regprocedure('private.androiddb_v0_require_admin(text)') IS NULL THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_REQUIRED_OBJECT_MISSING';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema='androiddb_v0'
      AND table_name='rental_pcs'
      AND column_name='wol_relay_id'
  ) THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_PC_RELAY_COLUMN_MISSING';
  END IF;
END;
$wol_multi_pc_056_preflight$;

-- 049 accidentally made the relationship one-to-one. The column is already
-- nullable and indexed; it is intentionally many-PCs-to-one-relay from 056 on.
DROP INDEX IF EXISTS androiddb_v0.androiddb_v0_wol_relay_one_pc_uq;

CREATE INDEX IF NOT EXISTS androiddb_v0_wol_pc_relay_idx
  ON androiddb_v0.rental_pcs(wol_relay_id)
  WHERE wol_relay_id IS NOT NULL;

COMMENT ON COLUMN androiddb_v0.rental_pcs.wol_relay_id IS
  'Selected WoL relay for this PC; one relay may serve many PCs, each PC selects at most one relay.';

-- Multiple PCs can now bind to the same relay. The code remains one-use,
-- expires after 10 minutes, is scoped to the Agent's own PC/org, and is audited.
CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_pair_wol_relay(
  p_agent_token text,
  p_pair_code text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
  c androiddb_v0.wol_relay_pair_codes%ROWTYPE;
  r androiddb_v0.wol_relays%ROWTYPE;
  v_previous uuid;
  v_event text;
BEGIN
  IF coalesce(p_pair_code,'') !~ '^[A-Fa-f0-9]{8}$' THEN
    RAISE EXCEPTION 'WOL_RELAY_PAIR_CODE_INVALID';
  END IF;

  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(convert_to(p_agent_token,'UTF8'),'sha256'),'hex')
    AND revoked_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  SELECT * INTO pc
  FROM androiddb_v0.rental_pcs
  WHERE id=d.rental_pc_id AND org_id=d.org_id AND enabled IS TRUE
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_NOT_AVAILABLE';
  END IF;

  SELECT * INTO c
  FROM androiddb_v0.wol_relay_pair_codes
  WHERE code_hash=encode(extensions.digest(convert_to(upper(btrim(p_pair_code)),'UTF8'),'sha256'),'hex')
    AND org_id=d.org_id
    AND used_at IS NULL
    AND expires_at>now()
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'WOL_RELAY_PAIR_CODE_INVALID_OR_EXPIRED';
  END IF;

  SELECT * INTO r
  FROM androiddb_v0.wol_relays
  WHERE id=c.relay_id
    AND org_id=d.org_id
    AND revoked_at IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'WOL_RELAY_NOT_AVAILABLE';
  END IF;

  -- Deliberately no check that this relay is already bound to another PC.
  -- rental_pcs.wol_relay_id is the per-PC selection; commands remain per PC.

  v_previous:=pc.wol_relay_id;
  v_event:=CASE
    WHEN v_previous IS NULL THEN 'paired'
    WHEN v_previous=c.relay_id THEN 'paired'
    ELSE 'rebound'
  END;

  UPDATE androiddb_v0.rental_pcs
  SET wol_relay_id=r.id,updated_at=now()
  WHERE id=pc.id;

  UPDATE androiddb_v0.wol_relay_pair_codes
  SET used_at=now()
  WHERE id=c.id;

  INSERT INTO androiddb_v0.wol_relay_binding_events(
    org_id,rental_pc_id,previous_relay_id,relay_id,
    actor_family,actor_id,event_name,payload
  ) VALUES (
    d.org_id,pc.id,v_previous,r.id,'agent',d.id::text,v_event,
    jsonb_build_object(
      'relay_name',r.relay_name,
      'relay_installation_id',r.installation_id
    )
  );

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES (
    d.org_id,'agent',d.id::text,'pc_wol_relay_paired',pc.id::text,
    jsonb_build_object(
      'relay_id',r.id,
      'previous_relay_id',v_previous,
      'relay_name',r.relay_name
    )
  );

  RETURN jsonb_build_object(
    'ok',true,
    'paired',true,
    'rental_pc_id',pc.id,
    'relay_id',r.id,
    'relay_name',r.relay_name,
    'relay_status',r.status
  );
END;
$function$;

-- Record the additive release without changing the established DB schema_version.
UPDATE private.stardesk_custom_install_meta
SET source_ref='WOL_MULTI_PC_056'
WHERE singleton IS TRUE
  AND schema_version='androiddb_v0_048_agent_pulse_request_batch'
  AND source_ref IN ('PARTNER_5_TOPUP_CAP_053','WOL_MULTI_PC_056');

DO $wol_multi_pc_056_postflight$
DECLARE
  v_unique_index boolean;
  v_pair_function text;
  v_marker text;
BEGIN
  SELECT EXISTS (
    SELECT 1
    FROM pg_index i
    JOIN pg_class idx ON idx.oid=i.indexrelid
    JOIN pg_namespace ns ON ns.oid=idx.relnamespace
    WHERE ns.nspname='androiddb_v0'
      AND idx.relname='androiddb_v0_wol_relay_one_pc_uq'
      AND i.indisunique
  ) INTO v_unique_index;

  IF v_unique_index THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_UNIQUE_RELAY_INDEX_STILL_PRESENT';
  END IF;

  SELECT pg_get_functiondef(
    'api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure
  ) INTO v_pair_function;

  IF position('WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC' IN v_pair_function)>0 THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_OLD_PAIRING_GUARD_STILL_PRESENT';
  END IF;

  SELECT schema_version||'|'||source_ref
  INTO v_marker
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_marker IS DISTINCT FROM
    'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_METADATA_POSTFLIGHT_FAILED: %',v_marker;
  END IF;
END;
$wol_multi_pc_056_postflight$;

COMMIT;
