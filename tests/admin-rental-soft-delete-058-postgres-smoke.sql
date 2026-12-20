\set ON_ERROR_STOP on

-- Rebuild the exact native Coin + DB055/DB057 safety fixture in disposable PostgreSQL.
\i tests/stardesk-session-safety-055-postgres-smoke.sql

\echo 'Apply DB058 Admin rental soft-delete migration'
\i backend/android-db/migrations/058_admin_rental_soft_delete.sql

DO $admin_rental_058_postflight$
DECLARE
  v_meta text;
  v_delete text;
  v_approve text;
BEGIN
  SELECT schema_version||'|'||source_ref INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;
  IF v_meta<>'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_SMOKE_METADATA_CHANGED: %',v_meta;
  END IF;

  v_delete:=pg_get_functiondef(
    'api.androiddb_v0_admin_delete_rental(text,uuid,text)'::regprocedure
  );
  v_approve:=pg_get_functiondef(
    'api.androiddb_v0_admin_approve_topup(text,uuid)'::regprocedure
  );

  IF position('status=''deleted''' IN v_delete)=0
     OR position('ANDROIDDB_V0_RENTAL_HAS_OPEN_COIN_SESSION' IN v_delete)=0
     OR position('rental_deleted' IN v_delete)=0
     OR position('ANDROIDDB_V0_RENTAL_NOT_ACTIVE' IN v_approve)=0
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_admin_delete_rental(text,uuid,text)',
       'EXECUTE'
     )
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_admin_approve_topup(text,uuid)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_SMOKE_POSTFLIGHT_FAILED';
  END IF;
END;
$admin_rental_058_postflight$;

\echo 'PASS: DB058 compiled after DB057; soft-delete, top-up guard, metadata, and runtime grants verified.'
