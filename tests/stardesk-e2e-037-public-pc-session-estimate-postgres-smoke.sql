\set ON_ERROR_STOP on

-- Start with the established disposable PostgreSQL 031-034 end-to-end fixture.
\i tests/stardesk-e2e-034-rp10-postgres-smoke.sql

-- This focused 037 fixture simulates the native-Coin 036 contract for the target
-- PC/session/wallet rows only. Migration 036 has its own dependency chain and is not
-- replayed here; the real 034 Remote dashboard function is the input to 037.
DO $roles$
BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='stardesk_v0_login') THEN
    CREATE ROLE stardesk_v0_login NOLOGIN;
  END IF;
END;
$roles$;

CREATE TABLE private.stardesk_custom_install_meta (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  schema_version text NOT NULL,
  runtime_role text NOT NULL,
  api_login_role text NOT NULL,
  source_ref text NOT NULL,
  installed_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE androiddb_v0.coin_unit_config
  DROP CONSTRAINT IF EXISTS coin_unit_config_coin_scale_check;
UPDATE androiddb_v0.coin_unit_config
SET coin_scale=1,coin_price_rupiah=10
WHERE singleton IS TRUE;
ALTER TABLE androiddb_v0.coin_rental_sessions
  DROP CONSTRAINT IF EXISTS coin_rental_sessions_coin_scale_check;
UPDATE androiddb_v0.coin_rental_sessions SET coin_scale=1;
UPDATE androiddb_v0.rental_pcs
SET hourly_rupiah=6000,hourly_coin_units=60000
WHERE id=(SELECT pc_id FROM e2e_host_state_fixture LIMIT 1);

INSERT INTO private.stardesk_custom_install_meta(
  singleton,schema_version,runtime_role,api_login_role,source_ref
) VALUES(true,'androiddb_v0_036_coin_native_rp10',
  'stardesk_v0_runtime','stardesk_v0_login','ci-smoke-native-coin-036');

\i backend/android-db/migrations/037_public_pc_session_estimate.sql

CREATE TEMP TABLE public_pc_estimate_fixture AS
SELECT * FROM e2e_host_state_fixture LIMIT 1;

DO $public_estimate_smoke$
DECLARE
  f public_pc_estimate_fixture%ROWTYPE;
  renter_b_id uuid:=gen_random_uuid();
  renter_b_client_id uuid:=gen_random_uuid();
  renter_b_wallet_id uuid:=gen_random_uuid();
  renter_b_lot_id uuid:=gen_random_uuid();
  coin_session_id uuid:=gen_random_uuid();
  client_token_b text:='test-public-pc-estimate-renter-b';
  session_rate numeric;
  expected_remaining numeric;
  expected_seconds bigint;
  dashboard jsonb;
  pc_row jsonb;
  estimate jsonb;
  estimate_keys integer;
  forbidden_keys text[];
BEGIN
  SELECT * INTO f FROM public_pc_estimate_fixture;

  INSERT INTO androiddb_v0.rental_accounts(id,org_id,code,status)
    VALUES(renter_b_id,f.org_id,'TEST-PUBLIC-PC-RENTER-B','active');

  INSERT INTO androiddb_v0.client_sessions(id,rental_account_id,token_hash,expires_at)
    VALUES(
      renter_b_client_id,
      renter_b_id,
      encode(extensions.digest(client_token_b,'sha256'),'hex'),
      clock_timestamp()+interval '1 day'
    );

  INSERT INTO androiddb_v0.coin_wallets(id,rental_account_id,balance)
    VALUES(renter_b_wallet_id,renter_b_id,1200);

  INSERT INTO androiddb_v0.coin_lots(id,wallet_id,original_coins,remaining_coins,expires_at)
    VALUES(renter_b_lot_id,renter_b_wallet_id,1200,1200,clock_timestamp()+interval '7 days');

  SELECT hourly_coin_units::numeric/100 INTO session_rate
  FROM androiddb_v0.rental_pcs WHERE id=f.pc_id;
  IF session_rate IS NULL OR session_rate<=0 THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_FIXTURE_HAS_NO_VALID_RATE';
  END IF;

  UPDATE androiddb_v0.agent_devices
  SET stardesk_session_active=true,
      stardesk_session_state='active',
      last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp()
  WHERE id=f.agent_id;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,
    requested_at,request_expires_at,connected_at,last_billed_at,debited_coin_units
  ) VALUES(
    coin_session_id,f.org_id,renter_b_id,f.pc_id,f.agent_id,renter_b_client_id,
    'connected','ci-public-pc-estimate-037',session_rate::bigint,1,
    clock_timestamp()-interval '35 minutes',
    clock_timestamp()+interval '55 seconds',
    clock_timestamp()-interval '30 minutes',
    clock_timestamp()-interval '30 minutes',
    0
  );

  expected_remaining:=greatest(0,1200-round(session_rate*1800/3600,8));
  expected_seconds:=ceil(expected_remaining*3600/session_rate)::bigint;

  -- A different authenticated renter in the same organization must see the PC
  -- estimate, without learning the renter B's identity or session identifiers.
  dashboard:=api.androiddb_v0_remote_dashboard(f.client_token);
  SELECT value INTO pc_row
  FROM jsonb_array_elements(dashboard->'hosts') AS h(value)
  WHERE value->>'device_id'=f.pc_id::text;
  IF pc_row IS NULL THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_HOST_ROW_NOT_RETURNED';
  END IF;
  estimate:=pc_row->'public_session_estimate';
  IF estimate IS NULL OR estimate='null'::jsonb THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_MISSING_FOR_CONNECTED_ACTIVE_PC: %',pc_row;
  END IF;
  IF abs((estimate->>'remaining_coins')::numeric-expected_remaining)>0.001 THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_REMAINING_COIN_MISMATCH: expected approximately %, got %',
      expected_remaining,estimate->>'remaining_coins';
  END IF;
  IF (estimate->>'remaining_seconds')::bigint<>expected_seconds THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_SECONDS_MISMATCH: expected %, got %',
      expected_seconds,estimate->>'remaining_seconds';
  END IF;
  IF abs(extract(epoch FROM ((estimate->>'finish_at')::timestamptz-(dashboard->>'server_time')::timestamptz))-expected_seconds)>1 THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_FINISH_TIME_NOT_ALIGNED_TO_SERVER_CLOCK';
  END IF;

  SELECT count(*) INTO estimate_keys FROM jsonb_object_keys(estimate);
  IF estimate_keys<>3 THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_MUST_EXPOSE_EXACTLY_THREE_FIELDS: %',estimate;
  END IF;
  SELECT array_agg(k) INTO forbidden_keys
  FROM jsonb_object_keys(estimate) AS fields(k)
  WHERE lower(k) LIKE '%user%'
     OR lower(k) LIKE '%renter%'
     OR lower(k) LIKE '%account%'
     OR lower(k) LIKE '%session%'
     OR lower(k) LIKE '%client%'
     OR lower(k) LIKE '%name%'
     OR lower(k) LIKE '%code%'
     OR lower(k) LIKE '%identity%';
  IF forbidden_keys IS NOT NULL THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_EXPOSES_PRIVATE_IDENTITY_FIELDS: %',forbidden_keys;
  END IF;

  -- A requested reservation must not show an estimate until the host is truly active.
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='requested',connected_at=NULL,last_billed_at=NULL
  WHERE id=coin_session_id;
  dashboard:=api.androiddb_v0_remote_dashboard(f.client_token);
  SELECT value INTO pc_row
  FROM jsonb_array_elements(dashboard->'hosts') AS h(value)
  WHERE value->>'device_id'=f.pc_id::text;
  IF coalesce(pc_row->'public_session_estimate','null'::jsonb)<>'null'::jsonb THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_SHOULD_NOT_APPEAR_FOR_REQUESTED_SESSION';
  END IF;

  -- Unknown/idle host state must suppress the estimate even if a stale connected row exists.
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='connected',connected_at=clock_timestamp(),last_billed_at=clock_timestamp()
  WHERE id=coin_session_id;
  UPDATE androiddb_v0.agent_devices
  SET stardesk_session_active=false,stardesk_session_state='unknown'
  WHERE id=f.agent_id;
  dashboard:=api.androiddb_v0_remote_dashboard(f.client_token);
  SELECT value INTO pc_row
  FROM jsonb_array_elements(dashboard->'hosts') AS h(value)
  WHERE value->>'device_id'=f.pc_id::text;
  IF coalesce(pc_row->'public_session_estimate','null'::jsonb)<>'null'::jsonb THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_SHOULD_NOT_APPEAR_WHEN_HOST_STATE_UNKNOWN';
  END IF;

  RAISE NOTICE 'PASS: a different same-organization Remote user sees only remaining Coin/time on a CONNECTED + ACTIVE PC; no renter identity is present; requested/unknown sessions expose no estimate.';
END;
$public_estimate_smoke$;
