BEGIN;

-- DB058: archive a rental account without deleting its financial/session history.
-- This is function-only: no table rewrite, data migration, API restart, or Agent change.
DO $preflight$
DECLARE
  v_meta text;
BEGIN
  SELECT schema_version||'|'||source_ref
    INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_meta <> 'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_ARCHIVE_058_BASELINE_MISMATCH: %',v_meta;
  END IF;

  IF to_regclass('androiddb_v0.rental_accounts') IS NULL
     OR to_regclass('androiddb_v0.client_credentials') IS NULL
     OR to_regclass('androiddb_v0.client_sessions') IS NULL
     OR to_regclass('androiddb_v0.coin_rental_sessions') IS NULL
     OR to_regclass('androiddb_v0.agent_stop_commands') IS NULL
     OR to_regclass('androiddb_v0.audit_events') IS NULL
     OR to_regprocedure('private.androiddb_v0_require_admin(text)') IS NULL THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_ARCHIVE_058_REQUIRED_OBJECT_MISSING';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgrelid='androiddb_v0.rental_accounts'::regclass
      AND tgname='androiddb_v0_rental_disable_session_stop'
      AND NOT tgisinternal
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgrelid='androiddb_v0.client_sessions'::regclass
      AND tgname='androiddb_v0_client_session_revoke_session_stop'
      AND NOT tgisinternal
  ) THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_ARCHIVE_058_DB054_STOP_TRIGGERS_MISSING';
  END IF;
END;
$preflight$;

-- Never allow the ordinary Activate button to resurrect a permanently archived
-- account. Existing active/disabled semantics and DB054 revoke/STOP behavior
-- remain unchanged for accounts that have not been archived.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_set_rental_status(
  p_session_token text,
  p_rental_account_id uuid,
  p_enabled boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);

  SELECT * INTO r
  FROM androiddb_v0.rental_accounts
  WHERE id=p_rental_account_id AND org_id=a.org_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_FOUND';
  END IF;

  IF r.status='deleted' THEN
    IF p_enabled THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_DELETED';
    END IF;
    RETURN jsonb_build_object(
      'ok',true,'rental_account_id',r.id,'status','deleted','already_deleted',true
    );
  END IF;

  UPDATE androiddb_v0.rental_accounts
  SET status=CASE WHEN p_enabled THEN 'active' ELSE 'disabled' END,
      updated_at=clock_timestamp()
  WHERE id=r.id
  RETURNING * INTO r;

  IF NOT p_enabled THEN
    UPDATE androiddb_v0.client_credentials
    SET revoked_at=coalesce(revoked_at,clock_timestamp())
    WHERE rental_account_id=r.id AND revoked_at IS NULL;

    UPDATE androiddb_v0.client_sessions
    SET revoked_at=coalesce(revoked_at,clock_timestamp())
    WHERE rental_account_id=r.id AND revoked_at IS NULL;
  END IF;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES (
    a.org_id,'admin',a.auth_user_id::text,'rental_status_changed',r.id::text,
    jsonb_build_object('enabled',p_enabled,'status',r.status)
  );

  RETURN jsonb_build_object(
    'ok',true,'rental_account_id',r.id,'status',r.status
  );
END;
$function$;

