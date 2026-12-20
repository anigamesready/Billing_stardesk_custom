BEGIN;

-- DB058 is additive and function-only. It preserves the DB056 install marker,
-- DB057 STOP reconciliation, all Coin accounting rows, and durable Agent STOP.
DO $preflight$
DECLARE
  v_meta text;
  v_missing text[];
BEGIN
  SELECT schema_version||'|'||source_ref
    INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_meta <> 'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_BASELINE_MISMATCH: %',v_meta;
  END IF;

  IF to_regprocedure('private.androiddb_v0_require_admin(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_session_context(text)') IS NULL THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_REQUIRED_AUTH_OR_SESSION_FUNCTION_MISSING';
  END IF;

  IF position('active_coin_session_id=s.id' IN pg_get_functiondef(
       'api.androiddb_v0_agent_session_context(text)'::regprocedure
     ))=0
     OR position('status=''connected''' IN pg_get_functiondef(
       'api.androiddb_v0_agent_session_context(text)'::regprocedure
     ))=0
     OR position('androiddb_v0_agent_stardesk_session_event_v2' IN pg_get_functiondef(
       'api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)'::regprocedure
     ))=0 THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_DB057_RECONCILIATION_NOT_APPLIED';
  END IF;

  SELECT array_remove(ARRAY[
    CASE WHEN to_regclass('androiddb_v0.rental_accounts') IS NULL THEN 'rental_accounts' END,
    CASE WHEN to_regclass('androiddb_v0.client_credentials') IS NULL THEN 'client_credentials' END,
    CASE WHEN to_regclass('androiddb_v0.client_sessions') IS NULL THEN 'client_sessions' END,
    CASE WHEN to_regclass('androiddb_v0.coin_wallets') IS NULL THEN 'coin_wallets' END,
    CASE WHEN to_regclass('androiddb_v0.coin_topup_orders') IS NULL THEN 'coin_topup_orders' END,
    CASE WHEN to_regclass('androiddb_v0.coin_lots') IS NULL THEN 'coin_lots' END,
    CASE WHEN to_regclass('androiddb_v0.coin_ledger') IS NULL THEN 'coin_ledger' END,
    CASE WHEN to_regclass('androiddb_v0.coin_rental_sessions') IS NULL THEN 'coin_rental_sessions' END,
    CASE WHEN to_regclass('androiddb_v0.agent_stop_commands') IS NULL THEN 'agent_stop_commands' END,
    CASE WHEN to_regclass('androiddb_v0.audit_events') IS NULL THEN 'audit_events' END
  ],NULL) INTO v_missing;

  IF cardinality(v_missing)>0 THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_REQUIRED_TABLE_MISSING: %',
      array_to_string(v_missing,', ');
  END IF;
END;
$preflight$;

-- A deleted rental is terminal: it cannot be re-enabled through the old
-- status RPC. Keep the established disable/reactivation behavior otherwise.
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
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_ALREADY_DELETED';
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
    jsonb_build_object('enabled',p_enabled,'status',r.status,'source','admin-v0')
  );

  RETURN jsonb_build_object(
    'ok',true,'rental_account_id',r.id,'status',r.status
  );
END;
$function$;

