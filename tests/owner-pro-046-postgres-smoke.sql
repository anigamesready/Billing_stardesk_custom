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
  INSERT INTO public.organizations(id,name,slug,kind)
  VALUES
    (v_owner,'DB046 Regression Owner','owner046-owner-'||v_nonce,'owner'),
    (v_partner_one,'DB046 Regression Partner One','owner046-partner-one-'||v_nonce,'reseller'),
    (v_partner_two,'DB046 Regression Partner Two','owner046-partner-two-'||v_nonce,'reseller');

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
\i backend/android-db/migrations/048_agent_sleep_command.sql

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
\i backend/android-db/migrations/048_agent_sleep_command.sql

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


\echo 'Apply Agent Hibernate + Auto Sleep/Hibernate power guard migration DB049'
\i backend/android-db/migrations/049_agent_hibernate_auto_power_policy.sql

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
