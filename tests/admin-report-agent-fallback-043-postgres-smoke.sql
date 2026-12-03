\set ON_ERROR_STOP on

\i tests/stardesk-coin-session-safety-040-postgres-smoke.sql

-- The focused Coin 040 fixture intentionally omits the independent legacy
-- Billing Control identity tables and login-role identity. Partner 041 depends on
-- these existing production dependencies for PARTNER_ADMIN accounts and session revocation.
DO $fixture_login_role$
BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='stardesk_v0_login') THEN
    CREATE ROLE stardesk_v0_login LOGIN;
  END IF;
END;
$fixture_login_role$;

CREATE TABLE IF NOT EXISTS public.billing_control_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  auth_user_id uuid,
  username text NOT NULL UNIQUE,
  role text NOT NULL DEFAULT 'SUPER_ADMIN',
  org_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'active',
  display_name text,
  must_change_password boolean NOT NULL DEFAULT true,
  last_login_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  password_hash text,
  failed_attempts integer NOT NULL DEFAULT 0,
  locked_until timestamptz,
  CONSTRAINT billing_control_accounts_role_ck
    CHECK(role IN ('SUPER_ADMIN','RESELLER_ADMIN')),
  CONSTRAINT billing_control_accounts_status_ck
    CHECK(status IN ('active','disabled'))
);
CREATE TABLE IF NOT EXISTS public.billing_control_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  billing_account_id uuid NOT NULL
    REFERENCES public.billing_control_accounts(id) ON DELETE CASCADE,
  token_hash text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  revoked_at timestamptz
);

-- The focused 031-040 Coin fixture omits migration 025's Admin auth helper.
-- Mirror its return contract with a deterministic fixture-only token lookup.
CREATE OR REPLACE FUNCTION private.androiddb_v0_require_admin(p_session_token text)
RETURNS public.admin_accounts
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','private','pg_catalog'
AS $fixture_admin_auth$
DECLARE a public.admin_accounts%ROWTYPE;
BEGIN
  BEGIN
    SELECT * INTO a FROM public.admin_accounts WHERE id=p_session_token::uuid;
  EXCEPTION WHEN invalid_text_representation THEN
    RAISE EXCEPTION 'ADMIN_AUTH_REQUIRED';
  END;
  IF NOT FOUND THEN RAISE EXCEPTION 'ADMIN_AUTH_REQUIRED'; END IF;
  RETURN a;
END;
$fixture_admin_auth$;