-- A pending top-up must never credit a terminally deleted rental.
-- All order/payment rows remain as auditable history.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_approve_topup(
  p_session_token text,p_order_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  o androiddb_v0.coin_topup_orders%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  new_balance numeric(18,8);
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO o
  FROM androiddb_v0.coin_topup_orders
  WHERE id=p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_ORDER_NOT_FOUND'; END IF;

  SELECT * INTO r
  FROM androiddb_v0.rental_accounts
  WHERE id=o.rental_account_id AND org_id=a.org_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ORG_ACCESS_DENIED'; END IF;
  IF r.status<>'active' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_ACTIVE';
  END IF;
  IF o.status='approved' THEN
    RETURN jsonb_build_object('ok',true,'idempotent',true,'order_id',o.id,'status',o.status);
  END IF;
  IF o.status<>'pending' THEN RAISE EXCEPTION 'ANDROIDDB_V0_ORDER_NOT_PENDING'; END IF;
  IF o.expires_at<=now() THEN
    UPDATE androiddb_v0.coin_topup_orders
    SET status='expired',reviewed_by=a.auth_user_id,reviewed_at=now()
    WHERE id=o.id;
    RETURN jsonb_build_object('ok',false,'order_id',o.id,'status','expired');
  END IF;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
  VALUES(r.id) ON CONFLICT DO NOTHING;
  SELECT * INTO w
  FROM androiddb_v0.coin_wallets
  WHERE rental_account_id=r.id FOR UPDATE;
  PERFORM private.androiddb_v0_expire_wallet(w.id);

  UPDATE androiddb_v0.coin_topup_orders
  SET status='approved',approved_by=a.auth_user_id,approved_at=now(),
      reviewed_by=a.auth_user_id,reviewed_at=now()
  WHERE id=o.id;
  INSERT INTO androiddb_v0.coin_lots(
    wallet_id,source_order_id,original_coins,remaining_coins,expires_at
  ) VALUES(
    w.id,o.id,o.coin_amount,o.coin_amount,now()+make_interval(days=>o.expiry_days)
  );

  SELECT COALESCE(sum(remaining_coins),0) INTO new_balance
  FROM androiddb_v0.coin_lots
  WHERE wallet_id=w.id AND expires_at>now();
  UPDATE androiddb_v0.coin_wallets
  SET balance=new_balance,updated_at=now()
  WHERE id=w.id;

  INSERT INTO androiddb_v0.coin_ledger(
    wallet_id,event_type,amount_coins,balance_after,reference_type,reference_id,idempotency_key
  ) VALUES(
    w.id,'topup_credit',o.coin_amount,new_balance,'topup_order',o.id::text,
    'androiddb-v0-topup:'||o.id::text
  ) ON CONFLICT(idempotency_key) DO NOTHING;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES(
    a.org_id,'admin',a.auth_user_id::text,'topup_approved',o.id::text,
    jsonb_build_object('rental_account_id',r.id,'coins',o.coin_amount)
  );
  RETURN jsonb_build_object(
    'ok',true,'order_id',o.id,'status','approved',
    'balance',new_balance,'coin_amount',o.coin_amount
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_delete_rental(
  p_session_token text,
  p_rental_account_id uuid,
  p_confirmation_code text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  v_credentials_revoked integer:=0;
  v_sessions_revoked integer:=0;
  v_pending_orders_rejected integer:=0;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);

  IF p_rental_account_id IS NULL
     OR length(btrim(coalesce(p_confirmation_code,''))) NOT BETWEEN 3 AND 40 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_DELETE_CONFIRMATION_REQUIRED';
  END IF;

  SELECT * INTO r
  FROM androiddb_v0.rental_accounts
  WHERE id=p_rental_account_id AND org_id=a.org_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_FOUND';
  END IF;

  IF upper(btrim(p_confirmation_code))<>upper(r.code) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_DELETE_CONFIRMATION_MISMATCH';
  END IF;

  IF r.status='deleted' THEN
    RETURN jsonb_build_object(
      'ok',true,'deleted',true,'idempotent',true,
      'rental_account_id',r.id,'code',r.code,
      'financial_history_preserved',true,'stop_commands_preserved',true
    );
  END IF;

  -- Do not delete an account while either native Coin session path still has
  -- an open request/connection. The STOP queue remains independent and intact.
  IF EXISTS (
    SELECT 1
    FROM androiddb_v0.coin_rental_sessions s
    WHERE s.rental_account_id=r.id
      AND s.status IN ('requested','connected')
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_HAS_OPEN_COIN_SESSION';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM androiddb_v0.sessions s
    WHERE s.rental_account_id=r.id
      AND s.status IN ('requested','connecting','connected')
      AND s.settled_at IS NULL
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_HAS_OPEN_SESSION';
  END IF;

  UPDATE androiddb_v0.rental_accounts
  SET status='deleted',updated_at=clock_timestamp()
  WHERE id=r.id;

  UPDATE androiddb_v0.client_credentials
  SET revoked_at=coalesce(revoked_at,clock_timestamp())
  WHERE rental_account_id=r.id AND revoked_at IS NULL;
  GET DIAGNOSTICS v_credentials_revoked=ROW_COUNT;

  UPDATE androiddb_v0.client_sessions
  SET revoked_at=coalesce(revoked_at,clock_timestamp())
  WHERE rental_account_id=r.id AND revoked_at IS NULL;
  GET DIAGNOSTICS v_sessions_revoked=ROW_COUNT;

  UPDATE androiddb_v0.coin_topup_orders
  SET status='rejected',
      reviewed_by=a.auth_user_id,
      reviewed_at=clock_timestamp(),
      rejection_reason='Akun rental dihapus oleh Admin'
  WHERE rental_account_id=r.id AND status='pending';
  GET DIAGNOSTICS v_pending_orders_rejected=ROW_COUNT;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES (
    a.org_id,'admin',a.auth_user_id::text,'rental_deleted',r.id::text,
    jsonb_build_object(
      'code',r.code,
      'previous_status',r.status,
      'credentials_revoked',v_credentials_revoked,
      'client_sessions_revoked',v_sessions_revoked,
      'pending_topup_orders_rejected',v_pending_orders_rejected,
      'financial_history_preserved',true,
      'coin_wallet_lots_ledger_topups_and_sessions_preserved',true,
      'agent_stop_commands_preserved',true,
      'deletion_mode','soft_delete'
    )
  );

  RETURN jsonb_build_object(
    'ok',true,'deleted',true,'idempotent',false,
    'rental_account_id',r.id,'code',r.code,'status','deleted',
    'credentials_revoked',v_credentials_revoked,
    'client_sessions_revoked',v_sessions_revoked,
    'pending_topup_orders_rejected',v_pending_orders_rejected,
    'financial_history_preserved',true,
    'stop_commands_preserved',true
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_set_rental_status(text,uuid,boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_delete_rental(text,uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_approve_topup(text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_approve_topup(text,uuid) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_set_rental_status(text,uuid,boolean) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_delete_rental(text,uuid,text) TO stardesk_v0_runtime;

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
    RAISE EXCEPTION 'ADMIN_RENTAL058_METADATA_CHANGED: %',v_meta;
  END IF;

  v_delete:=pg_get_functiondef(
    'api.androiddb_v0_admin_delete_rental(text,uuid,text)'::regprocedure
  );
  v_status:=pg_get_functiondef(
    'api.androiddb_v0_admin_set_rental_status(text,uuid,boolean)'::regprocedure
  );
  IF position('ANDROIDDB_V0_RENTAL_NOT_ACTIVE' IN pg_get_functiondef(
       'api.androiddb_v0_admin_approve_topup(text,uuid)'::regprocedure
     ))=0 THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_TOPUP_GUARD_POSTFLIGHT_FAILED';
  END IF;

  IF position('status=''deleted''' IN v_delete)=0
     OR position('ANDROIDDB_V0_RENTAL_HAS_OPEN_COIN_SESSION' IN v_delete)=0
     OR position('revoked_at' IN v_delete)=0
     OR position('rental_deleted' IN v_delete)=0
     OR position('agent_stop_commands_preserved' IN v_delete)=0
     OR position('ANDROIDDB_V0_RENTAL_ALREADY_DELETED' IN v_status)=0
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_admin_delete_rental(text,uuid,text)',
       'EXECUTE'
     )
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_admin_set_rental_status(text,uuid,boolean)',
       'EXECUTE'
     )
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_admin_approve_topup(text,uuid)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_POSTFLIGHT_FAILED';
  END IF;
END;
$postflight$;

COMMIT;
