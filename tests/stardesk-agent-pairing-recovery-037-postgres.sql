\set ON_ERROR_STOP on

-- End-to-end disposable baseline through Partner 038, followed by additive Agent recovery 039.
\i tests/partner-admin-reporting-038-postgres-smoke.sql

-- The compact 031-036 Coin fixture omits the API runtime role as well as Agent tables.
DO $ensure_agent_runtime_role$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='ani_api_runtime') THEN
    CREATE ROLE ani_api_runtime NOLOGIN;
  END IF;
END;
$ensure_agent_runtime_role$;

-- Install the real additive 027/028 domain before exercising recovery 039.
\echo 'Install Windows Agent enrollment/device domain 027 and manual PC rates 028'
\i backend/android-db/migrations/027_windows_agent_domain.sql
\i backend/android-db/migrations/028_manual_pc_tariffs.sql

-- The compact 031 fixture creates only host-monitor columns on agent_devices.
-- Add the Windows Agent 027 columns that a real 027 installation already has.
ALTER TABLE androiddb_v0.agent_devices
  ADD COLUMN IF NOT EXISTS computer_name text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS windows_version text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS gpu_name text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS agent_version text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS paired_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE androiddb_v0.agent_devices
  ALTER COLUMN last_heartbeat_at DROP NOT NULL;

-- The compact E2E fixture omits the production audit table; create its required shape.
CREATE TABLE IF NOT EXISTS androiddb_v0.audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id),
  actor_family text NOT NULL,
  actor_id text NOT NULL,
  event_name text NOT NULL,
  target_id text,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

\echo 'Apply Agent pairing recovery migration 039'
\i backend/android-db/migrations/039_agent_pairing_orphan_recovery.sql

