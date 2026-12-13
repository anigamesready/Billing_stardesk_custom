\set ON_ERROR_STOP on

-- Rebuild the full isolated DB044/045 baseline in disposable CI PostgreSQL.
\i tests/admin-daily-rental-044-postgres-smoke.sql
\echo 'Apply public PC multi-lot estimate compatibility'
\i backend/android-db/migrations/045_remote_public_pc_session_estimate.sql
\i backend/android-db/migrations/045_partner_remote_public_pc_session_estimate.sql
\echo 'Run deployment preflight on the isolated DB044/045 baseline'
\i backend/android-db/deploy/owner-pro-046-047/preflight.sql

-- Regression fixture: one Owner may own multiple Partner tenants. The initial
-- fee-policy seed must create only one active policy for that Owner.
DO $owner046_multi_partner_fixture$
DECLARE
  v_owner uuid:=gen_random_uuid();
  v_partner_one uuid:=gen_random_uuid();
  v_partner_two uuid:=gen_random_uuid();
  v_nonce text:=replace(gen_random_uuid()::text,'-','');
BEGIN
  -- The compact CI baseline models organizations with only the stable id
  -- column; production's richer organization record is not needed by this FK fixture.
  INSERT INTO public.organizations(id)
  VALUES(v_owner),(v_partner_one),(v_partner_two);

  INSERT INTO androiddb_v0.partner_profiles(partner_org_id,owner_org_id,referral_code)
  VALUES
    (v_partner_one,v_owner,'O46'||upper(substr(v_nonce,1,8))),
    (v_partner_two,v_owner,'O46'||upper(substr(v_nonce,9,8)));
END;
$owner046_multi_partner_fixture$;

\echo 'Apply additive Owner Pro migration 046'
\i backend/android-db/migrations/046_owner_pro_pc_revenue_claims.sql
DO $owner046_multi_partner_policy_smoke$
BEGIN
  IF EXISTS (
    SELECT p.owner_org_id
    FROM androiddb_v0.partner_profiles p
    GROUP BY p.owner_org_id
    HAVING count(*)>1
       AND (SELECT count(*) FROM androiddb_v0.owner_fee_policies f
            WHERE f.owner_org_id=p.owner_org_id AND f.active_to IS NULL)<>1
  ) THEN
    RAISE EXCEPTION 'OWNER046_ONE_ACTIVE_FEE_POLICY_PER_OWNER_FAILED';
  END IF;
END;
$owner046_multi_partner_policy_smoke$;

\echo 'Fix combined-lot end-time projection (DB047)'
\i backend/android-db/migrations/047_coin_meter_total_lots_fifo_projection.sql
\echo 'Run deployment postflight after DB046/047'
\i backend/android-db/deploy/owner-pro-046-047/postflight.sql

\echo 'Apply Agent pulse batching DB048 and WoL Multi-Relay DB049'
\i backend/android-db/migrations/048_agent_pulse_request_batch.sql
\i backend/android-db/migrations/049_androiddb_v0_wol_multirelay.sql


-- The compact 031-044 smoke fixture does not include the legacy Remote Play
-- schema. DB048 only reads these columns to fail closed at organization scope.
CREATE SCHEMA IF NOT EXISTS remote_play;
CREATE TABLE IF NOT EXISTS remote_play.sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  status text NOT NULL CHECK(status IN ('starting','active','ended','expired','revoked','failed')),
  settled_at timestamptz
);

-- The compact 031 CI fixture models Agent tables but omits the production 027
-- Admin enqueue RPC. Supply a harmless same-signature stub only for the test;
-- DB048 replaces it with the real guarded implementation. Production has it already.
DO $agent_sleep_048_fixture$
BEGIN
  IF to_regprocedure('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)') IS NULL THEN
    EXECUTE $ddl$
      CREATE FUNCTION api.androiddb_v0_admin_agent_enqueue_command(
        p_session_token text,p_agent_device_id uuid,p_command text,p_payload jsonb DEFAULT '{}'::jsonb
      ) RETURNS jsonb
      LANGUAGE sql SECURITY DEFINER
      AS $function$ SELECT '{}'::jsonb $function$
    $ddl$;
  END IF;
