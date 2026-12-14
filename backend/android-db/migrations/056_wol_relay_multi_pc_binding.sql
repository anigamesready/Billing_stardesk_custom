-- StarDesk Custom DB056: allow one Android WoL Relay to serve multiple PCs.
-- A PC still stores exactly one selected relay in rental_pcs.wol_relay_id.
-- Existing PC-to-relay bindings, relay credentials, queues and audit history are preserved.
BEGIN;

DO $wol_multi_pc_056_preflight$
DECLARE
  v_index_definition text;
  v_old_index oid;
  v_multi_pc_index oid;
  v_unique_binding_count integer;
  v_pair_definition text;
BEGIN
  IF to_regclass('androiddb_v0.rental_pcs') IS NULL
     OR to_regclass('androiddb_v0.wol_relays') IS NULL
     OR to_regclass('androiddb_v0.wol_relay_pair_codes') IS NULL
     OR to_regclass('androiddb_v0.wol_relay_binding_events') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_pair_wol_relay(text,text)') IS NULL THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_REQUIRED_DB049_OBJECT_MISSING';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_attribute
    WHERE attrelid='androiddb_v0.rental_pcs'::regclass
      AND attname='wol_relay_id'
      AND attnum>0
      AND NOT attisdropped
  ) THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_PC_RELAY_COLUMN_MISSING';
  END IF;

  v_old_index:=to_regclass('androiddb_v0.androiddb_v0_wol_relay_one_pc_uq');
  IF v_old_index IS NOT NULL THEN
    v_index_definition:=pg_get_indexdef(v_old_index);
  END IF;

  IF v_index_definition IS NOT NULL
     AND (
       position('CREATE UNIQUE INDEX' IN upper(v_index_definition))=0
       OR position('ON androiddb_v0.rental_pcs' IN v_index_definition)=0
       OR position('(wol_relay_id)' IN replace(v_index_definition,' ',''))=0
     ) THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_UNEXPECTED_INDEX_DEFINITION';
  END IF;

  SELECT count(*) INTO v_unique_binding_count
  FROM pg_index i
  JOIN pg_attribute a
    ON a.attrelid=i.indrelid AND a.attnum=i.indkey[0]
  WHERE i.indrelid='androiddb_v0.rental_pcs'::regclass
    AND i.indisunique
    AND i.indnatts=1
    AND a.attname='wol_relay_id'
    AND (v_old_index IS NULL OR i.indexrelid<>v_old_index);

  IF v_unique_binding_count>0 THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_UNEXPECTED_UNIQUE_PC_RELAY_INDEX';
  END IF;

  v_multi_pc_index:=to_regclass('androiddb_v0.androiddb_v0_rental_pcs_wol_relay_idx');
  IF v_multi_pc_index IS NOT NULL AND (
    position('CREATE INDEX' IN upper(pg_get_indexdef(v_multi_pc_index)))=0
    OR position('CREATE UNIQUE INDEX' IN upper(pg_get_indexdef(v_multi_pc_index)))>0
    OR position('ON androiddb_v0.rental_pcs' IN pg_get_indexdef(v_multi_pc_index))=0
  ) THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_UNEXPECTED_NONUNIQUE_INDEX_DEFINITION';
  END IF;

  v_pair_definition:=pg_get_functiondef(
    'api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure
  );
  IF position('wol_relay_pair_codes' IN v_pair_definition)=0
     OR position('wol_relay_binding_events' IN v_pair_definition)=0
     OR position('pc_wol_relay_paired' IN v_pair_definition)=0 THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_UNRECOGNIZED_PAIR_FUNCTION';
  END IF;
END;
$wol_multi_pc_056_preflight$;

-- Remove only the DB049 one-PC-per-relay index. No PC binding data is changed.
DROP INDEX IF EXISTS androiddb_v0.androiddb_v0_wol_relay_one_pc_uq;

-- Retain efficient PC-by-relay lookups, but permit duplicate relay IDs.
CREATE INDEX IF NOT EXISTS androiddb_v0_rental_pcs_wol_relay_idx
  ON androiddb_v0.rental_pcs(wol_relay_id)
  WHERE wol_relay_id IS NOT NULL;