DO $agent_pair_recovery_037$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_admin_id uuid;
  v_agent_id uuid:=gen_random_uuid();
  v_pc_id uuid;
  v_token text:='agent-recovery-token-037-test';
  v_new_code text:='86420137';
  v_enroll jsonb;
  v_pair jsonb;
  v_enrollment androiddb_v0.agent_enrollments%ROWTYPE;
  v_device androiddb_v0.agent_devices%ROWTYPE;
  v_pc androiddb_v0.rental_pcs%ROWTYPE;
  v_pc_count_before integer;
  v_pc_count_after integer;
  v_live_agent_id uuid:=gen_random_uuid();
  v_live_pc_id uuid;
  v_live_token text:='agent-live-token-037-test';
  v_live_code text:='86420138';
  v_live_result jsonb;
  v_revoked_agent_id uuid:=gen_random_uuid();
  v_revoked_token text:='agent-revoked-token-037-test';
  v_revoked_code text:='86420139';
  v_revoked_blocked boolean:=false;
  v_takeover_agent_id uuid:=gen_random_uuid();
  v_takeover_token text:='agent-original-token-037-test';
  v_attacker_token text:='agent-attacker-token-037-test';
  v_takeover_code text:='86420140';
  v_takeover_blocked boolean:=false;
  v_fresh_agent_id uuid:=gen_random_uuid();
  v_fresh_token text:='agent-enrollment-deleted-token-037';
  v_fresh_code text:='86420141';
  v_fresh_pc_id uuid;
  v_fresh_enroll jsonb;
  v_fresh_pair jsonb;
  v_fresh_count_before integer;
  v_fresh_count_after integer;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  SELECT id INTO v_admin_id FROM public.admin_accounts LIMIT 1;
  IF v_admin_id IS NULL THEN
    RAISE EXCEPTION 'AGENT_RECOVERY_FIXTURE_ADMIN_MISSING';
  END IF;

  -- Simulate the broken state: enrollment says paired and retains rental_pc_id,
  -- but the matching agent_devices row was deleted.
  INSERT INTO androiddb_v0.rental_pcs(
    id,org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units
  ) VALUES(gen_random_uuid(),f.org_id,'Orphaned Agent PC','RTX 5060',8000,800)
  RETURNING id INTO v_pc_id;

  INSERT INTO androiddb_v0.agent_enrollments(
    agent_device_id,agent_token_hash,pair_code_hash,computer_name,
    windows_version,gpu_name,agent_version,status,expires_at,
    approved_by,approved_at,rental_pc_id
  ) VALUES(
    v_agent_id,
    encode(extensions.digest(v_token,'sha256'),'hex'),
    encode(extensions.digest('old-code-037','sha256'),'hex'),
    'RECOVERY-WINDOWS-PC','Windows test','RTX 5060','0.2.14',
    'paired',now()+interval '15 minutes',v_admin_id,now(),v_pc_id
  );

  v_enroll:=api.androiddb_v0_agent_enroll_request(
    v_agent_id,
    encode(extensions.digest(v_token,'sha256'),'hex'),
    encode(extensions.digest(v_new_code,'sha256'),'hex'),
    'RECOVERY-WINDOWS-PC','Windows test','RTX 5060','0.2.15'
  );
  IF v_enroll->>'paired'<>'false' OR v_enroll->>'status'<>'pending' THEN
    RAISE EXCEPTION 'ORPHANED_AGENT_DID_NOT_RETURN_TO_PENDING: %',v_enroll;
  END IF;

  SELECT * INTO v_enrollment
  FROM androiddb_v0.agent_enrollments
  WHERE agent_device_id=v_agent_id;
  IF v_enrollment.status<>'pending'
     OR v_enrollment.rental_pc_id<>v_pc_id
     OR v_enrollment.pair_code_hash<>encode(extensions.digest(v_new_code,'sha256'),'hex')
     OR v_enrollment.approved_by IS NOT NULL
     OR v_enrollment.approved_at IS NOT NULL THEN
    RAISE EXCEPTION 'ORPHANED_AGENT_ENROLLMENT_NOT_RESET_CORRECTLY';
  END IF;

  SELECT count(*) INTO v_pc_count_before
  FROM androiddb_v0.rental_pcs WHERE org_id=f.org_id;

  v_pair:=api.androiddb_v0_admin_agent_pair_manual(
    v_admin_id::text,v_new_code,'Ani Games Recovery RTX 5060','RTX 5060',75000,7500
  );
  IF v_pair->>'ok'<>'true'
     OR v_pair->>'paired'<>'true'
     OR v_pair->>'reused_rental_pc'<>'true'
     OR v_pair->>'rental_pc_id'<>v_pc_id::text
     OR (v_pair->>'hourly_coins')::numeric<>7500 THEN
    RAISE EXCEPTION 'OWNER_REPAIR_DID_NOT_REUSE_PC_OR_SAVE_NATIVE_COIN_RATE: %',v_pair;
  END IF;

  SELECT count(*) INTO v_pc_count_after
  FROM androiddb_v0.rental_pcs WHERE org_id=f.org_id;
  IF v_pc_count_after<>v_pc_count_before THEN
    RAISE EXCEPTION 'RECOVERY_CREATED_DUPLICATE_RENTAL_PC: before %, after %',
      v_pc_count_before,v_pc_count_after;
  END IF;

  SELECT * INTO v_pc FROM androiddb_v0.rental_pcs WHERE id=v_pc_id;
  IF v_pc.display_name<>'Ani Games Recovery RTX 5060'
     OR v_pc.hourly_rupiah<>75000
     OR v_pc.hourly_coin_units<>7500 THEN
    RAISE EXCEPTION 'RECOVERED_PC_TARIFF_OR_NAME_NOT_UPDATED';
  END IF;

  SELECT * INTO v_device
  FROM androiddb_v0.agent_devices
  WHERE id=v_agent_id;
  IF NOT FOUND OR v_device.rental_pc_id<>v_pc_id
     OR v_device.agent_token_hash<>encode(extensions.digest(v_token,'sha256'),'hex') THEN
    RAISE EXCEPTION 'RECOVERED_AGENT_DEVICE_ROW_NOT_RECREATED';
  END IF;

  SELECT * INTO v_enrollment
  FROM androiddb_v0.agent_enrollments
  WHERE agent_device_id=v_agent_id;
  IF v_enrollment.status<>'paired' OR v_enrollment.rental_pc_id<>v_pc_id THEN
    RAISE EXCEPTION 'RECOVERED_AGENT_ENROLLMENT_NOT_PAIRED';
  END IF;

  -- An active, non-revoked device is not reset merely because it polls enrollment.
  INSERT INTO androiddb_v0.rental_pcs(
    id,org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units
  ) VALUES(gen_random_uuid(),f.org_id,'Already Paired Agent','RTX 3060',7000,700)
  RETURNING id INTO v_live_pc_id;
  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,computer_name,status
  ) VALUES(
    v_live_agent_id,f.org_id,v_live_pc_id,
    encode(extensions.digest(v_live_token,'sha256'),'hex'),
    'ALREADY-PAIRED-PC','offline'
  );
  INSERT INTO androiddb_v0.agent_enrollments(
    agent_device_id,agent_token_hash,pair_code_hash,computer_name,
    windows_version,gpu_name,agent_version,status,expires_at,rental_pc_id
  ) VALUES(
    v_live_agent_id,
    encode(extensions.digest(v_live_token,'sha256'),'hex'),
    encode(extensions.digest(v_live_code,'sha256'),'hex'),
    'ALREADY-PAIRED-PC','Windows test','RTX 3060','0.2.15',
    'paired',now()+interval '15 minutes',v_live_pc_id
  );
  v_live_result:=api.androiddb_v0_agent_enroll_request(
    v_live_agent_id,
    encode(extensions.digest(v_live_token,'sha256'),'hex'),
    encode(extensions.digest('new-live-code-037','sha256'),'hex'),
    'ALREADY-PAIRED-PC','Windows test','RTX 3060','0.2.15'
  );
  IF v_live_result->>'paired'<>'true' THEN
    RAISE EXCEPTION 'ACTIVE_AGENT_PAIRING_WAS_UNEXPECTEDLY_RESET: %',v_live_result;
  END IF;
  SELECT * INTO v_enrollment
  FROM androiddb_v0.agent_enrollments WHERE agent_device_id=v_live_agent_id;
  IF v_enrollment.status<>'paired'
     OR v_enrollment.pair_code_hash<>encode(extensions.digest(v_live_code,'sha256'),'hex') THEN
    RAISE EXCEPTION 'ACTIVE_AGENT_ENROLLMENT_WAS_MODIFIED';
  END IF;

  -- Explicit Owner revocation remains terminal, including when its device row is absent.
  INSERT INTO androiddb_v0.agent_enrollments(
    agent_device_id,agent_token_hash,pair_code_hash,computer_name,
    windows_version,gpu_name,agent_version,status,expires_at
  ) VALUES(
    v_revoked_agent_id,
    encode(extensions.digest(v_revoked_token,'sha256'),'hex'),
    encode(extensions.digest(v_revoked_code,'sha256'),'hex'),
    'REVOKED-WINDOWS-PC','Windows test','RTX 5060','0.2.15',
    'revoked',now()+interval '15 minutes'
  );

  BEGIN
    PERFORM api.androiddb_v0_agent_enroll_request(
      v_revoked_agent_id,
      encode(extensions.digest(v_revoked_token,'sha256'),'hex'),
      encode(extensions.digest('revoked-new-code-037','sha256'),'hex'),
      'REVOKED-WINDOWS-PC','Windows test','RTX 5060','0.2.15'
    );
  EXCEPTION WHEN OTHERS THEN
    v_revoked_blocked:=SQLERRM='ANDROIDDB_V0_AGENT_REVOKED';
    IF NOT v_revoked_blocked THEN RAISE; END IF;
  END;
  IF NOT v_revoked_blocked THEN
    RAISE EXCEPTION 'REVOKED_AGENT_WAS_ALLOWED_TO_REENROLL';
  END IF;
  IF (SELECT status FROM androiddb_v0.agent_enrollments
      WHERE agent_device_id=v_revoked_agent_id)<>'revoked' THEN
    RAISE EXCEPTION 'REVOKED_AGENT_STATUS_WAS_CHANGED';
  END IF;

  -- Knowing a Device ID must not let a different token take over its orphaned enrollment.
  INSERT INTO androiddb_v0.agent_enrollments(
    agent_device_id,agent_token_hash,pair_code_hash,computer_name,
    windows_version,gpu_name,agent_version,status,expires_at
  ) VALUES(
    v_takeover_agent_id,
    encode(extensions.digest(v_takeover_token,'sha256'),'hex'),
    encode(extensions.digest(v_takeover_code,'sha256'),'hex'),
    'ORIGINAL-AGENT-PC','Windows test','RTX 5060','0.2.15',
    'paired',now()+interval '15 minutes'
  );

  BEGIN
    PERFORM api.androiddb_v0_agent_enroll_request(
      v_takeover_agent_id,
      encode(extensions.digest(v_attacker_token,'sha256'),'hex'),
      encode(extensions.digest('attacker-new-code-037','sha256'),'hex'),
      'ATTACKER-PC','Windows test','RTX 5060','0.2.15'
    );
  EXCEPTION WHEN OTHERS THEN
    v_takeover_blocked:=SQLERRM='ANDROIDDB_V0_AGENT_ENROLL_CONFLICT';
    IF NOT v_takeover_blocked THEN RAISE; END IF;
  END;
  IF NOT v_takeover_blocked THEN
    RAISE EXCEPTION 'DIFFERENT_TOKEN_TAKEOVER_WAS_ALLOWED';
  END IF;
  IF (SELECT agent_token_hash FROM androiddb_v0.agent_enrollments
      WHERE agent_device_id=v_takeover_agent_id)
       <>encode(extensions.digest(v_takeover_token,'sha256'),'hex')
     OR (SELECT status FROM androiddb_v0.agent_enrollments
      WHERE agent_device_id=v_takeover_agent_id)<>'paired' THEN
    RAISE EXCEPTION 'ORIGINAL_AGENT_IDENTITY_CHANGED_DURING_FAILED_TAKEOVER';
  END IF;

  -- When both Agent rows were deleted, a uniquely matching existing rental PC is reused.
  INSERT INTO androiddb_v0.rental_pcs(
    id,org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units
  ) VALUES(
    gen_random_uuid(),f.org_id,'PC Existing Without Agent Row','RTX 5060',80000,8000
  ) RETURNING id INTO v_fresh_pc_id;
  SELECT count(*) INTO v_fresh_count_before
  FROM androiddb_v0.rental_pcs WHERE org_id=f.org_id;

  v_fresh_enroll:=api.androiddb_v0_agent_enroll_request(
    v_fresh_agent_id,
    encode(extensions.digest(v_fresh_token,'sha256'),'hex'),
    encode(extensions.digest(v_fresh_code,'sha256'),'hex'),
    'FRESH-WINDOWS-PC','Windows test','RTX 5060','0.2.15'
  );
  IF v_fresh_enroll->>'paired'<>'false'
     OR v_fresh_enroll->>'status'<>'pending' THEN
    RAISE EXCEPTION 'FRESH_AGENT_ENROLLMENT_NOT_CREATED: %',v_fresh_enroll;
  END IF;

  v_fresh_pair:=api.androiddb_v0_admin_agent_pair_manual(
    v_admin_id::text,v_fresh_code,'PC Existing Without Agent Row','RTX 5060',80000,8000
  );
  IF v_fresh_pair->>'ok'<>'true'
     OR v_fresh_pair->>'reused_rental_pc'<>'true'
     OR v_fresh_pair->>'rental_pc_id'<>v_fresh_pc_id::text THEN
    RAISE EXCEPTION 'DELETED_ENROLLMENT_DID_NOT_REUSE_EXACT_ORPHAN_PC: %',v_fresh_pair;
  END IF;
  SELECT count(*) INTO v_fresh_count_after
  FROM androiddb_v0.rental_pcs WHERE org_id=f.org_id;
  IF v_fresh_count_after<>v_fresh_count_before THEN
    RAISE EXCEPTION 'DELETED_ENROLLMENT_CREATED_DUPLICATE_PC';
  END IF;
END;
$agent_pair_recovery_037$;

\echo 'PASS: orphaned Agent can request fresh Owner approval, existing PC is reused, active Agents remain paired, and revoked Agents stay blocked.'
