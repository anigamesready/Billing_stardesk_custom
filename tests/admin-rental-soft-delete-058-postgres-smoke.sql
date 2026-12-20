\set ON_ERROR_STOP on

-- Rebuild the exact native Coin + DB055/DB057 safety fixture in disposable PostgreSQL.
\i tests/stardesk-session-safety-055-postgres-smoke.sql

-- The DB055/057 fixture omits the production Owner-auth helper and Admin login tables.
-- Provide a narrow CI-only Owner row lookup so the real DB058 RPC can be exercised below.
CREATE OR REPLACE FUNCTION private.androiddb_v0_require_admin(p_session_token text)
RETURNS public.admin_accounts
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
BEGIN
  SELECT * INTO a
  FROM public.admin_accounts
  WHERE id=p_session_token::uuid;
  IF NOT FOUND THEN RAISE EXCEPTION 'OWNER_ONLY'; END IF;
  RETURN a;
END;
$function$;

-- Migration 025 creates native Coin client credentials in production; compact Agent
-- fixture omits this Remote activation table.
CREATE TABLE IF NOT EXISTS androiddb_v0.client_credentials (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id) ON DELETE CASCADE,
  code_hash text NOT NULL UNIQUE CHECK (length(code_hash)=64 AND code_hash ~ '^[0-9a-f]+$'),
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  revoked_at timestamptz
);

-- Migration 025 creates the audit trail table in production; add it for CI.
CREATE TABLE IF NOT EXISTS androiddb_v0.audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  actor_family text NOT NULL CHECK (actor_family IN ('admin','client','host','system')),
  actor_id text,
  event_name text NOT NULL,
  target_id text,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

\echo 'Apply DB058 Admin rental soft-delete migration'
\i backend/android-db/migrations/058_admin_rental_soft_delete.sql

DO $admin_rental_058_behavior$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_admin_id uuid:=gen_random_uuid();
  v_rental_id uuid:=gen_random_uuid();
  v_wallet_id uuid;
  v_order_id uuid:=gen_random_uuid();
  v_lot_id uuid:=gen_random_uuid();
  v_result jsonb;
  v_stop_before integer;
  v_stop_after integer;
  v_balance_before numeric(18,8);
  v_wrong_confirmation boolean:=false;
  v_topup_guard boolean:=false;
  v_reactivate_guard boolean:=false;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;

  INSERT INTO public.admin_accounts(id,org_id,auth_user_id)
  VALUES(v_admin_id,f.org_id,gen_random_uuid());

  INSERT INTO androiddb_v0.rental_accounts(org_id,code,client_label,created_by)
  VALUES(f.org_id,'DELETE058','DB058 behavior fixture',gen_random_uuid())
  RETURNING id INTO v_rental_id;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id,balance)
  VALUES(v_rental_id,50)
  RETURNING id INTO v_wallet_id;
  v_balance_before:=50;

  INSERT INTO androiddb_v0.coin_topup_orders(
    id,rental_account_id,amount_rupiah,coin_amount,expiry_days,status,
    idempotency_key,expires_at
  ) VALUES(
    v_order_id,v_rental_id,5000,500,3,'pending',
    'db058-pending-order-fixture',clock_timestamp()+interval '1 hour'
  );

  INSERT INTO androiddb_v0.coin_lots(
    id,wallet_id,original_coins,remaining_coins,expires_at
  ) VALUES(
    v_lot_id,v_wallet_id,50,50,clock_timestamp()+interval '5 days'
  );
  INSERT INTO androiddb_v0.coin_ledger(
    wallet_id,lot_id,event_type,amount_coins,balance_after,
    reference_type,reference_id,idempotency_key
  ) VALUES(
    v_wallet_id,v_lot_id,'admin_adjustment',50,50,
    'db058-fixture',v_rental_id::text,'db058-ledger-fixture'
  );

  INSERT INTO androiddb_v0.client_credentials(
    rental_account_id,code_hash,created_by,expires_at
  ) VALUES(
    v_rental_id,repeat('a',64),gen_random_uuid(),clock_timestamp()+interval '1 day'
  );
  INSERT INTO androiddb_v0.client_sessions(
    rental_account_id,token_hash,refresh_token_hash,client_install_id,
    expires_at,refresh_expires_at
  ) VALUES(
    v_rental_id,repeat('b',64),repeat('c',64),'db058-client-install',
    clock_timestamp()+interval '1 day',clock_timestamp()+interval '7 days'
  );

  SELECT count(*) INTO v_stop_before
  FROM androiddb_v0.agent_stop_commands;

  BEGIN
    PERFORM api.androiddb_v0_admin_delete_rental(
      v_admin_id::text,v_rental_id,'WRONG-CODE'
    );
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ANDROIDDB_V0_RENTAL_DELETE_CONFIRMATION_MISMATCH' THEN
      v_wrong_confirmation:=true;
    ELSE
      RAISE;
    END IF;
  END;
  IF NOT v_wrong_confirmation
     OR (SELECT status FROM androiddb_v0.rental_accounts WHERE id=v_rental_id)<>'active' THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_WRONG_CONFIRMATION_MUST_NOT_MUTATE_ACCOUNT';
  END IF;

  v_result:=api.androiddb_v0_admin_delete_rental(
    v_admin_id::text,v_rental_id,'DELETE058'
  );

  IF coalesce((v_result->>'deleted')::boolean,false) IS NOT TRUE
     OR v_result->>'status'<>'deleted'
     OR (SELECT status FROM androiddb_v0.rental_accounts WHERE id=v_rental_id)<>'deleted'
     OR (SELECT revoked_at FROM androiddb_v0.client_credentials WHERE rental_account_id=v_rental_id) IS NULL
     OR (SELECT revoked_at FROM androiddb_v0.client_sessions WHERE rental_account_id=v_rental_id) IS NULL
     OR (SELECT status FROM androiddb_v0.coin_topup_orders WHERE id=v_order_id)<>'rejected'
     OR (SELECT rejection_reason FROM androiddb_v0.coin_topup_orders WHERE id=v_order_id)<>'Akun rental dihapus oleh Admin'
     OR (SELECT balance FROM androiddb_v0.coin_wallets WHERE id=v_wallet_id)<>v_balance_before
     OR (SELECT count(*) FROM androiddb_v0.coin_lots WHERE id=v_lot_id)<>1
     OR (SELECT count(*) FROM androiddb_v0.coin_ledger WHERE idempotency_key='db058-ledger-fixture')<>1
     OR NOT EXISTS(
       SELECT 1 FROM androiddb_v0.audit_events
       WHERE target_id=v_rental_id::text AND event_name='rental_deleted'
     ) THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_SOFT_DELETE_DID_NOT_PRESERVE_FINANCIAL_HISTORY: %',v_result;
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_admin_approve_topup(v_admin_id::text,v_order_id);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ANDROIDDB_V0_RENTAL_NOT_ACTIVE' THEN
      v_topup_guard:=true;
    ELSE
      RAISE;
    END IF;
  END;
  IF NOT v_topup_guard THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_DELETED_ACCOUNT_TOPUP_GUARD_FAILED';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_admin_set_rental_status(v_admin_id::text,v_rental_id,true);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ANDROIDDB_V0_RENTAL_ALREADY_DELETED' THEN
      v_reactivate_guard:=true;
    ELSE
      RAISE;
    END IF;
  END;
  IF NOT v_reactivate_guard THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_DELETED_ACCOUNT_REACTIVATION_GUARD_FAILED';
  END IF;

  v_result:=api.androiddb_v0_admin_delete_rental(
    v_admin_id::text,v_rental_id,'DELETE058'
  );
  IF coalesce((v_result->>'idempotent')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_DELETE_RETRY_NOT_IDEMPOTENT: %',v_result;
  END IF;

  SELECT count(*) INTO v_stop_after
  FROM androiddb_v0.agent_stop_commands;
  IF v_stop_after<>v_stop_before THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_STOP_QUEUE_CHANGED: before %, after %',v_stop_before,v_stop_after;
  END IF;
END;
$admin_rental_058_behavior$;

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
),
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  revoked_at timestamptz
);