-- The compact 031-040 Coin smoke fixture starts after the 027 Agent domain.
-- Add the production 027 enrollment shape so DB043 can exercise a real pairing.
CREATE TABLE IF NOT EXISTS androiddb_v0.agent_enrollments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  agent_device_id uuid NOT NULL UNIQUE,
  agent_token_hash text NOT NULL CHECK(agent_token_hash ~ '^[0-9a-f]{64}
\i backend/android-db/migrations/042_agent_stop_meter_continuity.sql
\i backend/android-db/migrations/043_admin_reporting_agent_fallback.sql

DO $admin043$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  admin_id uuid:=gen_random_uuid();
  old_token text:='ci-agent-old-token-043';
  new_token text:='ci-agent-new-token-043';
  new_device_id uuid:=gen_random_uuid();
  pair_code text:='84351290';
  fallback_id uuid;
  j jsonb;
  summary_json jsonb;
  rows_json jsonb;
  partner_json jsonb;
  export_json jsonb;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  INSERT INTO public.admin_accounts(id,org_id,auth_user_id)
  VALUES(admin_id,f.org_id,gen_random_uuid());
  UPDATE androiddb_v0.agent_devices
  SET agent_token_hash=encode(extensions.digest(old_token,'sha256'),'hex'),
      status='online',last_heartbeat_at=clock_timestamp(),revoked_at=NULL,
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  -- Owner must not revoke the host identity while a Coin session is still connected.
  INSERT INTO androiddb_v0.coin_rental_sessions(
    org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','admin043-revoke-guard',800,1,clock_timestamp(),clock_timestamp()
  );
  BEGIN
    PERFORM api.androiddb_v0_admin_agent_revoke(admin_id::text,f.agent_id);
    RAISE EXCEPTION 'ADMIN043_ACTIVE_COIN_SESSION_REVOKE_WAS_ALLOWED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ADMIN043_ACTIVE_COIN_SESSION_REVOKE_WAS_ALLOWED' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION%' THEN RAISE; END IF;
  END;
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='ci_revoke_guard_done'
  WHERE idempotency_key='admin043-revoke-guard';

  j:=api.androiddb_v0_admin_agent_revoke(admin_id::text,f.agent_id);
  IF j->>'status'<>'revoked' OR (j->>'fallback_id') IS NULL THEN
    RAISE EXCEPTION 'ADMIN043_REVOKE_DID_NOT_CREATE_FALLBACK: %',j;
  END IF;
  fallback_id:=(j->>'fallback_id')::uuid;

  j:=api.androiddb_v0_admin_agent_revocation_list(admin_id::text,200);
  IF (j->>'pending_count')::integer<1
     OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(j->'fallbacks') x
       WHERE x->>'fallback_id'=fallback_id::text) THEN
    RAISE EXCEPTION 'ADMIN043_FALLBACK_LIST_MISSING';
  END IF;

  INSERT INTO androiddb_v0.agent_enrollments(
    agent_device_id,agent_token_hash,pair_code_hash,computer_name,
    windows_version,gpu_name,agent_version,status,expires_at,last_request_at
  ) VALUES(
    new_device_id,encode(extensions.digest(new_token,'sha256'),'hex'),
    encode(extensions.digest(pair_code,'sha256'),'hex'),
    'CI-RESTORED-PC','Windows CI','GPU CI','0.3.0-ci',
    'pending',clock_timestamp()+interval '15 minutes',clock_timestamp()
  );

  j:=api.androiddb_v0_admin_agent_restore(admin_id::text,fallback_id,pair_code);
  IF j->>'status'<>'paired'
     OR (j->>'agent_device_id')::uuid<>new_device_id
     OR (j->>'rental_pc_id')::uuid<>f.pc_id THEN
    RAISE EXCEPTION 'ADMIN043_NEW_IDENTITY_RESTORE_FAILED: %',j;
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_devices
     WHERE id=f.agent_id AND revoked_at IS NOT NULL AND status='revoked')
     OR NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_enrollments
     WHERE agent_device_id=f.agent_id AND status='revoked') THEN
    RAISE EXCEPTION 'ADMIN043_OLD_IDENTITY_NOT_REVOKED';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_devices
     WHERE id=new_device_id AND rental_pc_id=f.pc_id AND revoked_at IS NULL) THEN
    RAISE EXCEPTION 'ADMIN043_NEW_AGENT_NOT_LINKED_TO_ORIGINAL_PC';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_revocation_fallbacks
     WHERE id=fallback_id AND restored_at IS NOT NULL
       AND replacement_agent_device_id=new_device_id) THEN
    RAISE EXCEPTION 'ADMIN043_FALLBACK_AUDIT_MISSING';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_agent_heartbeat(old_token,'old','CI-OLD','Windows CI','GPU CI');
    RAISE EXCEPTION 'ADMIN043_REVOKED_OLD_TOKEN_WAS_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ADMIN043_REVOKED_OLD_TOKEN_WAS_ACCEPTED' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED%' THEN RAISE; END IF;
  END;

  j:=api.androiddb_v0_agent_heartbeat(new_token,'0.3.0-ci','CI-RESTORED-PC','Windows CI','GPU CI');
  IF coalesce((j->>'paired')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN043_NEW_AGENT_HEARTBEAT_FAILED: %',j;
  END IF;

  summary_json:=api.androiddb_v0_admin_reporting_summary(
    admin_id::text,clock_timestamp()-interval '30 days',clock_timestamp()+interval '1 day');
  IF coalesce((summary_json->>'ok')::boolean,false) IS NOT TRUE
     OR NOT(summary_json ? 'coin_in_circulation')
     OR coalesce((summary_json->>'legacy_reseller_reporting_available')::boolean,true) IS NOT FALSE THEN
    RAISE EXCEPTION 'ADMIN043_COIN_REPORT_SUMMARY_INVALID: %',summary_json;
  END IF;

  rows_json:=api.androiddb_v0_admin_reporting_rows(
    admin_id::text,'users',clock_timestamp()-interval '30 days',clock_timestamp()+interval '1 day',500,0);
  IF coalesce((rows_json->>'ok')::boolean,false) IS NOT TRUE
     OR jsonb_typeof(rows_json->'rows')<>'array' THEN
    RAISE EXCEPTION 'ADMIN043_REPORT_ROWS_INVALID: %',rows_json;
  END IF;

  partner_json:=api.androiddb_v0_admin_partner_reporting_summary(
    admin_id::text,clock_timestamp()-interval '30 days',clock_timestamp()+interval '1 day');
  IF coalesce((partner_json->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN043_PARTNER_REPORTING_FAILED: %',partner_json;
  END IF;

  export_json:=api.androiddb_v0_admin_report_export_audit(
    admin_id::text,'all_coin_and_partner_and_legacy_reseller',
    clock_timestamp()-interval '30 days',clock_timestamp(),
    jsonb_build_object('timezone','Asia/Jakarta'),
    jsonb_build_object('Ringkasan',1,'Data User',0,'Data Partner',0),
    'Ani-Games-Ready-Laporan-CI.xlsx',
    encode(extensions.digest('admin043-ci-xlsx','sha256'),'hex'));
  IF coalesce((export_json->>'ok')::boolean,false) IS NOT TRUE
     OR (export_json->>'report_id') IS NULL THEN
    RAISE EXCEPTION 'ADMIN043_EXPORT_AUDIT_INSERT_FAILED: %',export_json;
  END IF;
END;
$admin043$;

\echo 'PASS: DB043 reports, export audit, revoke history and fresh-identity restore.';
),
  pair_code_hash text NOT NULL UNIQUE CHECK(pair_code_hash ~ '^[0-9a-f]{64}
\i backend/android-db/migrations/042_agent_stop_meter_continuity.sql
\i backend/android-db/migrations/043_admin_reporting_agent_fallback.sql

DO $admin043$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  admin_id uuid:=gen_random_uuid();
  old_token text:='ci-agent-old-token-043';
  new_token text:='ci-agent-new-token-043';
  new_device_id uuid:=gen_random_uuid();
  pair_code text:='84351290';
  fallback_id uuid;
  j jsonb;
  summary_json jsonb;
  rows_json jsonb;
  partner_json jsonb;
  export_json jsonb;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  INSERT INTO public.admin_accounts(id,org_id,auth_user_id)
  VALUES(admin_id,f.org_id,gen_random_uuid());
  UPDATE androiddb_v0.agent_devices
  SET agent_token_hash=encode(extensions.digest(old_token,'sha256'),'hex'),
      status='online',last_heartbeat_at=clock_timestamp(),revoked_at=NULL,
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  -- Owner must not revoke the host identity while a Coin session is still connected.
  INSERT INTO androiddb_v0.coin_rental_sessions(
    org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','admin043-revoke-guard',800,1,clock_timestamp(),clock_timestamp()
  );
  BEGIN
    PERFORM api.androiddb_v0_admin_agent_revoke(admin_id::text,f.agent_id);
    RAISE EXCEPTION 'ADMIN043_ACTIVE_COIN_SESSION_REVOKE_WAS_ALLOWED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ADMIN043_ACTIVE_COIN_SESSION_REVOKE_WAS_ALLOWED' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION%' THEN RAISE; END IF;
  END;
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='ci_revoke_guard_done'
  WHERE idempotency_key='admin043-revoke-guard';

  j:=api.androiddb_v0_admin_agent_revoke(admin_id::text,f.agent_id);
  IF j->>'status'<>'revoked' OR (j->>'fallback_id') IS NULL THEN
    RAISE EXCEPTION 'ADMIN043_REVOKE_DID_NOT_CREATE_FALLBACK: %',j;
  END IF;
  fallback_id:=(j->>'fallback_id')::uuid;

  j:=api.androiddb_v0_admin_agent_revocation_list(admin_id::text,200);
  IF (j->>'pending_count')::integer<1
     OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(j->'fallbacks') x
       WHERE x->>'fallback_id'=fallback_id::text) THEN
    RAISE EXCEPTION 'ADMIN043_FALLBACK_LIST_MISSING';
  END IF;

  INSERT INTO androiddb_v0.agent_enrollments(
    agent_device_id,agent_token_hash,pair_code_hash,computer_name,
    windows_version,gpu_name,agent_version,status,expires_at,last_request_at
  ) VALUES(
    new_device_id,encode(extensions.digest(new_token,'sha256'),'hex'),
    encode(extensions.digest(pair_code,'sha256'),'hex'),
    'CI-RESTORED-PC','Windows CI','GPU CI','0.3.0-ci',
    'pending',clock_timestamp()+interval '15 minutes',clock_timestamp()
  );

  j:=api.androiddb_v0_admin_agent_restore(admin_id::text,fallback_id,pair_code);
  IF j->>'status'<>'paired'
     OR (j->>'agent_device_id')::uuid<>new_device_id
     OR (j->>'rental_pc_id')::uuid<>f.pc_id THEN
    RAISE EXCEPTION 'ADMIN043_NEW_IDENTITY_RESTORE_FAILED: %',j;
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_devices
     WHERE id=f.agent_id AND revoked_at IS NOT NULL AND status='revoked')
     OR NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_enrollments
     WHERE agent_device_id=f.agent_id AND status='revoked') THEN
    RAISE EXCEPTION 'ADMIN043_OLD_IDENTITY_NOT_REVOKED';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_devices
     WHERE id=new_device_id AND rental_pc_id=f.pc_id AND revoked_at IS NULL) THEN
    RAISE EXCEPTION 'ADMIN043_NEW_AGENT_NOT_LINKED_TO_ORIGINAL_PC';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_revocation_fallbacks
     WHERE id=fallback_id AND restored_at IS NOT NULL
       AND replacement_agent_device_id=new_device_id) THEN
    RAISE EXCEPTION 'ADMIN043_FALLBACK_AUDIT_MISSING';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_agent_heartbeat(old_token,'old','CI-OLD','Windows CI','GPU CI');
    RAISE EXCEPTION 'ADMIN043_REVOKED_OLD_TOKEN_WAS_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ADMIN043_REVOKED_OLD_TOKEN_WAS_ACCEPTED' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED%' THEN RAISE; END IF;
  END;

  j:=api.androiddb_v0_agent_heartbeat(new_token,'0.3.0-ci','CI-RESTORED-PC','Windows CI','GPU CI');
  IF coalesce((j->>'paired')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN043_NEW_AGENT_HEARTBEAT_FAILED: %',j;
  END IF;

  summary_json:=api.androiddb_v0_admin_reporting_summary(
    admin_id::text,clock_timestamp()-interval '30 days',clock_timestamp()+interval '1 day');
  IF coalesce((summary_json->>'ok')::boolean,false) IS NOT TRUE
     OR NOT(summary_json ? 'coin_in_circulation')
     OR coalesce((summary_json->>'legacy_reseller_reporting_available')::boolean,true) IS NOT FALSE THEN
    RAISE EXCEPTION 'ADMIN043_COIN_REPORT_SUMMARY_INVALID: %',summary_json;
  END IF;

  rows_json:=api.androiddb_v0_admin_reporting_rows(
    admin_id::text,'users',clock_timestamp()-interval '30 days',clock_timestamp()+interval '1 day',500,0);
  IF coalesce((rows_json->>'ok')::boolean,false) IS NOT TRUE
     OR jsonb_typeof(rows_json->'rows')<>'array' THEN
    RAISE EXCEPTION 'ADMIN043_REPORT_ROWS_INVALID: %',rows_json;
  END IF;

  partner_json:=api.androiddb_v0_admin_partner_reporting_summary(
    admin_id::text,clock_timestamp()-interval '30 days',clock_timestamp()+interval '1 day');
  IF coalesce((partner_json->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN043_PARTNER_REPORTING_FAILED: %',partner_json;
  END IF;

  export_json:=api.androiddb_v0_admin_report_export_audit(
    admin_id::text,'all_coin_and_partner_and_legacy_reseller',
    clock_timestamp()-interval '30 days',clock_timestamp(),
    jsonb_build_object('timezone','Asia/Jakarta'),
    jsonb_build_object('Ringkasan',1,'Data User',0,'Data Partner',0),
    'Ani-Games-Ready-Laporan-CI.xlsx',
    encode(extensions.digest('admin043-ci-xlsx','sha256'),'hex'));
  IF coalesce((export_json->>'ok')::boolean,false) IS NOT TRUE
     OR (export_json->>'report_id') IS NULL THEN
    RAISE EXCEPTION 'ADMIN043_EXPORT_AUDIT_INSERT_FAILED: %',export_json;
  END IF;
END;
$admin043$;

\echo 'PASS: DB043 reports, export audit, revoke history and fresh-identity restore.';
),
  computer_name text NOT NULL DEFAULT '',
  windows_version text NOT NULL DEFAULT '',
  gpu_name text NOT NULL DEFAULT '',
  agent_version text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','paired','expired','revoked')),
  expires_at timestamptz NOT NULL DEFAULT (now()+interval '15 minutes'),
  approved_by uuid,
  approved_at timestamptz,
  rental_pc_id uuid REFERENCES androiddb_v0.rental_pcs(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  last_request_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_agent_enrollment_pending_idx
  ON androiddb_v0.agent_enrollments(status,expires_at);

\i backend/android-db/migrations/041_partner_admin_reporting_recovery.sql
\i backend/android-db/migrations/042_agent_stop_meter_continuity.sql
\i backend/android-db/migrations/043_admin_reporting_agent_fallback.sql

DO $admin043$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  admin_id uuid:=gen_random_uuid();
  old_token text:='ci-agent-old-token-043';
  new_token text:='ci-agent-new-token-043';
  new_device_id uuid:=gen_random_uuid();
  pair_code text:='84351290';
  fallback_id uuid;
  j jsonb;
  summary_json jsonb;
  rows_json jsonb;
  partner_json jsonb;
  export_json jsonb;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  INSERT INTO public.admin_accounts(id,org_id,auth_user_id)
  VALUES(admin_id,f.org_id,gen_random_uuid());
  UPDATE androiddb_v0.agent_devices
  SET agent_token_hash=encode(extensions.digest(old_token,'sha256'),'hex'),
      status='online',last_heartbeat_at=clock_timestamp(),revoked_at=NULL,
      updated_at=clock_timestamp()
  WHERE id=f.agent_id;

  -- Owner must not revoke the host identity while a Coin session is still connected.
  INSERT INTO androiddb_v0.coin_rental_sessions(
    org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,connected_at,last_billed_at
  ) VALUES(
    f.org_id,f.account_id,f.pc_id,f.agent_id,f.client_id,
    'connected','admin043-revoke-guard',800,1,clock_timestamp(),clock_timestamp()
  );
  BEGIN
    PERFORM api.androiddb_v0_admin_agent_revoke(admin_id::text,f.agent_id);
    RAISE EXCEPTION 'ADMIN043_ACTIVE_COIN_SESSION_REVOKE_WAS_ALLOWED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ADMIN043_ACTIVE_COIN_SESSION_REVOKE_WAS_ALLOWED' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION%' THEN RAISE; END IF;
  END;
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='ci_revoke_guard_done'
  WHERE idempotency_key='admin043-revoke-guard';

  j:=api.androiddb_v0_admin_agent_revoke(admin_id::text,f.agent_id);
  IF j->>'status'<>'revoked' OR (j->>'fallback_id') IS NULL THEN
    RAISE EXCEPTION 'ADMIN043_REVOKE_DID_NOT_CREATE_FALLBACK: %',j;
  END IF;
  fallback_id:=(j->>'fallback_id')::uuid;

  j:=api.androiddb_v0_admin_agent_revocation_list(admin_id::text,200);
  IF (j->>'pending_count')::integer<1
     OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(j->'fallbacks') x
       WHERE x->>'fallback_id'=fallback_id::text) THEN
    RAISE EXCEPTION 'ADMIN043_FALLBACK_LIST_MISSING';
  END IF;

  INSERT INTO androiddb_v0.agent_enrollments(
    agent_device_id,agent_token_hash,pair_code_hash,computer_name,
    windows_version,gpu_name,agent_version,status,expires_at,last_request_at
  ) VALUES(
    new_device_id,encode(extensions.digest(new_token,'sha256'),'hex'),
    encode(extensions.digest(pair_code,'sha256'),'hex'),
    'CI-RESTORED-PC','Windows CI','GPU CI','0.3.0-ci',
    'pending',clock_timestamp()+interval '15 minutes',clock_timestamp()
  );

  j:=api.androiddb_v0_admin_agent_restore(admin_id::text,fallback_id,pair_code);
  IF j->>'status'<>'paired'
     OR (j->>'agent_device_id')::uuid<>new_device_id
     OR (j->>'rental_pc_id')::uuid<>f.pc_id THEN
    RAISE EXCEPTION 'ADMIN043_NEW_IDENTITY_RESTORE_FAILED: %',j;
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_devices
     WHERE id=f.agent_id AND revoked_at IS NOT NULL AND status='revoked')
     OR NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_enrollments
     WHERE agent_device_id=f.agent_id AND status='revoked') THEN
    RAISE EXCEPTION 'ADMIN043_OLD_IDENTITY_NOT_REVOKED';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_devices
     WHERE id=new_device_id AND rental_pc_id=f.pc_id AND revoked_at IS NULL) THEN
    RAISE EXCEPTION 'ADMIN043_NEW_AGENT_NOT_LINKED_TO_ORIGINAL_PC';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.agent_revocation_fallbacks
     WHERE id=fallback_id AND restored_at IS NOT NULL
       AND replacement_agent_device_id=new_device_id) THEN
    RAISE EXCEPTION 'ADMIN043_FALLBACK_AUDIT_MISSING';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_agent_heartbeat(old_token,'old','CI-OLD','Windows CI','GPU CI');
    RAISE EXCEPTION 'ADMIN043_REVOKED_OLD_TOKEN_WAS_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='ADMIN043_REVOKED_OLD_TOKEN_WAS_ACCEPTED' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED%' THEN RAISE; END IF;
  END;

  j:=api.androiddb_v0_agent_heartbeat(new_token,'0.3.0-ci','CI-RESTORED-PC','Windows CI','GPU CI');
  IF coalesce((j->>'paired')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN043_NEW_AGENT_HEARTBEAT_FAILED: %',j;
  END IF;

  summary_json:=api.androiddb_v0_admin_reporting_summary(
    admin_id::text,clock_timestamp()-interval '30 days',clock_timestamp()+interval '1 day');
  IF coalesce((summary_json->>'ok')::boolean,false) IS NOT TRUE
     OR NOT(summary_json ? 'coin_in_circulation')
     OR coalesce((summary_json->>'legacy_reseller_reporting_available')::boolean,true) IS NOT FALSE THEN
    RAISE EXCEPTION 'ADMIN043_COIN_REPORT_SUMMARY_INVALID: %',summary_json;
  END IF;

  rows_json:=api.androiddb_v0_admin_reporting_rows(
    admin_id::text,'users',clock_timestamp()-interval '30 days',clock_timestamp()+interval '1 day',500,0);
  IF coalesce((rows_json->>'ok')::boolean,false) IS NOT TRUE
     OR jsonb_typeof(rows_json->'rows')<>'array' THEN
    RAISE EXCEPTION 'ADMIN043_REPORT_ROWS_INVALID: %',rows_json;
  END IF;

  partner_json:=api.androiddb_v0_admin_partner_reporting_summary(
    admin_id::text,clock_timestamp()-interval '30 days',clock_timestamp()+interval '1 day');
  IF coalesce((partner_json->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADMIN043_PARTNER_REPORTING_FAILED: %',partner_json;
  END IF;

  export_json:=api.androiddb_v0_admin_report_export_audit(
    admin_id::text,'all_coin_and_partner_and_legacy_reseller',
    clock_timestamp()-interval '30 days',clock_timestamp(),
    jsonb_build_object('timezone','Asia/Jakarta'),
    jsonb_build_object('Ringkasan',1,'Data User',0,'Data Partner',0),
    'Ani-Games-Ready-Laporan-CI.xlsx',
    encode(extensions.digest('admin043-ci-xlsx','sha256'),'hex'));
  IF coalesce((export_json->>'ok')::boolean,false) IS NOT TRUE
     OR (export_json->>'report_id') IS NULL THEN
    RAISE EXCEPTION 'ADMIN043_EXPORT_AUDIT_INSERT_FAILED: %',export_json;
  END IF;
END;
$admin043$;

\echo 'PASS: DB043 reports, export audit, revoke history and fresh-identity restore.';
