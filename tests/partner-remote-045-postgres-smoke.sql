\set ON_ERROR_STOP on

-- Recreate the isolated, disposable DB044 baseline and its active PC schedule fixture.
\i tests/admin-daily-rental-044-postgres-smoke.sql

\echo 'Apply additive Partner/Remote public estimate migration 045'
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

  RAISE NOTICE 'PASS: a different authenticated renter sees remaining Coin/time for a CONNECTED + ACTIVE PC, the public estimate has exactly three anonymous fields, unknown Host state hides it, and all Partner 041 RPC grants remain intact.';
END;
$partner_remote_045$;

\echo 'PASS: Partner RPC database grants and anonymized Remote public Coin/time estimate on DB045.'


-- DB060: PC cards require one valid, non-revoked Agent. Offline paired PCs remain visible.
-- This test fixture advances only the metadata marker to the supported DB048/056
-- baseline; DB060 itself only replaces the Remote dashboard Agent join.
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_048_agent_pulse_request_batch',
    source_ref='WOL_MULTI_PC_056'
WHERE singleton IS TRUE;

\echo 'Apply DB060 active-Agent-only Remote PC inventory join'
\i backend/android-db/migrations/060_remote_pc_inventory_active_agent.sql

DO $remote_pc_inventory_060$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_account_id uuid:=gen_random_uuid();
  v_client_session_id uuid:=gen_random_uuid();
  v_token text:='test-remote-pc-inventory-060';
  v_old_agent_id uuid:=gen_random_uuid();
  v_current_agent_id uuid;
  v_offline_pc_id uuid:=gen_random_uuid();
  v_offline_agent_id uuid:=gen_random_uuid();
  v_revoked_pc_id uuid:=gen_random_uuid();
  v_revoked_agent_id uuid:=gen_random_uuid();
  v_unpaired_pc_id uuid:=gen_random_uuid();
  v_dashboard jsonb;
  v_count integer;
  v_host jsonb;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.org_id IS NULL THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_FIXTURE_MISSING';
  END IF;

  INSERT INTO androiddb_v0.rental_accounts(id,org_id,code,status)
  VALUES(v_account_id,f.org_id,'TEST-PC-INVENTORY-060','active');
  INSERT INTO androiddb_v0.client_sessions(
    id,rental_account_id,token_hash,expires_at
  ) VALUES(
    v_client_session_id,v_account_id,
    encode(extensions.digest(v_token,'sha256'),'hex'),
    clock_timestamp()+interval '1 day'
  );

  -- A restored PC can retain a historical revoked Agent row. The active Agent
  -- must win, and the Remote response must still contain exactly one card.
  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,computer_name,windows_version,
    gpu_name,agent_version,status,last_heartbeat_at,paired_at,updated_at,revoked_at
  ) VALUES(
    v_old_agent_id,f.org_id,f.pc_id,
    encode(extensions.digest('remote-pc-inventory-old-revoked-060','sha256'),'hex'),
    'CI-OLD-REVOKED-060','Windows CI','GTX1650','0.3.0-ci','revoked',
    clock_timestamp()-interval '1 day',clock_timestamp()-interval '30 days',
    clock_timestamp()-interval '1 day',clock_timestamp()-interval '1 day'
  );

  SELECT d.id INTO v_current_agent_id
  FROM androiddb_v0.agent_devices d
  WHERE d.rental_pc_id=f.pc_id AND d.org_id=f.org_id
    AND d.revoked_at IS NULL AND d.status IS DISTINCT FROM 'revoked'
  ORDER BY d.updated_at DESC NULLS LAST,d.id DESC
  LIMIT 1;
  IF v_current_agent_id IS NULL THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_VALID_AGENT_FIXTURE_MISSING';
  END IF;

  -- A paired but offline Agent is still a real PC and must remain visible.
  INSERT INTO androiddb_v0.rental_pcs(
    id,org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units,enabled
  ) VALUES(
    v_offline_pc_id,f.org_id,'CI-OFFLINE-PAIRED-060','GTX1650',5500,550,true
  );
  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,computer_name,windows_version,
    gpu_name,agent_version,status,last_heartbeat_at,paired_at,updated_at,revoked_at
  ) VALUES(
    v_offline_agent_id,f.org_id,v_offline_pc_id,
    encode(extensions.digest('remote-pc-inventory-offline-060','sha256'),'hex'),
    'CI-OFFLINE-PAIRED-060','Windows CI','GTX1650','0.3.0-ci','offline',
    clock_timestamp()-interval '3 hours',clock_timestamp()-interval '3 hours',
    clock_timestamp()-interval '3 hours',NULL
  );

  -- A PC with only a revoked Agent must not be listed for renters.
  INSERT INTO androiddb_v0.rental_pcs(
    id,org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units,enabled
  ) VALUES(
    v_revoked_pc_id,f.org_id,'CI-REVOKED-ONLY-060','GTX1650',5500,550,true
  );
  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,computer_name,windows_version,
    gpu_name,agent_version,status,last_heartbeat_at,paired_at,updated_at,revoked_at
  ) VALUES(
    v_revoked_agent_id,f.org_id,v_revoked_pc_id,
    encode(extensions.digest('remote-pc-inventory-revoked-060','sha256'),'hex'),
    'CI-REVOKED-ONLY-060','Windows CI','GTX1650','0.3.0-ci','revoked',
    clock_timestamp()-interval '1 day',clock_timestamp()-interval '30 days',
    clock_timestamp()-interval '1 day',clock_timestamp()-interval '1 day'
  );

  -- A PC record without any Agent is also not a renter-selectable PC.
  INSERT INTO androiddb_v0.rental_pcs(
    id,org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units,enabled
  ) VALUES(
    v_unpaired_pc_id,f.org_id,'CI-UNPAIRED-060','GTX1650',5500,550,true
  );

  v_dashboard:=api.androiddb_v0_remote_dashboard(v_token);
  IF coalesce((v_dashboard->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_DASHBOARD_FAILED: %',v_dashboard;
  END IF;

  SELECT count(*) INTO v_count
  FROM jsonb_array_elements(v_dashboard->'hosts') AS x(value)
  WHERE value->>'device_id'=f.pc_id::text;
  IF v_count<>1 THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_RESTORED_PC_CARD_COUNT_INVALID: %',v_count;
  END IF;

  SELECT value INTO v_host
  FROM jsonb_array_elements(v_dashboard->'hosts') AS x(value)
  WHERE value->>'device_id'=f.pc_id::text;
  IF v_host->>'client_id'<>v_current_agent_id::text THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_CURRENT_AGENT_NOT_SELECTED: %',v_host;
  END IF;

  SELECT count(*) INTO v_count
  FROM jsonb_array_elements(v_dashboard->'hosts') AS x(value)
  WHERE value->>'device_id'=v_offline_pc_id::text;
  IF v_count<>1 THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_PAIRED_OFFLINE_PC_HIDDEN: %',v_count;
  END IF;
  SELECT value INTO v_host
  FROM jsonb_array_elements(v_dashboard->'hosts') AS x(value)
  WHERE value->>'device_id'=v_offline_pc_id::text;
  IF v_host->>'client_id'<>v_offline_agent_id::text
     OR coalesce((v_host->>'host_agent_online')::boolean,true) IS NOT FALSE THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_OFFLINE_PAIRED_PC_STATE_INVALID: %',v_host;
  END IF;

  SELECT count(*) INTO v_count
  FROM jsonb_array_elements(v_dashboard->'hosts') AS x(value)
  WHERE value->>'device_id'=v_revoked_pc_id::text;
  IF v_count<>0 THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_REVOKED_ONLY_PC_STILL_VISIBLE: %',v_count;
  END IF;

  SELECT count(*) INTO v_count
  FROM jsonb_array_elements(v_dashboard->'hosts') AS x(value)
  WHERE value->>'device_id'=v_unpaired_pc_id::text;
  IF v_count<>0 THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_UNPAIRED_PC_STILL_VISIBLE: %',v_count;
  END IF;

  RAISE NOTICE 'PASS: one card for the restored PC; current Agent wins over historical revoked Agent; paired-offline PC remains visible; revoked-only and unpaired PC records are hidden.';
END;
$remote_pc_inventory_060$;

\echo 'PASS: DB060 excludes stale revoked/unpaired PC cards without hiding paired offline PCs or changing PC/session history.'