-- Migration 025 creates this audit table in production; the compact DB055
-- Agent fixture does not include the Admin audit domain, so provide it here.
CREATE TABLE IF NOT EXISTS androiddb_v0.audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  actor_family text NOT NULL CHECK (actor_family IN ('admin','client','host','system')),
  actor_id text,
  event_name text NOT NULL,
  target_id text,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

\echo 'Apply DB058 Admin rental soft-delete migration'
\i backend/android-db/migrations/058_admin_rental_soft_delete.sql

DO $admin_rental_058_behavior$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_admin_id uuid:=gen_random_uuid();
  v_rental_id uuid:=gen_random_uuid();
  v_wallet_id uuid;
  v_order_id uuid:=gen_random_uuid();
  v_lot_id uuid:=gen_random_uuid();
  v_result jsonb;
  v_stop_before integer;
  v_stop_after integer;
  v_balance_before numeric(18,8);
  v_wrong_confirmation boolean:=false;
  v_topup_guard boolean:=false;
  v_reactivate_guard boolean:=false;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;

  INSERT INTO public.admin_accounts(id,org_id,auth_user_id)
  VALUES(v_admin_id,f.org_id,gen_random_uuid());

  INSERT INTO androiddb_v0.rental_accounts(org_id,code,client_label,created_by)
  VALUES(f.org_id,'DELETE058','DB058 behavior fixture',gen_random_uuid())
  RETURNING id INTO v_rental_id;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id,balance)
  VALUES(v_rental_id,50)
  RETURNING id INTO v_wallet_id;
  v_balance_before:=50;

  INSERT INTO androiddb_v0.coin_topup_orders(
    id,rental_account_id,amount_rupiah,coin_amount,expiry_days,status,
    idempotency_key,expires_at
  ) VALUES(
    v_order_id,v_rental_id,5000,500,3,'pending',
    'db058-pending-order-fixture',clock_timestamp()+interval '1 hour'
  );

  INSERT INTO androiddb_v0.coin_lots(
    id,wallet_id,original_coins,remaining_coins,expires_at
  ) VALUES(
    v_lot_id,v_wallet_id,50,50,clock_timestamp()+interval '5 days'
  );
  INSERT INTO androiddb_v0.coin_ledger(
    wallet_id,lot_id,event_type,amount_coins,balance_after,
    reference_type,reference_id,idempotency_key
  ) VALUES(
    v_wallet_id,v_lot_id,'admin_adjustment',50,50,
    'db058-fixture',v_rental_id::text,'db058-ledger-fixture'
  );

  INSERT INTO androiddb_v0.client_credentials(
    rental_account_id,code_hash,created_by,expires_at
  ) VALUES(
    v_rental_id,repeat('a',64),gen_random_uuid(),clock_timestamp()+interval '1 day'
  );
  INSERT INTO androiddb_v0.client_sessions(
    rental_account_id,token_hash,refresh_token_hash,client_install_id,
    expires_at,refresh_expires_at
  ) VALUES(
    v_rental_id,repeat('b',64),repeat('c',64),'db058-client-install',
    clock_timestamp()+interval '1 day',clock_timestamp()+interval '7 days'
  );

  SELECT count(*) INTO v_stop_before
  FROM androiddb_v0.agent_stop_commands;

  BEGIN
    PERFORM api.androiddb_v0_admin_delete_rental(
      v_admin_id::text,v_rental_id,'WRONG-CODE'
    );
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ANDROIDDB_V0_RENTAL_DELETE_CONFIRMATION_MISMATCH' THEN
      v_wrong_confirmation:=true;
    ELSE
      RAISE;
    END IF;
  END;
  IF NOT v_wrong_confirmation
     OR (SELECT status FROM androiddb_v0.rental_accounts WHERE id=v_rental_id)<>'active' THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_WRONG_CONFIRMATION_MUST_NOT_MUTATE_ACCOUNT';
  END IF;

  v_result:=api.androiddb_v0_admin_delete_rental(
    v_admin_id::text,v_rental_id,'DELETE058'
  );

  IF coalesce((v_result->>'deleted')::boolean,false) IS NOT TRUE
     OR v_result->>'status'<>'deleted'
     OR (SELECT status FROM androiddb_v0.rental_accounts WHERE id=v_rental_id)<>'deleted'
     OR (SELECT revoked_at FROM androiddb_v0.client_credentials WHERE rental_account_id=v_rental_id) IS NULL
     OR (SELECT revoked_at FROM androiddb_v0.client_sessions WHERE rental_account_id=v_rental_id) IS NULL
     OR (SELECT status FROM androiddb_v0.coin_topup_orders WHERE id=v_order_id)<>'rejected'
     OR (SELECT rejection_reason FROM androiddb_v0.coin_topup_orders WHERE id=v_order_id)<>'Akun rental dihapus oleh Admin'
     OR (SELECT balance FROM androiddb_v0.coin_wallets WHERE id=v_wallet_id)<>v_balance_before
     OR (SELECT count(*) FROM androiddb_v0.coin_lots WHERE id=v_lot_id)<>1
     OR (SELECT count(*) FROM androiddb_v0.coin_ledger WHERE idempotency_key='db058-ledger-fixture')<>1
     OR NOT EXISTS(
       SELECT 1 FROM androiddb_v0.audit_events
       WHERE target_id=v_rental_id::text AND event_name='rental_deleted'
     ) THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_SOFT_DELETE_DID_NOT_PRESERVE_FINANCIAL_HISTORY: %',v_result;
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_admin_approve_topup(v_admin_id::text,v_order_id);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ANDROIDDB_V0_RENTAL_NOT_ACTIVE' THEN
      v_topup_guard:=true;
    ELSE
      RAISE;
    END IF;
  END;
  IF NOT v_topup_guard THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_DELETED_ACCOUNT_TOPUP_GUARD_FAILED';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_admin_set_rental_status(v_admin_id::text,v_rental_id,true);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ANDROIDDB_V0_RENTAL_ALREADY_DELETED' THEN
      v_reactivate_guard:=true;
    ELSE
      RAISE;
    END IF;
  END;
  IF NOT v_reactivate_guard THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_DELETED_ACCOUNT_REACTIVATION_GUARD_FAILED';
  END IF;

  v_result:=api.androiddb_v0_admin_delete_rental(
    v_admin_id::text,v_rental_id,'DELETE058'
  );
  IF coalesce((v_result->>'idempotent')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_DELETE_RETRY_NOT_IDEMPOTENT: %',v_result;
  END IF;

  SELECT count(*) INTO v_stop_after
  FROM androiddb_v0.agent_stop_commands;
  IF v_stop_after<>v_stop_before THEN
    RAISE EXCEPTION 'ADMIN_RENTAL058_STOP_QUEUE_CHANGED: before %, after %',v_stop_before,v_stop_after;
  END IF;
END;
$admin_rental_058_behavior$;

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
