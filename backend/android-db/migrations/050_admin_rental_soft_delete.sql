-- StarDesk Custom DB050: safe Admin rental-user soft-delete.
-- This deliberately never DELETEs rental or financial rows.
BEGIN;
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
  previous_status text;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  -- Serialize with remote session creation, which locks this same rental row.
  SELECT * INTO r FROM androiddb_v0.rental_accounts
  WHERE id=p_rental_account_id AND org_id=a.org_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_FOUND'; END IF;
  IF r.status='deleted' THEN
    RETURN jsonb_build_object('ok',true,'deleted',true,'idempotent',true,
      'rental_account_id',r.id,'status','deleted',
      'financial_history_preserved',true,'access_revoked',true);
  END IF;
  -- Never cut the live Coin meter or Agent stop-ack flow mid-rental.
  PERFORM 1 FROM androiddb_v0.coin_rental_sessions
  WHERE rental_account_id=r.id AND status IN ('requested','connected')
  FOR UPDATE;
  IF FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_SESSION_ACTIVE'; END IF;

  -- Also protect a legacy AndroidDB v0 rental session that has not settled.
  PERFORM 1 FROM androiddb_v0.sessions
  WHERE rental_account_id=r.id
    AND status IN ('requested','connecting','connected')
    AND settled_at IS NULL
  FOR UPDATE;
  IF FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_SESSION_ACTIVE'; END IF;

  previous_status:=r.status;
  UPDATE androiddb_v0.rental_accounts
  SET status='deleted',updated_at=clock_timestamp()
  WHERE id=r.id RETURNING * INTO r;
  UPDATE androiddb_v0.client_credentials
  SET revoked_at=coalesce(revoked_at,clock_timestamp())
  WHERE rental_account_id=r.id AND revoked_at IS NULL;
  UPDATE androiddb_v0.client_sessions
  SET revoked_at=coalesce(revoked_at,clock_timestamp())
  WHERE rental_account_id=r.id AND revoked_at IS NULL;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES (
    a.org_id,'admin',a.auth_user_id::text,'rental_deleted',r.id::text,
    jsonb_build_object('code',r.code,'previous_status',previous_status,
      'method','soft_delete','access_revoked',true,'financial_history_preserved',true)
  );
  RETURN jsonb_build_object('ok',true,'deleted',true,'idempotent',false,
    'rental_account_id',r.id,'code',r.code,'status',r.status,
    'previous_status',previous_status,'access_revoked',true,
    'financial_history_preserved',true);
END;
$function$;

-- A deleted ID is terminal. Activate/Disable cannot revive it.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_set_rental_status(
  p_session_token text,p_rental_account_id uuid,p_enabled boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; r androiddb_v0.rental_accounts%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO r FROM androiddb_v0.rental_accounts
  WHERE id=p_rental_account_id AND org_id=a.org_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_FOUND'; END IF;
  IF r.status='deleted' THEN RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_ALREADY_DELETED'; END IF;

  UPDATE androiddb_v0.rental_accounts
  SET status=CASE WHEN p_enabled THEN 'active' ELSE 'disabled' END,
      updated_at=clock_timestamp()
  WHERE id=r.id RETURNING * INTO r;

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
  ) VALUES(a.org_id,'admin',a.auth_user_id::text,'rental_status_changed',
    r.id::text,jsonb_build_object('enabled',p_enabled));
  RETURN jsonb_build_object('ok',true,'rental_account_id',r.id,'status',r.status);
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_delete_rental(text,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_set_rental_status(text,uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_delete_rental(text,uuid)
  TO stardesk_v0_runtime,stardesk_v0_login;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_set_rental_status(text,uuid,boolean)
  TO stardesk_v0_runtime,stardesk_v0_login;

DO $admin_rental_delete_050_postflight$
BEGIN
  IF to_regprocedure('api.androiddb_v0_admin_delete_rental(text,uuid)') IS NULL
     OR NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_delete_rental(text,uuid)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login','api.androiddb_v0_admin_delete_rental(text,uuid)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_set_rental_status(text,uuid,boolean)','EXECUTE') THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_POSTFLIGHT_FAILED';
  END IF;
END;
$admin_rental_delete_050_postflight$;
COMMIT;
