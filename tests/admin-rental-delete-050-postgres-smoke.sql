\set ON_ERROR_STOP on
\echo 'Apply DB050 safe Admin rental-user soft-delete'
\i backend/android-db/migrations/050_admin_rental_soft_delete.sql

-- The compact CI baseline intentionally does not install production 025's
-- Admin create-rental and activation RPCs. Model only the production relations
-- used by DB050, with the exact persistent row shapes that it updates.
ALTER TABLE androiddb_v0.rental_accounts
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT clock_timestamp();

CREATE TABLE IF NOT EXISTS androiddb_v0.client_credentials (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id),
  code_hash text NOT NULL,
  created_by uuid,
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  revoked_at timestamptz
);

DO $admin_rental_delete_050_smoke$
DECLARE
  admin_id uuid:=gen_random_uuid();
  v_org uuid:=gen_random_uuid();
  rental_id uuid:=gen_random_uuid();
  v_wallet_id uuid:=gen_random_uuid();
  lot_id uuid:=gen_random_uuid();
  order_id uuid:=gen_random_uuid();
  ledger_id uuid:=gen_random_uuid();
  client_session_id uuid:=gen_random_uuid();
  rental_pc_id uuid:=gen_random_uuid();
  agent_device_id uuid:=gen_random_uuid();
  active_session_id uuid;
  owner_token text;
  access_token text:='DB050-client-access-token-fixture-0001';
  wallet_before numeric(28,8);
  wallet_after numeric(28,8);
  orders_before integer;
  lots_before integer;
  ledger_before integer;
  orders_after integer;
  lots_after integer;
  ledger_after integer;
  delete_result jsonb;
  dashboard_result jsonb;
  error_text text;