-- Keep the same one-time code, Agent/PC/org checks and audit trail.
-- Locking the selected relay serializes concurrent pairings to that relay.
CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_pair_wol_relay(
  p_agent_token text,
  p_pair_code text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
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
  WHERE agent_token_hash=encode(
    extensions.digest(convert_to(p_agent_token,'UTF8'),'sha256'),'hex'
  )
    AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED'; END IF;

  SELECT * INTO pc
  FROM androiddb_v0.rental_pcs
  WHERE id=d.rental_pc_id
    AND org_id=d.org_id
    AND enabled IS TRUE
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_NOT_AVAILABLE'; END IF;

  -- Read the code first without locking so the relay row can be locked
  -- before the code row, matching create_pairing_code's lock order.
  SELECT * INTO c
  FROM androiddb_v0.wol_relay_pair_codes
  WHERE code_hash=encode(
    extensions.digest(convert_to(upper(btrim(p_pair_code)),'UTF8'),'sha256'),'hex'
  )
    AND org_id=d.org_id
    AND used_at IS NULL
    AND expires_at>now();
  IF NOT FOUND THEN RAISE EXCEPTION 'WOL_RELAY_PAIR_CODE_INVALID_OR_EXPIRED'; END IF;

  SELECT * INTO r
  FROM androiddb_v0.wol_relays
  WHERE id=c.relay_id
    AND org_id=d.org_id
    AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'WOL_RELAY_NOT_AVAILABLE'; END IF;

  -- Recheck the one-time code after taking the relay lock. This protects
  -- against concurrent code rotation or a parallel attempt to consume it.
  SELECT * INTO c
  FROM androiddb_v0.wol_relay_pair_codes
  WHERE id=c.id
    AND org_id=d.org_id
    AND used_at IS NULL
    AND expires_at>now()
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'WOL_RELAY_PAIR_CODE_INVALID_OR_EXPIRED'; END IF;

  -- Deliberately no uniqueness check across rental_pcs: one relay can serve
  -- multiple PCs, while each PC retains its single wol_relay_id foreign key.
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
    org_id,rental_pc_id,previous_relay_id,relay_id,actor_family,actor_id,event_name,payload
  ) VALUES(
    d.org_id,pc.id,v_previous,r.id,'agent',d.id::text,v_event,
    jsonb_build_object(
      'relay_name',r.relay_name,
      'relay_installation_id',r.installation_id
    )
  );

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES(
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

DO $wol_multi_pc_056_postflight$
DECLARE
  v_definition text;
  v_index_count integer;
BEGIN
  IF to_regclass('androiddb_v0.androiddb_v0_wol_relay_one_pc_uq') IS NOT NULL THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_OLD_UNIQUE_INDEX_REMAINS';
  END IF;
  IF to_regclass('androiddb_v0.androiddb_v0_rental_pcs_wol_relay_idx') IS NULL
     OR position('CREATE INDEX' IN upper(pg_get_indexdef('androiddb_v0.androiddb_v0_rental_pcs_wol_relay_idx'::regclass)))=0
     OR position('CREATE UNIQUE INDEX' IN upper(pg_get_indexdef('androiddb_v0.androiddb_v0_rental_pcs_wol_relay_idx'::regclass)))>0 THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_NONUNIQUE_LOOKUP_INDEX_MISSING';
  END IF;

  SELECT count(*) INTO v_index_count
  FROM pg_index i
  JOIN pg_attribute a
    ON a.attrelid=i.indrelid AND a.attnum=i.indkey[0]
  WHERE i.indrelid='androiddb_v0.rental_pcs'::regclass
    AND i.indisunique
    AND i.indnatts=1
    AND a.attname='wol_relay_id';
  IF v_index_count<>0 THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_UNIQUE_PC_RELAY_INDEX_REMAINS';
  END IF;

  v_definition:=pg_get_functiondef(
    'api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure
  );
  IF position('WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC' IN v_definition)>0
     OR position('FOR UPDATE' IN v_definition)=0
     OR position('used_at IS NULL' IN v_definition)=0
     OR position('pc_wol_relay_paired' IN v_definition)=0 THEN
    RAISE EXCEPTION 'WOL_MULTI_PC_056_PAIR_FUNCTION_POSTCHECK_FAILED';
  END IF;
END;
$wol_multi_pc_056_postflight$;

COMMIT;