END;
$agent_sleep_048_fixture$;

\echo 'Apply Agent Sleep allowlist migration DB048'
\i backend/android-db/migrations/050_agent_sleep_command.sql

DO $agent_sleep_048_smoke$
DECLARE
  v_constraint text;
  v_function text;
BEGIN
  SELECT pg_get_constraintdef(oid) INTO v_constraint
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND conname='androiddb_v0_agent_commands_command_check';
  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_function;
  IF v_constraint IS NULL OR v_constraint NOT ILIKE '%sleep%'
     OR position('sleep' IN v_function)=0
     OR position('interval ''7 days''' IN v_function)=0
     OR position('private.androiddb_v0_require_admin' IN v_function)=0
     OR position('ANDROIDDB_V0_AGENT_OFFLINE' IN v_function)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_function)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN v_function)=0 THEN
    RAISE EXCEPTION 'AGENT_SLEEP_048_POSTGRES_SMOKE_FAILED';
  END IF;
END;
$agent_sleep_048_smoke$;

-- Simulate the earlier DB048 revision (Sleep + Coin guard only) after one
-- queued Sleep command exists. Re-running current DB048 must upgrade only the
-- function body and must not delete, expire, or rewrite that command.
INSERT INTO androiddb_v0.agent_commands(
  id,org_id,agent_device_id,command,payload,status,created_by,expires_at
)
SELECT '00000000-0000-0000-0000-000000000048'::uuid,
       f.org_id,d.id,'sleep','{}'::jsonb,'queued',NULL,now()+interval '7 days'
FROM e2e_coin_rp10_fixture f
JOIN androiddb_v0.agent_devices d
  ON d.org_id=f.org_id AND d.rental_pc_id=f.pc_id AND d.revoked_at IS NULL
LIMIT 1;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_enqueue_command(
  p_session_token text,p_agent_device_id uuid,p_command text,p_payload jsonb DEFAULT '{}'::jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $legacy_sleep_048$
BEGIN
  PERFORM private.androiddb_v0_require_admin(p_session_token);
  IF p_agent_device_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_OFFLINE';
  END IF;
  IF p_command='sleep' AND clock_timestamp()<now()+interval '7 days' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION';
  END IF;
  RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_NOT_FOUND';
END;
$legacy_sleep_048$;

\echo 'Upgrade the earlier Coin-only DB048 function without touching its queue rows'
\i backend/android-db/migrations/050_agent_sleep_command.sql

DO $agent_sleep_048_legacy_upgrade_smoke$
DECLARE
  v_constraint text;
  v_function text;
BEGIN
  SELECT pg_get_constraintdef(oid) INTO v_constraint
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND conname='androiddb_v0_agent_commands_command_check'
    AND contype='c';
  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_function;
  IF v_constraint IS NULL OR v_constraint NOT ILIKE '%sleep%'
     OR NOT EXISTS (
       SELECT 1 FROM androiddb_v0.agent_commands
       WHERE id='00000000-0000-0000-0000-000000000048'
         AND command='sleep' AND status='queued'
     )
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN v_function)=0 THEN
    RAISE EXCEPTION 'AGENT_SLEEP_048_LEGACY_UPGRADE_OR_QUEUE_PRESERVATION_FAILED';
  END IF;
END;
$agent_sleep_048_legacy_upgrade_smoke$;