BEGIN
  -- Use the deterministic Admin UUID auth helper from DB043 smoke.
  INSERT INTO public.organizations(id) VALUES(v_org);
  INSERT INTO public.admin_accounts(id,org_id,auth_user_id)
  VALUES(admin_id,v_org,gen_random_uuid());
  owner_token:=admin_id::text;

  INSERT INTO androiddb_v0.rental_accounts(
    id,org_id,code,client_label,status,updated_at
  ) VALUES(rental_id,v_org,'DEL050-CI','DB050 Delete Fixture','active',clock_timestamp());

  INSERT INTO androiddb_v0.client_credentials(
    rental_account_id,code_hash,created_by,expires_at
  ) VALUES(
    rental_id,encode(extensions.digest('DEL050-CI-ACTIVATION','sha256'),'hex'),
    admin_id,clock_timestamp()+interval '1 day'
  );

  INSERT INTO androiddb_v0.client_sessions(
    id,rental_account_id,token_hash,expires_at,revoked_at,last_seen_at
  ) VALUES(
    client_session_id,rental_id,
    encode(extensions.digest(access_token,'sha256'),'hex'),
    clock_timestamp()+interval '1 day',NULL,clock_timestamp()
  );

  INSERT INTO androiddb_v0.coin_wallets(id,rental_account_id,balance,updated_at)
  VALUES(v_wallet_id,rental_id,50000,clock_timestamp());

  INSERT INTO androiddb_v0.coin_lots(
    id,wallet_id,original_coins,remaining_coins,expires_at,created_at
  ) VALUES(
    lot_id,v_wallet_id,50000,50000,clock_timestamp()+interval '7 days',clock_timestamp()
  );

  INSERT INTO androiddb_v0.coin_topup_orders(
    id,rental_account_id,amount_rupiah,coin_amount,expiry_days,
    payment_method,status,idempotency_key,expires_at,
    approved_by,approved_at,reviewed_by,reviewed_at
  ) VALUES(
    order_id,rental_id,5000,50000,7,
    'qris_static','approved','delete050-topup-idem-01',
    clock_timestamp()+interval '1 day',admin_id,clock_timestamp(),admin_id,clock_timestamp()
  );

  INSERT INTO androiddb_v0.coin_ledger(
    id,wallet_id,lot_id,event_type,amount_coins,balance_after,
    reference_type,reference_id,idempotency_key
  ) VALUES(
    ledger_id,v_wallet_id,lot_id,'topup_credit',50000,50000,
    'topup_order',order_id::text,'delete050-ledger-idem-01'
  );

  -- Create one real FK-complete Coin session row so the DB guard is exercised.
  INSERT INTO androiddb_v0.rental_pcs(
    id,org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units,enabled
  ) VALUES(rental_pc_id,v_org,'DB050 Delete Guard PC','RTX 3060',7000,700,true);

  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,
    computer_name,windows_version,gpu_name,agent_version
  ) VALUES(
    agent_device_id,v_org,rental_pc_id,
    md5(gen_random_uuid()::text)||md5(gen_random_uuid()::text),
    'DB050 Delete Guard Agent','Windows 11','RTX 3060','ci'
  );

  INSERT INTO androiddb_v0.coin_rental_sessions(
    org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    idempotency_key,hourly_coin_units,status,request_expires_at
  ) VALUES(
    v_org,rental_id,rental_pc_id,agent_device_id,client_session_id,
    'delete050-active-session',700,'requested',clock_timestamp()+interval '5 minutes'
  ) RETURNING id INTO active_session_id;

  BEGIN
    PERFORM api.androiddb_v0_admin_delete_rental(owner_token,rental_id);
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_ACCEPTED_OPEN_COIN_SESSION';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
    GET STACKED DIAGNOSTICS error_text=MESSAGE_TEXT;
    IF error_text<>'ANDROIDDB_V0_RENTAL_SESSION_ACTIVE' THEN RAISE; END IF;
  END;

  -- The session is completed before deletion; no meter history is removed.
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),
      end_reason='ci_delete_guard_fixture_complete',updated_at=clock_timestamp()
  WHERE id=active_session_id;

  SELECT balance INTO wallet_before
  FROM androiddb_v0.coin_wallets WHERE id=v_wallet_id;
  SELECT count(*) INTO orders_before
  FROM androiddb_v0.coin_topup_orders WHERE rental_account_id=rental_id;
  SELECT count(*) INTO lots_before
  FROM androiddb_v0.coin_lots WHERE wallet_id=v_wallet_id;
  SELECT count(*) INTO ledger_before
  FROM androiddb_v0.coin_ledger WHERE wallet_id=v_wallet_id;

  -- The raw client session is usable before the soft-delete.
  dashboard_result:=api.androiddb_v0_remote_dashboard(access_token);
  IF coalesce((dashboard_result->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_CLIENT_FIXTURE_NOT_VALID: %',dashboard_result;
  END IF;

  delete_result:=api.androiddb_v0_admin_delete_rental(owner_token,rental_id);
  IF coalesce((delete_result->>'ok')::boolean,false) IS NOT TRUE
     OR delete_result->>'status'<>'deleted'
     OR coalesce((delete_result->>'financial_history_preserved')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_DELETE_RPC_FAILED: %',delete_result;
  END IF;

  IF NOT EXISTS(
    SELECT 1 FROM androiddb_v0.rental_accounts
    WHERE id=rental_id AND org_id=v_org AND status='deleted'
  ) THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_ACCOUNT_NOT_ARCHIVED';
  END IF;

  IF EXISTS(
    SELECT 1 FROM androiddb_v0.client_credentials
    WHERE rental_account_id=rental_id AND revoked_at IS NULL
  ) OR EXISTS(
    SELECT 1 FROM androiddb_v0.client_sessions
    WHERE rental_account_id=rental_id AND revoked_at IS NULL
  ) THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_CLIENT_ACCESS_NOT_REVOKED';
  END IF;

  SELECT count(*) INTO orders_after
  FROM androiddb_v0.coin_topup_orders WHERE rental_account_id=rental_id;
  SELECT count(*) INTO lots_after
  FROM androiddb_v0.coin_lots WHERE wallet_id=v_wallet_id;
  SELECT count(*) INTO ledger_after
  FROM androiddb_v0.coin_ledger WHERE wallet_id=v_wallet_id;
  SELECT balance INTO wallet_after
  FROM androiddb_v0.coin_wallets WHERE id=v_wallet_id;

  IF orders_after<>orders_before OR lots_after<>lots_before
     OR ledger_after<>ledger_before OR wallet_after IS DISTINCT FROM wallet_before THEN
    RAISE EXCEPTION 'ADMIN_RENTAL_DELETE_050_FINANCIAL_HISTORY_CHANGED';
  END IF;

  IF NOT EXISTS(
    SELECT 1 FROM androiddb_v0.audit_events
    WHERE org_id=v_org AND actor_family='admin'
      AND event_name='rental_deleted' AND target_id=rental_id::text
  ) THEN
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

SELECT 'PASS: DB050 soft-delete revokes credentials and Remote access, blocks active Coin sessions, and preserves wallet/top-up/ledger history' AS result;
