\set ON_ERROR_STOP on

-- Run the production 031-043 disposable PostgreSQL baseline and its Agent/report checks.
\i tests/admin-report-agent-fallback-043-postgres-smoke.sql

\echo 'Apply additive Admin daily-rental and PC-schedule migration 044'
\i backend/android-db/migrations/044_admin_daily_rental_pc_schedule.sql

DO $admin044$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_admin_id uuid:=gen_random_uuid();
  v_agent_id uuid;
  v_session_one uuid:=gen_random_uuid();
  v_session_two uuid:=gen_random_uuid();
  v_live_session uuid:=gen_random_uuid();
  v_event_one uuid:=gen_random_uuid();
  v_event_two uuid:=gen_random_uuid();
  v_event_three uuid:=gen_random_uuid();
  v_event_four uuid:=gen_random_uuid();
  v_now timestamptz:=clock_timestamp();
  v_today date;
  v_boundary timestamptz;
  v_report_from date;
  v_report_to date;
  v_schedule jsonb;
  v_report_first jsonb;
  v_report_second jsonb;
  v_row jsonb;
  v_day_one jsonb;
  v_day_two jsonb;
  v_estimate timestamptz;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.org_id IS NULL THEN RAISE EXCEPTION 'ADMIN044_FIXTURE_NOT_FOUND'; END IF;

  INSERT INTO public.admin_accounts(id,org_id,auth_user_id)
  VALUES(v_admin_id,f.org_id,gen_random_uuid());

  SELECT id INTO v_agent_id
  FROM androiddb_v0.agent_devices
  WHERE rental_pc_id=f.pc_id
    AND org_id=f.org_id
    AND revoked_at IS NULL
    AND status<>'revoked'
  ORDER BY updated_at DESC,id DESC
  LIMIT 1;
  IF v_agent_id IS NULL THEN RAISE EXCEPTION 'ADMIN044_REPLACEMENT_AGENT_NOT_FOUND'; END IF;

  v_today:=(v_now AT TIME ZONE 'Asia/Jakarta')::date;
  -- Keep this deterministic report window several days behind "now" so a
  -- recent active smoke fixture from the preceding Agent test cannot overlap
  -- the selected interval when CI happens to run at midnight WIB.
  v_boundary:=((v_today-4)::timestamp AT TIME ZONE 'Asia/Jakarta');
  v_report_from:=v_today-5;
  v_report_to:=v_today-4;

  -- Give the disposable fixture one valid FIFO lot for the active-session ETA test.
  UPDATE androiddb_v0.coin_lots
  SET original_coins=600,remaining_coins=600,
      expires_at=v_now+interval '2 days'
  WHERE id=f.lot_id;
  UPDATE androiddb_v0.coin_wallets
  SET balance=600,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;

  UPDATE androiddb_v0.rental_pcs
  SET enabled=true,display_name='CI-PC-044',
      gpu_class='RTX 5060',hourly_rupiah=6000,hourly_coin_units=600
  WHERE id=f.pc_id;

  -- Two completed sessions cross the WIB midnight boundary. Each ran for
  -- exactly one hour, split into 30 minutes on each local date.
  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,
    requested_at,connected_at,last_billed_at,ended_at,end_reason,debited_coin_units
  ) VALUES
  (
    v_session_one,f.org_id,f.account_id,f.pc_id,v_agent_id,f.client_id,
    'ended','admin044-history-one',600,1,
    v_boundary-interval '31 minutes',v_boundary-interval '30 minutes',
    v_boundary+interval '30 minutes',v_boundary+interval '30 minutes',
    'ci_completed',20
  ),
  (
    v_session_two,f.org_id,f.account_id,f.pc_id,v_agent_id,f.client_id,
    'ended','admin044-history-two',600,1,
    v_boundary-interval '31 minutes',v_boundary-interval '30 minutes',
    v_boundary+interval '30 minutes',v_boundary+interval '30 minutes',
    'ci_completed',10
  );

  INSERT INTO androiddb_v0.coin_session_billing_events(
    session_id,event_id,charged_coin_units,billed_until,created_at
  ) VALUES
    (v_session_one,v_event_one,10,v_boundary-interval '5 minutes',v_boundary-interval '5 minutes'),
    (v_session_two,v_event_two,5,v_boundary-interval '5 minutes',v_boundary-interval '5 minutes'),
    (v_session_one,v_event_three,10,v_boundary+interval '5 minutes',v_boundary+interval '5 minutes'),
    (v_session_two,v_event_four,5,v_boundary+interval '5 minutes',v_boundary+interval '5 minutes');

  -- A separate current session must appear in the PC schedule with a non-null
  -- server-computed FIFO/expiry-aware estimated finish time.
  INSERT INTO androiddb_v0.coin_rental_sessions(
    id,org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    status,idempotency_key,hourly_coin_units,coin_scale,
    requested_at,request_expires_at,connected_at,last_billed_at
  ) VALUES(
    v_live_session,f.org_id,f.account_id,f.pc_id,v_agent_id,f.client_id,
    'connected','admin044-current-live',600,1,
    v_now-interval '1 minute',v_now+interval '1 minute',v_now,v_now
  );

  UPDATE androiddb_v0.agent_devices
  SET status='online',last_heartbeat_at=clock_timestamp(),
      stardesk_session_active=true,stardesk_session_state='active',
      active_coin_session_id=v_live_session,updated_at=clock_timestamp()
  WHERE id=v_agent_id;

  v_report_first:=api.androiddb_v0_admin_daily_rental_report(
    v_admin_id::text,v_report_from,v_report_to,1,0);
  v_report_second:=api.androiddb_v0_admin_daily_rental_report(
    v_admin_id::text,v_report_from,v_report_to,1,1);

  IF coalesce((v_report_first->>'ok')::boolean,false) IS NOT TRUE
     OR coalesce((v_report_second->>'ok')::boolean,false) IS NOT TRUE
     OR (v_report_first->'summary'->>'session_rows')::integer<>2
     OR (v_report_second->'summary'->>'session_rows')::integer<>2
     OR jsonb_array_length(v_report_first->'sessions')<>1
     OR jsonb_array_length(v_report_second->'sessions')<>1 THEN
    RAISE EXCEPTION 'ADMIN044_DAILY_REPORT_PAGING_FAILED: first %, second %',
      v_report_first,v_report_second;
  END IF;

  SELECT value INTO v_day_one
  FROM jsonb_array_elements(v_report_first->'daily_rows') AS x(value)
  WHERE value->>'report_date'=v_report_from::text;
  SELECT value INTO v_day_two
  FROM jsonb_array_elements(v_report_first->'daily_rows') AS x(value)
  WHERE value->>'report_date'=v_report_to::text;

  IF v_day_one IS NULL OR v_day_two IS NULL
     OR (v_day_one->>'session_count')::integer<>2
     OR (v_day_two->>'session_count')::integer<>2
     OR abs((v_day_one->>'rental_hours')::numeric-1)>0.01
     OR abs((v_day_two->>'rental_hours')::numeric-1)>0.01
     OR (v_day_one->>'coin_charged')::numeric<>15
     OR (v_day_two->>'coin_charged')::numeric<>15
     OR (v_report_first->'summary'->>'coin_charged_in_period')::numeric<>30
     OR abs((v_report_first->'summary'->>'rental_hours_in_period')::numeric-2)>0.01 THEN
    RAISE EXCEPTION 'ADMIN044_CROSS_MIDNIGHT_DAILY_AGGREGATION_FAILED: day1 %, day2 %, summary %',
      v_day_one,v_day_two,v_report_first->'summary';
  END IF;

  v_schedule:=api.androiddb_v0_admin_pc_schedule(v_admin_id::text);
  IF coalesce((v_schedule->>'ok')::boolean,false) IS NOT TRUE
     OR (v_schedule->'summary'->>'rented')::integer<>1 THEN
    RAISE EXCEPTION 'ADMIN044_PC_SCHEDULE_SUMMARY_FAILED: %',v_schedule;
  END IF;

  SELECT value INTO v_row
  FROM jsonb_array_elements(v_schedule->'rows') AS x(value)
  WHERE value->>'pc_id'=f.pc_id::text;
  v_estimate:=(v_row->>'estimated_finish_at')::timestamptz;

  IF v_row IS NULL
     OR v_row->>'pc_state'<>'RENTED'
     OR v_row->>'session_status'<>'connected'
     OR v_row->>'member_code' IS NULL
     OR v_estimate IS NULL
     OR v_estimate<=v_now+interval '50 minutes'
     OR v_estimate>=v_now+interval '70 minutes' THEN
    RAISE EXCEPTION 'ADMIN044_PC_SCHEDULE_ESTIMATED_FINISH_FAILED: row %, eta %',
      v_row,v_estimate;
  END IF;

  IF NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_admin_pc_schedule(text)',
       'EXECUTE')
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_admin_daily_rental_report(text,date,date,integer,integer)',
       'EXECUTE') THEN
    RAISE EXCEPTION 'ADMIN044_RUNTIME_RPC_GRANT_MISSING';
  END IF;
END;
$admin044$;

\echo 'PASS: DB044 additive migration, midnight split, billing-event totals, paging, active PC schedule and FIFO ETA.';