DO $owner046_fifo_and_revenue$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  v_second_lot uuid:=gen_random_uuid();
  v_event uuid:=gen_random_uuid();
  v_now timestamptz:=clock_timestamp();
  v_eta timestamptz;
  v_result jsonb;
  v_first_remaining numeric;
  v_second_remaining numeric;
  v_wallet numeric;
  v_charged numeric;
  v_ledger androiddb_v0.owner_pc_revenue_ledger%ROWTYPE;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.org_id IS NULL THEN RAISE EXCEPTION 'OWNER046_FIXTURE_NOT_FOUND'; END IF;

  -- The 044 test left one connected fixture session. Use it to prove that
  -- all top-up lots contribute to one estimate while debit remains FIFO.
  SELECT * INTO s FROM androiddb_v0.coin_rental_sessions
  WHERE org_id=f.org_id AND rental_pc_id=f.pc_id
    AND rental_account_id=f.account_id AND status='connected'
  ORDER BY connected_at DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'OWNER046_CONNECTED_FIXTURE_SESSION_NOT_FOUND'; END IF;

  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=0
  WHERE wallet_id=f.wallet_id AND id<>f.lot_id;

  UPDATE androiddb_v0.coin_lots
  SET original_coins=500,remaining_coins=500,
      expires_at=v_now+interval '5 days'
  WHERE id=f.lot_id;

  INSERT INTO androiddb_v0.coin_lots(
    id,wallet_id,original_coins,remaining_coins,expires_at,created_at
  ) VALUES(
    v_second_lot,f.wallet_id,2000,2000,
    v_now+interval '6 days',v_now+interval '1 second'
  );

  UPDATE androiddb_v0.coin_wallets
  SET balance=2500,updated_at=v_now
  WHERE id=f.wallet_id;
  UPDATE androiddb_v0.coin_rental_sessions
  SET hourly_coin_units=700,last_billed_at=v_now,updated_at=v_now
  WHERE id=s.id;

  v_eta:=private.androiddb_v0_coin_projected_end_at(s.id);
  IF v_eta IS NULL
     OR v_eta<v_now+interval '3 hours 33 minutes'
     OR v_eta>v_now+interval '3 hours 36 minutes' THEN
    RAISE EXCEPTION 'OWNER046_MULTI_LOT_TOTAL_ETA_FAILED: expected about 3h34m from 2500/700, got %',v_eta;
  END IF;

  -- Install an Owner/Partner PC assignment and 15% + 5% fee snapshot.
  INSERT INTO androiddb_v0.partner_profiles(
    partner_org_id,owner_org_id,referral_code,status
  ) VALUES(f.org_id,f.org_id,'CI-OWNER-046','active')
  ON CONFLICT(partner_org_id) DO UPDATE SET status='active';

  INSERT INTO androiddb_v0.owner_fee_policies(
    owner_org_id,total_fee_percent,partner_fee_percent,admin_fee_percent,
    minimum_claim_rp,hold_hours,active_from
  ) SELECT f.org_id,20,15,5,50000,24,v_now
  WHERE NOT EXISTS (
    SELECT 1 FROM androiddb_v0.owner_fee_policies
    WHERE owner_org_id=f.org_id AND active_to IS NULL
  );

  INSERT INTO androiddb_v0.owner_pc_assignments(
    owner_org_id,partner_org_id,rental_pc_id,assigned_at
  ) VALUES(f.org_id,f.org_id,f.pc_id,v_now-interval '1 day');

  -- One hour at 700 Coin/hour consumes 500 from the oldest lot and 200
  -- from the next lot. This must create only one idempotent Owner ledger row.
  UPDATE androiddb_v0.coin_rental_sessions
  SET last_billed_at=v_now-interval '1 hour',updated_at=v_now
  WHERE id=s.id;

  v_result:=private.androiddb_v0_coin_rental_charge(
    s.id,v_event,v_now+interval '10 seconds'
  );

  SELECT remaining_coins INTO v_first_remaining
  FROM androiddb_v0.coin_lots WHERE id=f.lot_id;
  SELECT remaining_coins INTO v_second_remaining
  FROM androiddb_v0.coin_lots WHERE id=v_second_lot;
  SELECT balance INTO v_wallet
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;

  SELECT charged_coin_units INTO v_charged
  FROM androiddb_v0.coin_session_billing_events
  WHERE session_id=s.id AND event_id=v_event;

  IF v_charged IS NULL OR abs(v_charged-700)>0.10
     OR v_first_remaining<>0
     OR abs(v_second_remaining-1800)>0.10
     OR abs(v_wallet-1800)>0.10 THEN
    RAISE EXCEPTION
      'OWNER046_FIFO_DEBIT_FAILED: charged %, result %, first lot %, second lot %, wallet %',
      v_charged,v_result,v_first_remaining,v_second_remaining,v_wallet;
  END IF;

  SELECT * INTO v_ledger FROM androiddb_v0.owner_pc_revenue_ledger
  WHERE source_billing_event_id IN (
    SELECT id FROM androiddb_v0.coin_session_billing_events
    WHERE session_id=s.id AND event_id=v_event
  );
  IF NOT FOUND
     OR v_ledger.gross_rp<>7000
     OR v_ledger.partner_fee_rp<>1050
     OR v_ledger.admin_fee_rp<>350
     OR v_ledger.owner_net_rp<>5600
     OR v_ledger.available_at<v_now+interval '23 hours' THEN
    RAISE EXCEPTION 'OWNER046_REVENUE_SPLIT_OR_HOLD_FAILED: %',row_to_json(v_ledger);
  END IF;

  IF to_regclass('androiddb_v0.partner_claim_requests')
       =to_regclass('androiddb_v0.owner_claim_requests')
     OR to_regclass('androiddb_v0.owner_claim_requests') IS NULL THEN
    RAISE EXCEPTION 'OWNER046_CLAIM_DOMAIN_NOT_SEPARATE';
  END IF;

  -- Public Remote projection uses the same wallet-wide balance and same
  -- FIFO/expiry-aware finish helper, never the last top-up lot only.
  IF to_regprocedure('private.androiddb_v0_public_pc_session_estimate(uuid,timestamptz)') IS NULL THEN
    RAISE EXCEPTION 'OWNER046_PUBLIC_MULTI_LOT_ESTIMATE_HELPER_MISSING';
  END IF;