-- Soft delete/Archive:
--   * blocked while a live reservation or connected rental exists;
--   * blocked while a durable Agent STOP for this account is still pending;
--   * revokes Remote activation/session credentials;
--   * leaves wallet, lots, ledger, top-up orders, session rows and reports intact.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_delete_rental(
  p_session_token text,
  p_rental_account_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  v_open_sessions integer:=0;
  v_pending_stops integer:=0;
  v_revoked_credentials integer:=0;
  v_revoked_sessions integer:=0;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);

  SELECT * INTO r
  FROM androiddb_v0.rental_accounts
  WHERE id=p_rental_account_id AND org_id=a.org_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_FOUND';
  END IF;

  IF r.status='deleted' THEN
    RETURN jsonb_build_object(
      'ok',true,'rental_account_id',r.id,'status','deleted',
      'already_deleted',true,'financial_history_preserved',true
    );
  END IF;

  SELECT count(*)::integer INTO v_open_sessions
  FROM androiddb_v0.coin_rental_sessions s
  WHERE s.rental_account_id=r.id
    AND (
      s.status='connected'
      OR (s.status='requested' AND s.request_expires_at>clock_timestamp())
    );
  IF v_open_sessions>0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_OPEN_SESSION';
  END IF;

  SELECT count(*)::integer INTO v_pending_stops
  FROM androiddb_v0.coin_rental_sessions s
  JOIN androiddb_v0.agent_stop_commands c
    ON c.session_id=s.id AND c.status='pending'
  WHERE s.rental_account_id=r.id;
  IF v_pending_stops>0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_PENDING_STOP';
  END IF;

  UPDATE androiddb_v0.rental_accounts
  SET status='deleted',updated_at=clock_timestamp()
  WHERE id=r.id;

  UPDATE androiddb_v0.client_credentials
  SET revoked_at=coalesce(revoked_at,clock_timestamp())
  WHERE rental_account_id=r.id AND revoked_at IS NULL;
  GET DIAGNOSTICS v_revoked_credentials=ROW_COUNT;

  UPDATE androiddb_v0.client_sessions
  SET revoked_at=coalesce(revoked_at,clock_timestamp())
  WHERE rental_account_id=r.id AND revoked_at IS NULL;
  GET DIAGNOSTICS v_revoked_sessions=ROW_COUNT;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES (
    a.org_id,'admin',a.auth_user_id::text,'rental_archived',r.id::text,
    jsonb_build_object(
      'code',r.code,
      'previous_status',r.status,
      'open_sessions',v_open_sessions,
      'pending_stops',v_pending_stops,
      'revoked_credentials',v_revoked_credentials,
      'revoked_client_sessions',v_revoked_sessions,
      'financial_history_preserved',true,
      'deletion_mode','soft_delete'
    )
  );

  RETURN jsonb_build_object(
    'ok',true,
    'rental_account_id',r.id,
    'code',r.code,
    'status','deleted',
    'already_deleted',false,
    'revoked_credentials',v_revoked_credentials,
    'revoked_client_sessions',v_revoked_sessions,
    'financial_history_preserved',true,
    'deletion_mode','soft_delete'
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_set_rental_status(text,uuid,boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_delete_rental(text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_set_rental_status(text,uuid,boolean) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_delete_rental(text,uuid) TO stardesk_v0_runtime;

DO $postflight$
DECLARE
  v_meta text;
  v_delete text;
  v_status text;
BEGIN
  SELECT schema_version||'|'||source_ref INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_meta <> 'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_ARCHIVE_058_METADATA_CHANGED: %',v_meta;
  END IF;

  v_delete:=pg_get_functiondef(
    'api.androiddb_v0_admin_delete_rental(text,uuid)'::regprocedure
  );
  v_status:=pg_get_functiondef(
    'api.androiddb_v0_admin_set_rental_status(text,uuid,boolean)'::regprocedure
  );

  IF position('status=''connected''' IN v_delete)=0
     OR position('status=''requested''' IN v_delete)=0
     OR position('ANDROIDDB_V0_RENTAL_OPEN_SESSION' IN v_delete)=0
     OR position('ANDROIDDB_V0_RENTAL_PENDING_STOP' IN v_delete)=0
     OR position('status=''deleted''' IN v_delete)=0
     OR position('financial_history_preserved' IN v_delete)=0
     OR position('ANDROIDDB_V0_RENTAL_DELETED' IN v_status)=0
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_admin_delete_rental(text,uuid)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_ARCHIVE_058_POSTFLIGHT_FAILED';
  END IF;
END;
$postflight$;

COMMIT;
