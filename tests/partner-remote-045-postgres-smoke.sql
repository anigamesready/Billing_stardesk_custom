\set ON_ERROR_STOP on

-- Recreate the isolated, disposable DB044 baseline and its active PC schedule fixture.
\i tests/admin-daily-rental-044-postgres-smoke.sql

-- Match the live rollout order: Remote 045 was already applied first.
\echo 'Apply the Remote-only 045 migration on top of DB044'
\i backend/android-db/migrations/045_remote_public_pc_session_estimate.sql

DO $assert_remote045$
DECLARE
  v_schema text;
  v_source text;
BEGIN
  SELECT schema_version,source_ref INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE;
  IF v_schema<>'androiddb_v0_044_admin_daily_rental_pc_schedule'
     OR v_source<>'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'
     OR position('public_session_estimate' IN pg_get_functiondef(
       'api.androiddb_v0_remote_dashboard(text)'::regprocedure))=0 THEN
    RAISE EXCEPTION 'PARTNER_SMOKE_REMOTE_045_BASELINE_NOT_RECREATED';
  END IF;
END;
$assert_remote045$;

\echo 'Apply Partner compatibility follow-up without changing DB044 schema marker'
\i backend/android-db/migrations/045_partner_remote_public_pc_session_estimate.sql

DO $partner_remote_045$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_other_account uuid:=gen_random_uuid();
  v_other_client_session uuid:=gen_random_uuid();
  v_other_wallet uuid:=gen_random_uuid();
  v_other_lot uuid:=gen_random_uuid();
  v_other_token text:='test-anonymous-public-estimate-renter';
  v_session_id uuid;
  v_agent_id uuid;
  v_dashboard jsonb;
  v_pc jsonb;
  v_estimate jsonb;
  v_server_time timestamptz;
  v_finish_at timestamptz;
  v_remaining numeric;
  v_expected_remaining numeric;
  v_expected_keys integer;
  v_host_count integer;
  v_function record;
  v_missing text[]:='{}'::text[];
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.org_id IS NULL THEN
    RAISE EXCEPTION 'PARTNER_REMOTE_045_FIXTURE_NOT_FOUND';
  END IF;

  SELECT s.id,s.agent_device_id
    INTO v_session_id,v_agent_id
  FROM androiddb_v0.coin_rental_sessions s
  WHERE s.org_id=f.org_id
    AND s.rental_pc_id=f.pc_id
    AND s.idempotency_key='admin044-current-live'
    AND s.status='connected';
  IF v_session_id IS NULL OR v_agent_id IS NULL THEN
    RAISE EXCEPTION 'PARTNER_REMOTE_045_CONNECTED_SESSION_FIXTURE_MISSING';
  END IF;

  -- A second active renter in the same organization reads the shared PC card.
  -- It must not receive the first renter's account, code, name, or session ID.
  INSERT INTO androiddb_v0.rental_accounts(id,org_id,code,status)
  VALUES(v_other_account,f.org_id,'TEST-PUBLIC-ESTIMATE-OTHER-RENTER','active');

  INSERT INTO androiddb_v0.client_sessions(id,rental_account_id,token_hash,expires_at)
  VALUES(
    v_other_client_session,
    v_other_account,
    encode(extensions.digest(v_other_token,'sha256'),'hex'),
    clock_timestamp()+interval '1 day'
  );

  INSERT INTO androiddb_v0.coin_wallets(id,rental_account_id,balance)
  VALUES(v_other_wallet,v_other_account,300);

  INSERT INTO androiddb_v0.coin_lots(id,wallet_id,original_coins,remaining_coins,expires_at)
  VALUES(v_other_lot,v_other_wallet,300,300,clock_timestamp()+interval '7 days');

  -- A different authenticated renter can see the public estimate on the active PC.
  v_dashboard:=api.androiddb_v0_remote_dashboard(v_other_token);
  SELECT count(*) INTO v_host_count
  FROM jsonb_array_elements(v_dashboard->'hosts') AS rows(value)
  WHERE value->>'device_id'=f.pc_id::text;
  IF v_host_count<>1 THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_MUST_RETURN_ONE_ROW_PER_PC: % rows',v_host_count;
  END IF;
  SELECT value INTO v_pc
  FROM jsonb_array_elements(v_dashboard->'hosts') AS rows(value)
  WHERE value->>'device_id'=f.pc_id::text
    AND value->>'client_id'=v_agent_id::text;

  v_estimate:=v_pc->'public_session_estimate';
  IF v_pc IS NULL OR v_estimate IS NULL OR v_estimate='null'::jsonb THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_REQUIRES_CONNECTED_ACTIVE_HOST: %',v_pc;
  END IF;

  SELECT count(*) INTO v_expected_keys FROM jsonb_object_keys(v_estimate);
  IF v_expected_keys<>3
     OR NOT (v_estimate ? 'remaining_coins')
     OR NOT (v_estimate ? 'remaining_seconds')
     OR NOT (v_estimate ? 'finish_at') THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_MUST_EXPOSE_EXACTLY_THREE_FIELDS: %',v_estimate;
  END IF;

  v_server_time:=(v_dashboard->>'server_time')::timestamptz;
  v_finish_at:=(v_estimate->>'finish_at')::timestamptz;
  v_remaining:=(v_estimate->>'remaining_coins')::numeric;
  IF v_server_time IS NULL OR v_finish_at IS NULL
     OR v_remaining<=0
     OR (v_estimate->>'remaining_seconds')::bigint<=0
     OR v_finish_at<=v_server_time THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_VALUES_INVALID: %',v_estimate;
  END IF;

  SELECT greatest(
    0::numeric,
    coalesce(sum(l.remaining_coins),0)::numeric-round(
      s.hourly_coin_units::numeric
        *greatest(0::numeric,extract(epoch FROM (v_server_time-s.last_billed_at)))/3600,
      8
    )
  )
  INTO v_expected_remaining
  FROM androiddb_v0.coin_rental_sessions s
  JOIN androiddb_v0.coin_wallets w ON w.rental_account_id=s.rental_account_id
  JOIN androiddb_v0.coin_lots l ON l.wallet_id=w.id
  WHERE s.id=v_session_id
    AND l.expires_at>v_server_time
    AND l.remaining_coins>0
  GROUP BY s.hourly_coin_units,s.last_billed_at;

  IF abs(v_remaining-v_expected_remaining)>0.05 THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_REMAINING_COIN_MISMATCH: expected %, got %',
      v_expected_remaining,v_remaining;
  END IF;
  IF abs(
    (v_estimate->>'remaining_seconds')::numeric
      -ceil(extract(epoch FROM (v_finish_at-v_server_time)))
  )>1 THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_SECONDS_FINISH_NOT_ALIGNED';
  END IF;

  -- The estimate must never carry a key which could identify the renter/session.
  IF EXISTS(
    SELECT 1 FROM jsonb_object_keys(v_estimate) AS keys(k)
    WHERE lower(k) LIKE '%user%'
       OR lower(k) LIKE '%renter%'
       OR lower(k) LIKE '%account%'
       OR lower(k) LIKE '%session%'
       OR lower(k) LIKE '%client%'
       OR lower(k) LIKE '%name%'
       OR lower(k) LIKE '%code%'
       OR lower(k) LIKE '%identity%'
  ) THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_EXPOSES_RENTER_IDENTITY: %',v_estimate;
  END IF;

  -- Unconfirmed/unknown Host state must suppress the public estimate.
  UPDATE androiddb_v0.agent_devices
  SET stardesk_session_active=false,stardesk_session_state='unknown'
  WHERE id=v_agent_id;
  v_dashboard:=api.androiddb_v0_remote_dashboard(v_other_token);
  SELECT value INTO v_pc
  FROM jsonb_array_elements(v_dashboard->'hosts') AS rows(value)
  WHERE value->>'device_id'=f.pc_id::text
    AND value->>'client_id'=v_agent_id::text;
  IF coalesce(v_pc->'public_session_estimate','null'::jsonb)<>'null'::jsonb THEN
    RAISE EXCEPTION 'PUBLIC_PC_ESTIMATE_SHOULD_NOT_APPEAR_WHEN_HOST_STATE_UNKNOWN';
  END IF;

  -- DB041 created Partner functions; DB045 must preserve runtime-only access.
  FOR v_function IN
    SELECT * FROM (VALUES
      ('api.androiddb_v0_partner_register_client(text,text,text,text)'),
      ('api.androiddb_v0_partner_registrations(text,integer)'),
      ('api.androiddb_v0_partner_members(text,integer)'),
      ('api.androiddb_v0_partner_context(text)'),
      ('api.androiddb_v0_partner_claim_create(text,bigint,text,text)'),
      ('api.androiddb_v0_partner_history(text,integer)')
    ) AS fn(signature)
  LOOP
    IF to_regprocedure(v_function.signature) IS NULL
       OR NOT has_function_privilege('stardesk_v0_runtime',to_regprocedure(v_function.signature),'EXECUTE') THEN
      v_missing:=array_append(v_missing,v_function.signature);
    END IF;
  END LOOP;
  IF cardinality(v_missing)>0 THEN
    RAISE EXCEPTION 'PARTNER_045_RUNTIME_GRANT_MISSING: %',array_to_string(v_missing,',');
  END IF;

  -- The compatibility patch deliberately preserves DB044 so Admin 044 and
  -- the earlier Remote 045 updater continue to accept this installation.
  IF (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)
       <>'androiddb_v0_044_admin_daily_rental_pc_schedule'
     OR (SELECT source_ref FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)
       <>'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045' THEN
    RAISE EXCEPTION 'PARTNER_REMOTE_045_MUST_PRESERVE_DB044_METADATA';
  END IF;

  RAISE NOTICE 'PASS: Partner sees the Remote 045 estimate sequence, DB044 marker stays intact, renter identity remains hidden, and Partner 041 RPC grants are intact.';
END;
$partner_remote_045$;

\echo 'PASS: Partner RPC allowlist + DB044/Remote045 compatibility follow-up.'
