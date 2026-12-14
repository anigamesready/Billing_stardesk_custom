-- StarDesk Custom 051: allow the authenticated Windows Agent actor in audit_events.
-- Root cause: DB025 restricted actor_family to admin/client/host/system, while
-- DB049 WoL Relay pair/unpair RPCs correctly record actor_family='agent'.
-- Additive constraint repair only; no data, pairing, Coin, or relay records change.
BEGIN;

DO $wol_relay_audit_051$
DECLARE
  v_constraint_name text;
  v_constraint_definition text;
BEGIN
  IF to_regclass('androiddb_v0.audit_events') IS NULL THEN
    RAISE EXCEPTION 'WOL_RELAY_AUDIT_051_AUDIT_TABLE_MISSING';
  END IF;

  SELECT c.conname,pg_get_constraintdef(c.oid)
    INTO v_constraint_name,v_constraint_definition
  FROM pg_constraint c
  WHERE c.conrelid='androiddb_v0.audit_events'::regclass
    AND c.contype='c'
    AND pg_get_constraintdef(c.oid) ILIKE '%actor_family%';

  IF v_constraint_name IS NULL THEN
    RAISE EXCEPTION 'WOL_RELAY_AUDIT_051_ACTOR_FAMILY_CONSTRAINT_MISSING';
  END IF;

  -- Fail closed if this is not the known DB025 allowlist. Do not loosen any
  -- unrelated or unexpectedly customized production constraint.
  IF position('admin' IN lower(v_constraint_definition))=0
     OR position('client' IN lower(v_constraint_definition))=0
     OR position('host' IN lower(v_constraint_definition))=0
     OR position('system' IN lower(v_constraint_definition))=0 THEN
    RAISE EXCEPTION 'WOL_RELAY_AUDIT_051_UNRECOGNIZED_ACTOR_FAMILY_CONSTRAINT';
  END IF;

  IF position('agent' IN lower(v_constraint_definition))=0 THEN
    EXECUTE format(
      'ALTER TABLE androiddb_v0.audit_events DROP CONSTRAINT %I',
      v_constraint_name
    );

    ALTER TABLE androiddb_v0.audit_events
      ADD CONSTRAINT audit_events_actor_family_check
      CHECK (actor_family IN ('admin','client','host','system','agent'));
  END IF;
END;
$wol_relay_audit_051$;

DO $wol_relay_audit_051_postflight$
DECLARE
  v_constraint_definition text;
BEGIN
  SELECT pg_get_constraintdef(c.oid)
    INTO v_constraint_definition
  FROM pg_constraint c
  WHERE c.conrelid='androiddb_v0.audit_events'::regclass
    AND c.contype='c'
    AND pg_get_constraintdef(c.oid) ILIKE '%actor_family%';

  IF v_constraint_definition IS NULL
     OR position('admin' IN lower(v_constraint_definition))=0
     OR position('client' IN lower(v_constraint_definition))=0
     OR position('host' IN lower(v_constraint_definition))=0
     OR position('system' IN lower(v_constraint_definition))=0
     OR position('agent' IN lower(v_constraint_definition))=0 THEN
    RAISE EXCEPTION 'WOL_RELAY_AUDIT_051_POSTCHECK_FAILED';
  END IF;
END;
$wol_relay_audit_051_postflight$;

COMMIT;
