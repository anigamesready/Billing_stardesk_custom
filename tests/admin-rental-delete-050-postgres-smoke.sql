\set ON_ERROR_STOP on
\echo 'Apply DB050 safe Admin rental-user soft-delete'
\i backend/android-db/migrations/050_admin_rental_soft_delete.sql

DO $admin_rental_delete_050_smoke$
DECLARE
  admin_id uuid:=gen_random_uuid();
  owner_token text;
  v_org uuid;
  create_result jsonb;
  rental_id uuid;
  activation_result jsonb;
  remote_login jsonb;
  access_token text;
  topup_result jsonb;
  approve_result jsonb;
  order_id uuid;
  wallet_before numeric(18,8);
  wallet_after numeric(18,8);
  orders_before integer;
  lots_before integer;
  ledger_before integer;
  orders_after integer;
  lots_after integer;
  ledger_after integer;
  client_session_id uuid;
  rental_pc_id uuid;
  agent_device_id uuid;
  active_session_id uuid;
  delete_result jsonb;
  wallet_result jsonb;
  error_text text;
BEGIN
  -- The smoke runs in its own psql connection, so create an independent fixture.
  -- The DB043 smoke has already installed the deterministic UUID Admin auth helper.
  v_org:=gen_random_uuid();
  INSERT INTO public.organizations(id) VALUES(v_org);
  INSERT INTO public.admin_accounts(id,org_id,auth_user_id)
  VALUES(admin_id,v_org,gen_random_uuid());
  owner_token:=admin_id::text;

  create_result:=api.androiddb_v0_admin_create_rental(owner_token,'DEL050-CI'::text,'DB050 Delete Fixture'::text);
  rental_id:=(create_result->>'rental_account_id')::uuid;
  IF rental_id IS NULL OR create_result->>'status'<>'active' THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_CREATE_FIXTURE_FAILED';
  END IF;

  activation_result:=api.androiddb_v0_admin_issue_activation(owner_token,rental_id);
  remote_login:=api.androiddb_v0_remote_login('DEL050-CI'::text,
    activation_result->>'activation_code','delete050-ci-device'::text);
  access_token:=remote_login->>'access_token';
  IF length(coalesce(access_token,''))<>64 THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_REMOTE_LOGIN_FIXTURE_FAILED';
  END IF;
  SELECT id INTO client_session_id FROM androiddb_v0.client_sessions
  WHERE rental_account_id=rental_id AND revoked_at IS NULL;
  IF client_session_id IS NULL THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_CLIENT_SESSION_FIXTURE_MISSING';
  END IF;

  topup_result:=api.androiddb_v0_remote_coin_create_topup(
    access_token,5000::bigint,'delete050-topup-idem-01'::text);
  order_id:=(topup_result->>'order_id')::uuid;
  approve_result:=api.androiddb_v0_admin_approve_topup(owner_token,order_id);
  IF order_id IS NULL OR approve_result->>'status'<>'approved' THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_TOPUP_FIXTURE_FAILED';
  END IF;

  INSERT INTO androiddb_v0.rental_pcs(
    org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units
  ) VALUES(v_org,'DB050 Delete Guard PC','RTX 3060',7000,5250)
  RETURNING id INTO rental_pc_id;
  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,
    computer_name,windows_version,gpu_name,agent_version
  ) VALUES(gen_random_uuid(),v_org,rental_pc_id,
    md5(gen_random_uuid()::text)||md5(gen_random_uuid()::text),
    'DB050 Delete Guard Agent','Windows 11','RTX 3060','ci')
  RETURNING id INTO agent_device_id;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    idempotency_key,hourly_coin_units,status,request_expires_at
  ) VALUES(v_org,rental_id,rental_pc_id,agent_device_id,client_session_id,
    'delete050-active-session',5250,'requested',clock_timestamp()+interval '5 minutes')
  RETURNING id INTO active_session_id;

  BEGIN
    PERFORM api.androiddb_v0_admin_delete_rental(owner_token,rental_id);
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_ACCEPTED_OPEN_COIN_SESSION';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
    GET STACKED DIAGNOSTICS error_text=MESSAGE_TEXT;
    IF error_text<>'ANDROIDDB_V0_RENTAL_SESSION_ACTIVE' THEN RAISE; END IF;
  END;

  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),
      end_reason='ci_delete_guard_fixture_complete',updated_at=clock_timestamp()
  WHERE id=active_session_id;

  SELECT balance INTO wallet_before FROM androiddb_v0.coin_wallets WHERE rental_account_id=rental_id;
  SELECT count(*) INTO orders_before FROM androiddb_v0.coin_topup_orders WHERE rental_account_id=rental_id;
  SELECT count(*) INTO lots_before FROM androiddb_v0.coin_lots l
    JOIN androiddb_v0.coin_wallets w ON w.id=l.wallet_id WHERE w.rental_account_id=rental_id;
  SELECT count(*) INTO ledger_before FROM androiddb_v0.coin_ledger l
    JOIN androiddb_v0.coin_wallets w ON w.id=l.wallet_id WHERE w.rental_account_id=rental_id;

  delete_result:=api.androiddb_v0_admin_delete_rental(owner_token,rental_id);
  IF coalesce((delete_result->>'ok')::boolean,false) IS NOT TRUE
     OR delete_result->>'status'<>'deleted'
     OR coalesce((delete_result->>'financial_history_preserved')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_DELETE_RPC_FAILED';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.rental_accounts
    WHERE id=rental_id AND org_id=v_org AND status='deleted') THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_ACCOUNT_NOT_ARCHIVED';
  END IF;
  IF EXISTS(SELECT 1 FROM androiddb_v0.client_credentials
    WHERE rental_account_id=rental_id AND revoked_at IS NULL)
     OR EXISTS(SELECT 1 FROM androiddb_v0.client_sessions
    WHERE rental_account_id=rental_id AND revoked_at IS NULL) THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_CLIENT_ACCESS_NOT_REVOKED';
  END IF;

  SELECT count(*) INTO orders_after FROM androiddb_v0.coin_topup_orders WHERE rental_account_id=rental_id;
  SELECT count(*) INTO lots_after FROM androiddb_v0.coin_lots l
    JOIN androiddb_v0.coin_wallets w ON w.id=l.wallet_id WHERE w.rental_account_id=rental_id;
  SELECT count(*) INTO ledger_after FROM androiddb_v0.coin_ledger l
    JOIN androiddb_v0.coin_wallets w ON w.id=l.wallet_id WHERE w.rental_account_id=rental_id;
  SELECT balance INTO wallet_after FROM androiddb_v0.coin_wallets WHERE rental_account_id=rental_id;
  IF orders_after<>orders_before OR lots_after<>lots_before
     OR ledger_after<>ledger_before OR wallet_after IS DISTINCT FROM wallet_before THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_FINANCIAL_HISTORY_CHANGED';
  END IF;

  wallet_result:=api.androiddb_v0_admin_wallet(owner_token,rental_id,50);
  IF coalesce((wallet_result->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_ARCHIVED_WALLET_NOT_READABLE';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.audit_events
    WHERE org_id=v_org AND actor_family='admin'
      AND event_name='rental_deleted' AND target_id=rental_id::text) THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_AUDIT_EVENT_MISSING';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_remote_dashboard(access_token);
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_REMOTE_ACCESS_NOT_REVOKED';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
    GET STACKED DIAGNOSTICS error_text=MESSAGE_TEXT;
    IF error_text<>'ANDROIDDB_V0_CLIENT_SESSION_EXPIRED' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM api.androiddb_v0_admin_set_rental_status(owner_token,rental_id,true);
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_DELETED_ACCOUNT_REACTIVATED';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
    GET STACKED DIAGNOSTICS error_text=MESSAGE_TEXT;
    IF error_text<>'ANDROIDDB_V0_RENTAL_ALREADY_DELETED' THEN RAISE; END IF;
  END;
END;
$admin_rental_delete_050_smoke$;
SELECT 'PASS: DB050 soft-delete revokes access, guards active Coin sessions and preserves wallet/top-up/ledger history' AS result;
