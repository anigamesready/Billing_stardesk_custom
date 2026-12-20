\set ON_ERROR_STOP on

-- DB058 integration regression: reuse the DB055/057 isolated fixture, then
-- prove that a live rental is refused, a pending STOP is refused, and a safe
-- archive preserves all Coin/session history.
\i tests/stardesk-session-safety-055-postgres-smoke.sql

\echo 'Apply DB054 durable STOP authorization-revocation triggers to disposable fixture'
\i backend/android-db/migrations/054_agent_authorization_revocation_stop.sql

-- Complete only the missing Admin-domain objects in this disposable 031-057 fixture.
-- Production already has these from the AndroidDB v0 Admin migration.
ALTER TABLE androiddb_v0.rental_accounts
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT clock_timestamp();

CREATE TABLE IF NOT EXISTS androiddb_v0.client_credentials (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id),
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE IF NOT EXISTS androiddb_v0.audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  actor_family text NOT NULL,
  actor_id text,
  event_name text NOT NULL,
  target_id text,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE OR REPLACE FUNCTION private.androiddb_v0_require_admin(p_session_token text)
RETURNS public.admin_accounts
LANGUAGE sql SECURITY DEFINER
SET search_path TO 'public','pg_catalog'
AS $function$
  SELECT a
  FROM public.admin_accounts a
  WHERE a.id=p_session_token::uuid
$function$;

\echo 'Apply DB058 safe rental archive migration'
\i backend/android-db/migrations/058_admin_rental_archive_safe_delete.sql

