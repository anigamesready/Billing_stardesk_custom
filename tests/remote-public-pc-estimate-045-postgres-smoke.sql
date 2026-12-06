\set ON_ERROR_STOP on

-- Reuse the verified DB 031-044 disposable fixture; do not create a second schema baseline.
\i tests/admin-daily-rental-044-postgres-smoke.sql

\echo 'Apply additive Remote 045 public Coin/time estimate to the DB 044 fixture'
\i backend/android-db/migrations/045_remote_public_pc_session_estimate.sql

DO $remote045$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  renter_b_id uuid:=gen_random_uuid();
  renter_b_client_id uuid:=gen_random_uuid();
  client_token_b text:='test-remote-045-public-estimate-renter-b';
  live_session_id uuid;
  live_agent_id uuid;
  live_account_id uuid;
  live_wallet_id uuid;
  dashboard jsonb;
  pc_row jsonb;
  estimate jsonb;
  expected_coins numeric;
  estimate_keys integer;
  forbidden_keys text[];
  elapsed_to_finish numeric;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.org_id IS NULL THEN RAISE EXCEPTION 'REMOTE045_FIXTURE_NOT_FOUND'; END IF;

  SELECT id,agent_device_id,rental_account_id
    INTO live_session_id,live_agent_id,live_account_id
  FROM androiddb_v0.coin_rental_sessions
  WHERE org_id=f.org_id AND rental_pc_id=f.pc_id AND status='connected'
  ORDER BY connected_at DESC NULLS LAST,requested_at DESC
  LIMIT 1;
  IF live_session_id IS NULL OR live_agent_id IS NULL OR live_account_id IS NULL THEN
    RAISE EXCEPTION 'REMOTE045_CONNECTED_SESSION_FIXTURE_MISSING';
  END IF;

  SELECT id INTO live_wallet_id
  FROM androiddb_v0.coin_wallets
  WHERE rental_account_id=live_account_id;
  IF live_wallet_id IS NULL THEN
    RAISE EXCEPTION 'REMOTE045_SESSION_WALLET_FIXTURE_MISSING';
  END IF;

  -- Preserve one precisely controlled, valid FIFO Coin lot for this active PC session.
  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=0
  WHERE wallet_id=live_wallet_id AND id<>f.lot_id;
  UPDATE androiddb_v0.coin_lots
  SET original_coins=600,remaining_coins=600,
      expires_at=clock_timestamp()+interval '2 days'
  WHERE id=f.lot_id AND wallet_id=live_wallet_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'REMOTE045_FIXTURE_COIN_LOT_MISSING';
  END IF;
  UPDATE androiddb_v0.coin_wallets
  SET balance=600,updated_at=clock_timestamp()
  WHERE id=live_wallet_id;

  UPDATE androiddb_v0.coin_rental_sessions
  SET hourly_coin_units=600,
      last_billed_at=clock_timestamp()-interval '30 minutes',
      connected_at=clock_timestamp()-interval '30 minutes',
      requested_at=clock_timestamp()+interval '1 minute'
  WHERE id=live_session_id;
  UPDATE androiddb_v0.agent_devices
  SET status='online',revoked_at=NULL,
      stardesk_session_active=true,stardesk_session_state='active',
      last_heartbeat_at=clock_timestamp(),last_ui_monitor_at=clock_timestamp()
  WHERE id=live_agent_id;

  INSERT INTO androiddb_v0.rental_accounts(id,org_id,code,status)
  VALUES(renter_b_id,f.org_id,'TEST-REMOTE-045-'||upper(left(replace(gen_random_uuid()::text,'-',''),12)),'active');
  INSERT INTO androiddb_v0.client_sessions(id,rental_account_id,token_hash,expires_at)
  VALUES(
    renter_b_client_id,
    renter_b_id,
    encode(extensions.digest(client_token_b,'sha256'),'hex'),
    clock_timestamp()+interval '1 day'
  );

  expected_coins:=600-600*1800/3600;
  dashboard:=api.androiddb_v0_remote_dashboard(client_token_b);
  SELECT value INTO pc_row
  FROM jsonb_array_elements(dashboard->'hosts') AS host(value)
  WHERE value->>'client_id'=live_agent_id::text;
  IF pc_row IS NULL THEN
    RAISE EXCEPTION 'REMOTE045_OTHER_RENTER_PC_AGENT_ROW_MISSING: agent %',live_agent_id;
  END IF;
  IF pc_row->>'device_id'<>f.pc_id::text THEN
    RAISE EXCEPTION 'REMOTE045_PUBLIC_ESTIMATE_PC_MAPPING_MISMATCH: %',pc_row;
  END IF;
  estimate:=pc_row->'public_session_estimate';
  IF estimate IS NULL OR estimate='null'::jsonb THEN
    RAISE EXCEPTION 'REMOTE045_OTHER_RENTER_SEES_ESTIMATE: missing public projection, PC row=%',pc_row;
  END IF;

  IF abs((estimate->>'remaining_coins')::numeric-expected_coins)>0.05 THEN
    RAISE EXCEPTION 'REMOTE045_REMAINING_COIN_MISMATCH: expected %, got %',
      expected_coins,estimate->>'remaining_coins';
  END IF;
  IF (estimate->>'remaining_seconds')::bigint NOT BETWEEN 1770 AND 1800 THEN
    RAISE EXCEPTION 'REMOTE045_REMAINING_SECONDS_MISMATCH: %',estimate->>'remaining_seconds';
  END IF;

  elapsed_to_finish:=extract(epoch FROM (
    (estimate->>'finish_at')::timestamptz-(dashboard->>'server_time')::timestamptz
  ));
  IF elapsed_to_finish NOT BETWEEN 1770 AND 1800 THEN
    RAISE EXCEPTION 'REMOTE045_FINISH_AT_NOT_ALIGNED_TO_SERVER_CLOCK: %',elapsed_to_finish;
  END IF;

  SELECT count(*) INTO estimate_keys FROM jsonb_object_keys(estimate);
  IF estimate_keys<>3 THEN
    RAISE EXCEPTION 'REMOTE045_ONLY_THREE_PUBLIC_FIELDS: %',estimate;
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
     OR lower(k) LIKE '%identity%'
     OR lower(k) LIKE '%device%'
     OR lower(k) LIKE '%pc%';
  IF forbidden_keys IS NOT NULL THEN
    RAISE EXCEPTION 'REMOTE045_PUBLIC_ESTIMATE_LEAKS_PRIVATE_FIELDS: %',forbidden_keys;
  END IF;

  UPDATE androiddb_v0.coin_rental_sessions
  SET status='requested',connected_at=NULL,last_billed_at=NULL
  WHERE id=live_session_id;
  dashboard:=api.androiddb_v0_remote_dashboard(client_token_b);
  SELECT value INTO pc_row
  FROM jsonb_array_elements(dashboard->'hosts') AS host(value)
  WHERE value->>'client_id'=live_agent_id::text;
  IF coalesce(pc_row->'public_session_estimate','null'::jsonb)<>'null'::jsonb THEN
    RAISE EXCEPTION 'REMOTE045_REQUESTED_SESSION_HAS_NO_ESTIMATE';
  END IF;

  UPDATE androiddb_v0.coin_rental_sessions
  SET status='connected',connected_at=clock_timestamp(),last_billed_at=clock_timestamp()
  WHERE id=live_session_id;
  UPDATE androiddb_v0.agent_devices
  SET stardesk_session_state='unknown',stardesk_session_active=false
  WHERE id=live_agent_id;
  dashboard:=api.androiddb_v0_remote_dashboard(client_token_b);
  SELECT value INTO pc_row
  FROM jsonb_array_elements(dashboard->'hosts') AS host(value)
  WHERE value->>'client_id'=live_agent_id::text;
  IF coalesce(pc_row->'public_session_estimate','null'::jsonb)<>'null'::jsonb THEN
    RAISE EXCEPTION 'REMOTE045_UNKNOWN_HOST_HAS_NO_ESTIMATE';
  END IF;

  RAISE NOTICE 'PASS: DB 044 public Coin/time estimate privacy regression';
END;
$remote045$;