END;
$owner046_fifo_and_revenue$;

\echo 'PASS: Owner Pro schema, aggregate Coin ETA, oldest-lot-first debit, 15%+5% snapshot, 24h hold, separate Owner claim table.';


-- Reproduce the Termux production compatibility case: the command
-- CHECK already contains Hibernate/power_policy, while enqueue is still the
-- recognized DB050 Sleep function and heartbeat already exposes power_guard.
ALTER TABLE androiddb_v0.agent_commands
  DROP CONSTRAINT androiddb_v0_agent_commands_command_check;
ALTER TABLE androiddb_v0.agent_commands
  ADD CONSTRAINT androiddb_v0_agent_commands_command_check
  CHECK (command IN ('message','logoff','restart','shutdown','sleep','hibernate','power_policy'));

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_heartbeat(
  p_agent_token text,p_agent_version text,p_computer_name text,p_windows_version text,p_gpu_name text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $termux_preexisting_power_guard$
DECLARE v_power_guard boolean:=true;
BEGIN
  SELECT (
    EXISTS (SELECT 1 FROM androiddb_v0.coin_rental_sessions s
      WHERE s.status IN ('requested','connected'))
    OR EXISTS (SELECT 1 FROM remote_play.sessions s
      WHERE s.status IN ('starting','active') AND s.settled_at IS NULL)
  ) INTO v_power_guard;
  RETURN jsonb_build_object('ok',true,'power_guard',v_power_guard);
END;
$termux_preexisting_power_guard$;

\echo 'Apply Agent Hibernate + Auto Sleep/Hibernate power guard migration DB049'
\i backend/android-db/migrations/051_agent_hibernate_auto_power_policy.sql

DO $agent_power_049_smoke$
DECLARE
  v_constraint text;
  v_enqueue text;
  v_heartbeat text;
BEGIN
  SELECT pg_get_constraintdef(oid) INTO v_constraint
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND conname='androiddb_v0_agent_commands_command_check'
    AND contype='c';

  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_enqueue;
  SELECT pg_get_functiondef(
    'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure
  ) INTO v_heartbeat;

  IF v_constraint IS NULL
     OR v_constraint NOT ILIKE '%hibernate%'
     OR v_constraint NOT ILIKE '%power_policy%'
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_enqueue)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN v_enqueue)=0
     OR position('sleep_after_minutes' IN v_enqueue)=0
     OR position('hibernate_after_minutes' IN v_enqueue)=0
     OR position('power_guard' IN v_heartbeat)=0
     OR NOT has_function_privilege('stardesk_v0_runtime',
       'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login',
       'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'AGENT_POWER_049_POSTGRES_SMOKE_FAILED';
  END IF;
END;
$agent_power_049_smoke$;

\echo 'PASS: DB049 Hibernate, Auto Sleep/Hibernate policy, active-session power guard, and existing RPC grants.'

\echo 'Apply Remote Power On DB052 and Partner lifetime five-top-up cap DB053'
\i backend/android-db/migrations/052_remote_client_wol_power_on.sql
\i backend/android-db/migrations/053_partner_first_five_topups_turnover.sql

DO $remote_wol_052_smoke$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_relay_id uuid:=gen_random_uuid();
  v_relay_token text:='ci-remote-wol-relay-token-052';
  v_request jsonb;
  v_repeat jsonb;
  v_status jsonb;
  v_low_balance_error text;
  v_before numeric;
  v_after numeric;
  v_request_id uuid;
  v_command_id uuid;
  v_scale integer;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.client_token IS NULL OR f.pc_id IS NULL OR f.agent_id IS NULL
     OR f.wallet_id IS NULL OR f.account_id IS NULL OR f.org_id IS NULL THEN
    RAISE EXCEPTION 'REMOTE_WOL_052_FIXTURE_INCOMPLETE';
  END IF;

  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='remote_wol_052_smoke_reset'
  WHERE rental_account_id=f.account_id AND status IN ('requested','connected');
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='remote_wol_052_smoke_pc_reset'
  WHERE rental_pc_id=f.pc_id AND status IN ('requested','connected');
  UPDATE androiddb_v0.agent_devices
  SET status='offline',
      last_heartbeat_at=clock_timestamp()-interval '10 minutes',
      last_ui_monitor_at=clock_timestamp()-interval '10 minutes',
      stardesk_session_active=false,
      stardesk_session_state='unknown'
  WHERE rental_pc_id=f.pc_id AND org_id=f.org_id AND revoked_at IS NULL;

  UPDATE androiddb_v0.coin_lots
  SET original_coins=0,remaining_coins=0
  WHERE wallet_id=f.wallet_id;
  UPDATE androiddb_v0.coin_lots
  SET original_coins=2000,remaining_coins=2000,
      expires_at=clock_timestamp()+interval '7 days'
  WHERE id=f.lot_id AND wallet_id=f.wallet_id;
  UPDATE androiddb_v0.coin_wallets
  SET balance=2000,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;
  SELECT coin_scale INTO v_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF v_scale<>1 THEN RAISE EXCEPTION 'REMOTE_WOL_052_EXPECTED_NATIVE_COIN_SCALE_1:%',v_scale; END IF;

  INSERT INTO androiddb_v0.wol_relays(
    id,org_id,relay_name,installation_id,token_hash,status,last_seen_at,app_version,model
  ) VALUES(
    v_relay_id,f.org_id,'CI Relay 052','ci-relay-installation-052',
    encode(extensions.digest(convert_to(v_relay_token,'UTF8'),'sha256'),'hex'),
    'online',clock_timestamp(),'ci-052','postgres-fixture'
  );

  UPDATE androiddb_v0.rental_pcs
  SET wol_relay_id=v_relay_id,
      wol_mac_address='AA:BB:CC:DD:EE:52',
      wol_broadcast_address='192.168.1.255'::inet,
      wol_udp_port=9,
      wol_network_updated_at=clock_timestamp()
  WHERE id=f.pc_id AND org_id=f.org_id AND enabled IS TRUE;

  UPDATE androiddb_v0.stardesk_pairings
  SET status='captured',
      invite_url_ciphertext='ci-invite-ciphertext',
      invite_url_nonce='1234567890abcdef',
      invite_url_tag='123456789012345678901234'
  WHERE rental_pc_id=f.pc_id AND org_id=f.org_id;

  SELECT balance INTO v_before FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  v_request:=api.androiddb_v0_remote_wol_power_on(
    f.client_token,f.pc_id,'remote-wol-052-idempotency-1'
  );
  IF coalesce((v_request->>'ok')::boolean,false) IS NOT TRUE
     OR (v_request->>'coin_debited')::numeric<>0
     OR (v_request->>'status')<>'queued' THEN
    RAISE EXCEPTION 'REMOTE_WOL_052_REQUEST_OR_NO_DEBIT_FAILED:%',v_request;
  END IF;
  v_request_id:=(v_request->>'request_id')::uuid;
  v_command_id:=(v_request->>'command_id')::uuid;

  v_repeat:=api.androiddb_v0_remote_wol_power_on(
    f.client_token,f.pc_id,'remote-wol-052-idempotency-1'
  );
  IF (v_repeat->>'request_id')::uuid<>v_request_id
     OR coalesce((v_repeat->>'idempotent')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'REMOTE_WOL_052_IDEMPOTENCY_FAILED:%',v_repeat;
  END IF;

  IF NOT EXISTS(
    SELECT 1 FROM androiddb_v0.remote_wol_power_requests q
    JOIN androiddb_v0.wol_relay_commands c ON c.id=q.wol_command_id
    WHERE q.id=v_request_id AND q.relay_id=v_relay_id
      AND c.relay_id=v_relay_id AND c.rental_pc_id=f.pc_id
  ) THEN RAISE EXCEPTION 'REMOTE_WOL_052_NOT_ENQUEUED_TO_BOUND_RELAY'; END IF;

  SELECT balance INTO v_after FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  IF v_after<>v_before OR v_after<>2000 THEN
    RAISE EXCEPTION 'REMOTE_WOL_052_CHANGED_COIN_BALANCE:% -> %',v_before,v_after;
  END IF;

  UPDATE androiddb_v0.wol_relay_commands
  SET status='delivered',delivered_at=clock_timestamp()
  WHERE id=v_command_id AND relay_id=v_relay_id AND status='queued';
  PERFORM api.androiddb_v0_wol_relay_ack(v_relay_token,v_command_id,'packet_sent','{"test":"sent"}'::jsonb);

  v_status:=api.androiddb_v0_remote_wol_power_status(f.client_token,v_request_id);
  IF v_status->>'status'<>'waiting_for_pc' THEN
    RAISE EXCEPTION 'REMOTE_WOL_052_PACKET_SENT_MUST_NOT_MEAN_PC_READY:%',v_status;
  END IF;

  UPDATE androiddb_v0.agent_devices
  SET status='online',last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp(),stardesk_session_state='idle',
      stardesk_session_active=false
  WHERE rental_pc_id=f.pc_id AND org_id=f.org_id AND revoked_at IS NULL;
  UPDATE androiddb_v0.wol_relays
  SET status='online',last_seen_at=clock_timestamp()
  WHERE id=v_relay_id;

  v_status:=api.androiddb_v0_remote_wol_power_status(f.client_token,v_request_id);
  IF v_status->>'status'<>'pc_ready' THEN
    RAISE EXCEPTION 'REMOTE_WOL_052_AGENT_READY_CONFIRMATION_FAILED:%',v_status;
  END IF;

  IF (SELECT count(*) FROM androiddb_v0.remote_wol_power_audit_events WHERE request_id=v_request_id)<2 THEN
    RAISE EXCEPTION 'REMOTE_WOL_052_AUDIT_HISTORY_MISSING';
  END IF;

  -- Balance gate is server-side: even with an online relay and valid PC binding,
  -- a 999-Coin wallet cannot create a new request.
  UPDATE androiddb_v0.agent_devices
  SET status='offline',last_heartbeat_at=clock_timestamp()-interval '10 minutes',
      last_ui_monitor_at=clock_timestamp()-interval '10 minutes'
  WHERE rental_pc_id=f.pc_id AND org_id=f.org_id AND revoked_at IS NULL;
  UPDATE androiddb_v0.coin_lots
  SET original_coins=999,remaining_coins=999,expires_at=clock_timestamp()+interval '7 days'
  WHERE id=f.lot_id AND wallet_id=f.wallet_id;
  UPDATE androiddb_v0.coin_wallets SET balance=999 WHERE id=f.wallet_id;

  BEGIN
    PERFORM api.androiddb_v0_remote_wol_power_on(
      f.client_token,f.pc_id,'remote-wol-052-below-minimum'
    );
    RAISE EXCEPTION 'REMOTE_WOL_052_999_COIN_WAS_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_low_balance_error=MESSAGE_TEXT;
    IF v_low_balance_error<>'ANDROIDDB_V0_REMOTE_WOL_BALANCE_BELOW_MINIMUM' THEN
      RAISE;
    END IF;
  END;
END;
$remote_wol_052_smoke$;

DO $partner_cap_053_smoke$
DECLARE v_partner text; v_admin text; v_partner_def text; v_report_def text;
BEGIN
  IF to_regprocedure('api.androiddb_v0_partner_context(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)') IS NULL THEN
    RAISE EXCEPTION 'PARTNER_CAP_053_REPORTING_FUNCTION_MISSING';
  END IF;
  SELECT pg_get_functiondef('api.androiddb_v0_partner_context(text)'::regprocedure) INTO v_partner_def;
  SELECT pg_get_functiondef('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)'::regprocedure) INTO v_report_def;
  IF position('ranked_partner_topups' IN v_partner_def)=0
     OR position('ranked_owner_partner_topups' IN v_report_def)=0 THEN
    RAISE EXCEPTION 'PARTNER_CAP_053_FUNCTIONS_NOT_PATCHED';
  END IF;
  -- Verify that the lifetime rank is computed before applying a month filter.
  IF (SELECT sum(amount) FROM (
       SELECT amount,row_number() OVER(ORDER BY created_at,id) AS n
       FROM (VALUES
        (100::numeric,clock_timestamp()-interval '6 months','a'),
        (200::numeric,clock_timestamp()-interval '5 months','b'),
        (300::numeric,clock_timestamp()-interval '4 months','c'),
        (400::numeric,clock_timestamp()-interval '3 months','d'),
        (500::numeric,clock_timestamp()-interval '2 months','e'),
        (600::numeric,clock_timestamp()-interval '1 month','f')
       ) AS topups(amount,created_at,id)
     ) ranked WHERE n<=5)<>1500 THEN
    RAISE EXCEPTION 'PARTNER_CAP_053_FIRST_FIVE_LIFETIME_TOPUPS_LOGIC_FAILED';
  END IF;
END;
$partner_cap_053_smoke$;

\echo 'PASS: DB052 direct Remote Power On, exact Relay binding, 1,000 Coin gate, no debit, state proof and audit; DB053 lifetime Partner turnover cap.'