DO $archive058$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_admin_token text;
  v_session_id uuid:=gen_random_uuid();
  v_request_session_id uuid:=gen_random_uuid();
  v_stop_id uuid:=gen_random_uuid();
  v_result jsonb;
  v_status text;
  v_wallet numeric(18,8);
  v_wallet_after numeric(18,8);
  v_lots bigint;
  v_lots_after bigint;
  v_ledger bigint;
  v_ledger_after bigint;
  v_orders bigint;
  v_orders_after bigint;
  v_sessions bigint;
  v_sessions_after bigint;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  SELECT id::text INTO v_admin_token FROM public.admin_accounts LIMIT 1;
  IF v_admin_token IS NULL THEN
    RAISE EXCEPTION 'ARCHIVE058_ADMIN_FIXTURE_MISSING';
  END IF;

  SELECT balance INTO v_wallet
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  SELECT count(*) INTO v_lots
  FROM androiddb_v0.coin_lots WHERE wallet_id=f.wallet_id;
  SELECT count(*) INTO v_ledger
  FROM androiddb_v0.coin_ledger WHERE wallet_id=f.wallet_id;
  SELECT count(*) INTO v_orders
  FROM androiddb_v0.coin_topup_orders WHERE rental_account_id=f.account_id;

  -- A currently connected session must be refused without changing its row,
  -- pointer, meter, Agent state, wallet or account status.
  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    v_session_id,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','db058-connected-archive-guard',600,1,
    clock_timestamp()-interval '30 seconds',clock_timestamp()
  );

  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=v_session_id,
      stardesk_session_active=true,
      stardesk_session_state='active',
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  BEGIN
    PERFORM api.androiddb_v0_admin_delete_rental(v_admin_token,f.account_id);
    RAISE EXCEPTION 'ARCHIVE058_CONNECTED_SESSION_WAS_NOT_BLOCKED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'ANDROIDDB_V0_RENTAL_OPEN_SESSION' THEN
      RAISE;
    END IF;
  END;

  IF (SELECT status FROM androiddb_v0.rental_accounts WHERE id=f.account_id)<>'active'
     OR (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_session_id)<>'connected'
     OR (SELECT active_coin_session_id FROM androiddb_v0.agent_devices WHERE id=f.agent_id)<>v_session_id
     OR (SELECT stardesk_session_state FROM androiddb_v0.agent_devices WHERE id=f.agent_id)<>'active'
     OR (SELECT balance FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id)<>v_wallet THEN
    RAISE EXCEPTION 'ARCHIVE058_CONNECTED_RENTAL_WAS_CHANGED';
  END IF;

  -- End only the disposable CI session without creating a durable STOP.
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',
      ended_at=clock_timestamp(),
      end_reason='db058_test_cleanup',
      updated_at=clock_timestamp()
  WHERE id=v_session_id;
  UPDATE androiddb_v0.agent_devices
  SET active_coin_session_id=NULL,
      stardesk_session_active=false,
      stardesk_session_state='idle',
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  -- Even an expired REQUESTED row is retained: DB054's account-status trigger
  -- would otherwise change it to FAILED during archive.
  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,requested_at,request_expires_at
  ) VALUES(
    v_request_session_id,f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'requested','db058-expired-requested-archive-guard',600,1,
    clock_timestamp()-interval '2 minutes',clock_timestamp()-interval '1 minute'
  );

  BEGIN
    PERFORM api.androiddb_v0_admin_delete_rental(v_admin_token,f.account_id);
    RAISE EXCEPTION 'ARCHIVE058_REQUESTED_SESSION_WAS_NOT_BLOCKED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'ANDROIDDB_V0_RENTAL_OPEN_SESSION' THEN
      RAISE;
    END IF;
  END;

  IF (SELECT status FROM androiddb_v0.coin_rental_sessions WHERE id=v_request_session_id)<>'requested'
     OR (SELECT status FROM androiddb_v0.rental_accounts WHERE id=f.account_id)<>'active' THEN
    RAISE EXCEPTION 'ARCHIVE058_REQUESTED_HISTORY_WAS_CHANGED';
  END IF;

  UPDATE androiddb_v0.coin_rental_sessions
  SET status='failed',ended_at=clock_timestamp(),end_reason='db058_test_cleanup',
      updated_at=clock_timestamp()
  WHERE id=v_request_session_id;

  -- A pending durable STOP tied to this account must also block archive.
  INSERT INTO androiddb_v0.agent_stop_commands(
    id,org_id,rental_pc_id,agent_device_id,session_id,reason,status,details
  ) VALUES(
    v_stop_id,f.org_id,f.pc_id,f.agent_id,v_session_id,
    'unreserved_connection','pending',jsonb_build_object('test','db058')
  );

  BEGIN
    PERFORM api.androiddb_v0_admin_delete_rental(v_admin_token,f.account_id);
    RAISE EXCEPTION 'ARCHIVE058_PENDING_STOP_WAS_NOT_BLOCKED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'ANDROIDDB_V0_RENTAL_PENDING_STOP' THEN
      RAISE;
    END IF;
  END;

  IF (SELECT status FROM androiddb_v0.rental_accounts WHERE id=f.account_id)<>'active' THEN
    RAISE EXCEPTION 'ARCHIVE058_PENDING_STOP_CHANGED_ACCOUNT';
  END IF;

  UPDATE androiddb_v0.agent_stop_commands
  SET status='confirmed',
      confirmed_at=clock_timestamp(),
      updated_at=clock_timestamp()
  WHERE id=v_stop_id;

  SELECT count(*) INTO v_sessions
  FROM androiddb_v0.coin_rental_sessions WHERE rental_account_id=f.account_id;

  v_result:=api.androiddb_v0_admin_delete_rental(v_admin_token,f.account_id);
  IF coalesce((v_result->>'ok')::boolean,false) IS NOT TRUE
     OR v_result->>'status'<>'deleted'
     OR coalesce((v_result->>'financial_history_preserved')::boolean,false) IS NOT TRUE
     OR v_result->>'deletion_mode'<>'soft_delete' THEN
    RAISE EXCEPTION 'ARCHIVE058_SAFE_ARCHIVE_FAILED: %',v_result;
  END IF;

  SELECT status INTO v_status
  FROM androiddb_v0.rental_accounts WHERE id=f.account_id;
  SELECT balance INTO v_wallet_after
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  SELECT count(*) INTO v_lots_after
  FROM androiddb_v0.coin_lots WHERE wallet_id=f.wallet_id;
  SELECT count(*) INTO v_ledger_after
  FROM androiddb_v0.coin_ledger WHERE wallet_id=f.wallet_id;
  SELECT count(*) INTO v_orders_after
  FROM androiddb_v0.coin_topup_orders WHERE rental_account_id=f.account_id;
  SELECT count(*) INTO v_sessions_after
  FROM androiddb_v0.coin_rental_sessions WHERE rental_account_id=f.account_id;

  IF v_status<>'deleted'
     OR v_wallet_after<>v_wallet
     OR v_lots_after<>v_lots
     OR v_ledger_after<>v_ledger
     OR v_orders_after<>v_orders
     OR v_sessions_after<>v_sessions THEN
    RAISE EXCEPTION 'ARCHIVE058_FINANCIAL_OR_SESSION_HISTORY_CHANGED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM androiddb_v0.client_credentials
    WHERE rental_account_id=f.account_id AND revoked_at IS NULL
  ) OR EXISTS (
    SELECT 1 FROM androiddb_v0.client_sessions
    WHERE rental_account_id=f.account_id AND revoked_at IS NULL
  ) THEN
    RAISE EXCEPTION 'ARCHIVE058_REMOTE_CREDENTIALS_NOT_REVOKED';
  END IF;

  -- A deleted rental is archived permanently; the normal Activate RPC cannot revive it.
  BEGIN
    PERFORM api.androiddb_v0_admin_set_rental_status(v_admin_token,f.account_id,true);
    RAISE EXCEPTION 'ARCHIVE058_DELETED_RENTAL_WAS_REACTIVATED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'ANDROIDDB_V0_RENTAL_DELETED' THEN
      RAISE;
    END IF;
  END;

  v_result:=api.androiddb_v0_admin_delete_rental(v_admin_token,f.account_id);
  IF coalesce((v_result->>'already_deleted')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ARCHIVE058_IDEMPOTENT_DELETE_FAILED: %',v_result;
  END IF;
END;
$archive058$;

\echo 'PASS: DB058 refuses connected/requested sessions and pending STOP; archives account only while preserving wallet, lots, ledger, top-ups and session history.'
