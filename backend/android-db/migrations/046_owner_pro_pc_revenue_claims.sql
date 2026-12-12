-- StarDesk Custom 046: Owner Pro PC ownership, transparent revenue and separate claims.
-- Additive only. Uses the existing Coin sessions/billing events and existing PARTNER_ADMIN
-- identity. Does not alter Coin wallets, lots, FIFO debit, rental sessions, or Partner referral claims.
BEGIN;

DO $owner046_preflight$
DECLARE
  v_schema text;
  v_source text;
  v_scale integer;
  v_price integer;
BEGIN
  SELECT schema_version,source_ref
    INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;

  SELECT coin_scale,coin_price_rupiah
    INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE;

  IF v_schema<>'androiddb_v0_044_admin_daily_rental_pc_schedule'
     OR v_source NOT IN (
       'ADMIN_DAILY_RENTAL_PC_SCHEDULE_044',
       'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'
     )
     OR v_scale<>1 OR v_price<>10 THEN
    RAISE EXCEPTION
      'OWNER_PRO_046_REQUIRES_DB044_NATIVE_COIN_BASELINE (schema %, source %, scale %, price %)',
      v_schema,v_source,v_scale,v_price;
  END IF;

  IF to_regprocedure('private.androiddb_v0_require_admin(text)') IS NULL
     OR to_regprocedure('private.androiddb_v0_require_partner(text)') IS NULL
     OR to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NULL
     OR to_regclass('androiddb_v0.partner_profiles') IS NULL
     OR to_regclass('androiddb_v0.coin_session_billing_events') IS NULL THEN
    RAISE EXCEPTION 'OWNER_PRO_046_REQUIRED_DB_OBJECT_MISSING';
  END IF;
END;
$owner046_preflight$;

CREATE TABLE IF NOT EXISTS androiddb_v0.owner_pc_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  partner_org_id uuid NOT NULL REFERENCES androiddb_v0.partner_profiles(partner_org_id) ON DELETE RESTRICT,
  rental_pc_id uuid NOT NULL REFERENCES androiddb_v0.rental_pcs(id) ON DELETE RESTRICT,
  assigned_by uuid,
  assigned_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  unassigned_by uuid,
  unassigned_at timestamptz,
  note text,
  CHECK (unassigned_at IS NULL OR unassigned_at>=assigned_at)
);
CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_owner_pc_one_active_assignment
  ON androiddb_v0.owner_pc_assignments(rental_pc_id) WHERE unassigned_at IS NULL;
CREATE INDEX IF NOT EXISTS androiddb_v0_owner_pc_partner_idx
  ON androiddb_v0.owner_pc_assignments(partner_org_id,assigned_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_owner_pc_org_idx
  ON androiddb_v0.owner_pc_assignments(owner_org_id,unassigned_at,assigned_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.owner_fee_policies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  total_fee_percent numeric(5,2) NOT NULL DEFAULT 20.00
    CHECK (total_fee_percent>=0 AND total_fee_percent<=50),
  partner_fee_percent numeric(5,2) NOT NULL DEFAULT 15.00
    CHECK (partner_fee_percent>=0 AND partner_fee_percent<=50),
  admin_fee_percent numeric(5,2) NOT NULL DEFAULT 5.00
    CHECK (admin_fee_percent>=0 AND admin_fee_percent<=50),
  minimum_claim_rp bigint NOT NULL DEFAULT 50000 CHECK (minimum_claim_rp>=0),
  hold_hours integer NOT NULL DEFAULT 24 CHECK (hold_hours BETWEEN 0 AND 168),
  active_from timestamptz NOT NULL DEFAULT clock_timestamp(),
  active_to timestamptz,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK (round(partner_fee_percent+admin_fee_percent,2)=total_fee_percent),
  CHECK (active_to IS NULL OR active_to>active_from)
);
CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_owner_fee_one_active_policy
  ON androiddb_v0.owner_fee_policies(owner_org_id) WHERE active_to IS NULL;
CREATE INDEX IF NOT EXISTS androiddb_v0_owner_fee_history_idx
  ON androiddb_v0.owner_fee_policies(owner_org_id,active_from DESC);

-- The first active policy follows the agreed default 20% split. Later Admin changes
-- create a new effective-dated row; already-posted Owner revenue keeps its fee snapshot.
INSERT INTO androiddb_v0.owner_fee_policies(owner_org_id,total_fee_percent,partner_fee_percent,
  admin_fee_percent,minimum_claim_rp,hold_hours,active_from)
SELECT p.owner_org_id,20.00,15.00,5.00,50000,24,now()
FROM (
  -- One row per Owner, not one per Partner profile. now() is stable within this
  -- migration transaction; clock_timestamp() here would defeat DISTINCT when
  -- an Owner has multiple Partner tenants and violate the active-policy index.
  SELECT DISTINCT owner_org_id
  FROM androiddb_v0.partner_profiles
  WHERE owner_org_id IS NOT NULL
) p
WHERE NOT EXISTS (
  SELECT 1 FROM androiddb_v0.owner_fee_policies f
  WHERE f.owner_org_id=p.owner_org_id AND f.active_to IS NULL
)
ON CONFLICT (owner_org_id) WHERE active_to IS NULL DO NOTHING;

CREATE TABLE IF NOT EXISTS androiddb_v0.owner_pc_revenue_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source_billing_event_id uuid NOT NULL UNIQUE
    REFERENCES androiddb_v0.coin_session_billing_events(id) ON DELETE RESTRICT,
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  partner_org_id uuid NOT NULL REFERENCES androiddb_v0.partner_profiles(partner_org_id) ON DELETE RESTRICT,
  assignment_id uuid NOT NULL REFERENCES androiddb_v0.owner_pc_assignments(id) ON DELETE RESTRICT,
  rental_pc_id uuid NOT NULL REFERENCES androiddb_v0.rental_pcs(id) ON DELETE RESTRICT,
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id) ON DELETE RESTRICT,
  session_id uuid NOT NULL REFERENCES androiddb_v0.coin_rental_sessions(id) ON DELETE RESTRICT,
  charged_coin numeric(20,8) NOT NULL CHECK (charged_coin>=0),
  gross_rp bigint NOT NULL CHECK (gross_rp>=0),
  total_fee_percent numeric(5,2) NOT NULL,
  partner_fee_percent numeric(5,2) NOT NULL,
  admin_fee_percent numeric(5,2) NOT NULL,
  partner_fee_rp bigint NOT NULL CHECK (partner_fee_rp>=0),
  admin_fee_rp bigint NOT NULL CHECK (admin_fee_rp>=0),
  owner_net_rp bigint NOT NULL CHECK (owner_net_rp>=0),
  available_at timestamptz NOT NULL,
  billed_until timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK (partner_fee_rp+admin_fee_rp+owner_net_rp<=gross_rp)
);
CREATE INDEX IF NOT EXISTS androiddb_v0_owner_revenue_partner_idx
  ON androiddb_v0.owner_pc_revenue_ledger(partner_org_id,created_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_owner_revenue_pc_idx
  ON androiddb_v0.owner_pc_revenue_ledger(rental_pc_id,created_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_owner_revenue_available_idx
  ON androiddb_v0.owner_pc_revenue_ledger(partner_org_id,available_at);

CREATE TABLE IF NOT EXISTS androiddb_v0.owner_claim_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  partner_org_id uuid NOT NULL REFERENCES androiddb_v0.partner_profiles(partner_org_id) ON DELETE RESTRICT,
  amount_rp bigint NOT NULL CHECK (amount_rp>0),
  payout_method text NOT NULL CHECK (payout_method IN ('bank','ewallet')),
  payout_destination text NOT NULL CHECK (length(btrim(payout_destination)) BETWEEN 4 AND 120),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','approved','paid','rejected','cancelled')),
  requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  reviewed_by uuid,
  reviewed_at timestamptz,
  paid_at timestamptz,
  payout_reference text,
  admin_note text
);
CREATE INDEX IF NOT EXISTS androiddb_v0_owner_claim_queue_idx
  ON androiddb_v0.owner_claim_requests(status,requested_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_owner_claim_partner_idx
  ON androiddb_v0.owner_claim_requests(partner_org_id,requested_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.owner_audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  partner_org_id uuid REFERENCES androiddb_v0.partner_profiles(partner_org_id) ON DELETE RESTRICT,
  actor_type text NOT NULL CHECK (actor_type IN ('admin','owner','system')),
  actor_id uuid,
  action text NOT NULL,
  target_type text,
  target_id text,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_owner_audit_recent_idx
  ON androiddb_v0.owner_audit_events(owner_org_id,created_at DESC);

ALTER TABLE androiddb_v0.owner_pc_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.owner_fee_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.owner_pc_revenue_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.owner_claim_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.owner_audit_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
  androiddb_v0.owner_pc_assignments,
  androiddb_v0.owner_fee_policies,
  androiddb_v0.owner_pc_revenue_ledger,
  androiddb_v0.owner_claim_requests,
  androiddb_v0.owner_audit_events
FROM PUBLIC,stardesk_v0_runtime,stardesk_v0_login;

CREATE OR REPLACE FUNCTION private.androiddb_v0_require_owner_partner(p_session_token text)
RETURNS public.billing_control_accounts
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','private','androiddb_v0','pg_catalog'
AS $function$
DECLARE a public.billing_control_accounts%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_partner(p_session_token);
  -- A valid Partner can sign in before Admin has assigned the first PC.
  -- Empty ownership is represented as an empty dashboard, not an auth failure.
  RETURN a;
END;
$function$;

-- One ledger entry is posted for every actual Coin billing event. Assignment is
-- snapshotted at session start; changing an assignment never rewrites old sessions.
CREATE OR REPLACE FUNCTION private.androiddb_v0_owner_revenue_on_billing_event()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  x androiddb_v0.owner_pc_assignments%ROWTYPE;
  f androiddb_v0.owner_fee_policies%ROWTYPE;
  v_price integer;
  v_gross bigint;
  v_partner_fee bigint;
  v_admin_fee bigint;
BEGIN
  IF coalesce(NEW.charged_coin_units,0)<=0 THEN RETURN NEW; END IF;

  SELECT * INTO s
  FROM androiddb_v0.coin_rental_sessions
  WHERE id=NEW.session_id;
  IF NOT FOUND THEN RETURN NEW; END IF;

  SELECT * INTO x
  FROM androiddb_v0.owner_pc_assignments
  WHERE rental_pc_id=s.rental_pc_id
    AND owner_org_id=s.org_id
    AND assigned_at<=coalesce(s.connected_at,s.requested_at,NEW.created_at)
    AND (unassigned_at IS NULL OR unassigned_at>coalesce(s.connected_at,s.requested_at,NEW.created_at))
  ORDER BY assigned_at DESC,id DESC
  LIMIT 1;
  IF NOT FOUND THEN RETURN NEW; END IF;

  SELECT * INTO f
  FROM androiddb_v0.owner_fee_policies
  WHERE owner_org_id=x.owner_org_id
    AND active_from<=NEW.created_at
    AND (active_to IS NULL OR active_to>NEW.created_at)
  ORDER BY active_from DESC
  LIMIT 1;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'OWNER_PRO_FEE_POLICY_MISSING_FOR_ORG %',x.owner_org_id;
  END IF;

  SELECT coin_price_rupiah INTO v_price
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  v_gross:=round(NEW.charged_coin_units::numeric*v_price)::bigint;
  v_partner_fee:=round(v_gross*f.partner_fee_percent/100)::bigint;
  v_admin_fee:=round(v_gross*f.admin_fee_percent/100)::bigint;

  INSERT INTO androiddb_v0.owner_pc_revenue_ledger(
    source_billing_event_id,owner_org_id,partner_org_id,assignment_id,rental_pc_id,
    rental_account_id,session_id,charged_coin,gross_rp,total_fee_percent,
    partner_fee_percent,admin_fee_percent,partner_fee_rp,admin_fee_rp,
    owner_net_rp,available_at,billed_until
  ) VALUES (
    NEW.id,x.owner_org_id,x.partner_org_id,x.id,s.rental_pc_id,s.rental_account_id,
    s.id,NEW.charged_coin_units,v_gross,f.total_fee_percent,
    f.partner_fee_percent,f.admin_fee_percent,v_partner_fee,v_admin_fee,
    greatest(0,v_gross-v_partner_fee-v_admin_fee),
    NEW.created_at+make_interval(hours=>f.hold_hours),NEW.billed_until
  ) ON CONFLICT(source_billing_event_id) DO NOTHING;

  INSERT INTO androiddb_v0.owner_audit_events(
    owner_org_id,partner_org_id,actor_type,action,target_type,target_id,payload
  ) VALUES (
    x.owner_org_id,x.partner_org_id,'system','pc_revenue_posted','coin_billing_event',NEW.id::text,
    jsonb_build_object('session_id',s.id,'rental_pc_id',s.rental_pc_id,
      'gross_rp',v_gross,'partner_fee_rp',v_partner_fee,
      'admin_fee_rp',v_admin_fee,'owner_net_rp',greatest(0,v_gross-v_partner_fee-v_admin_fee))
  );
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS androiddb_v0_owner_revenue_after_coin_billing
  ON androiddb_v0.coin_session_billing_events;
CREATE TRIGGER androiddb_v0_owner_revenue_after_coin_billing
AFTER INSERT ON androiddb_v0.coin_session_billing_events
FOR EACH ROW EXECUTE FUNCTION private.androiddb_v0_owner_revenue_on_billing_event();

CREATE OR REPLACE FUNCTION api.androiddb_v0_owner_context(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  p androiddb_v0.partner_profiles%ROWTYPE;
  f androiddb_v0.owner_fee_policies%ROWTYPE;
  v_gross bigint;
  v_partner_fee bigint;
  v_admin_fee bigint;
  v_net bigint;
  v_pending bigint;
  v_earned bigint;
  v_reserved bigint;
  v_paid bigint;
  v_count integer;
BEGIN
  a:=private.androiddb_v0_require_owner_partner(p_session_token);
  SELECT * INTO p FROM androiddb_v0.partner_profiles WHERE partner_org_id=a.org_id;
  SELECT * INTO f FROM androiddb_v0.owner_fee_policies
  WHERE owner_org_id=p.owner_org_id AND active_to IS NULL
  ORDER BY active_from DESC LIMIT 1;

  SELECT count(*) INTO v_count FROM androiddb_v0.owner_pc_assignments
  WHERE partner_org_id=a.org_id AND unassigned_at IS NULL;
  SELECT coalesce(sum(gross_rp),0),coalesce(sum(partner_fee_rp),0),
         coalesce(sum(admin_fee_rp),0),coalesce(sum(owner_net_rp),0),
         coalesce(sum(owner_net_rp) FILTER(WHERE available_at>clock_timestamp()),0),
         coalesce(sum(owner_net_rp) FILTER(WHERE available_at<=clock_timestamp()),0)
  INTO v_gross,v_partner_fee,v_admin_fee,v_net,v_pending,v_earned
  FROM androiddb_v0.owner_pc_revenue_ledger
  WHERE partner_org_id=a.org_id;

  SELECT coalesce(sum(amount_rp) FILTER(WHERE status IN ('pending','approved')),0),
         coalesce(sum(amount_rp) FILTER(WHERE status='paid'),0)
  INTO v_reserved,v_paid
  FROM androiddb_v0.owner_claim_requests
  WHERE partner_org_id=a.org_id;

  RETURN jsonb_build_object(
    'ok',true,'partner_org_id',a.org_id,'owner_org_id',p.owner_org_id,
    'username',a.username,'display_name',coalesce(a.display_name,a.username),
    'partner_status',p.status,'assigned_pc_count',v_count,
    'gross_revenue_rp',v_gross,'partner_fee_rp',v_partner_fee,
    'admin_fee_rp',v_admin_fee,'owner_net_total_rp',v_net,
    'pending_hold_rp',v_pending,
    'available_claim_rp',greatest(0,v_earned-v_reserved-v_paid),
    'claim_processing_rp',v_reserved,'claim_paid_rp',v_paid,
    'total_fee_percent',coalesce(f.total_fee_percent,20),
    'partner_fee_percent',coalesce(f.partner_fee_percent,15),
    'admin_fee_percent',coalesce(f.admin_fee_percent,5),
    'minimum_claim_rp',coalesce(f.minimum_claim_rp,50000),
    'hold_hours',coalesce(f.hold_hours,24),'server_time',clock_timestamp()
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_owner_pc_list(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  rows_json jsonb;
  v_now timestamptz:=clock_timestamp();
BEGIN
  a:=private.androiddb_v0_require_owner_partner(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.display_name,x.pc_id),'[]'::jsonb)
  INTO rows_json
  FROM (
    SELECT pc.id AS pc_id,pc.display_name,pc.gpu_class,pc.hourly_rupiah,
      pc.hourly_coin_units,pc.enabled,ass.id AS assignment_id,ass.assigned_at,
      ad.status AS agent_status,ad.last_heartbeat_at,
      coalesce(ad.stardesk_session_state,'unknown') AS host_state,
      coalesce(ad.stardesk_session_active,false) AS host_session_active,
      s.id AS session_id,s.status AS session_status,s.connected_at,s.requested_at,
      s.debited_coin_units,
      projection.estimated_finish_at,
      CASE
        WHEN s.status='connected' THEN 'RENTED'
        WHEN s.status='requested' THEN 'CONNECTING'
        WHEN pc.enabled IS NOT TRUE THEN 'DISABLED'
        WHEN ad.id IS NULL OR ad.revoked_at IS NOT NULL THEN 'UNPAIRED'
        WHEN ad.status IS DISTINCT FROM 'online'
          OR ad.last_heartbeat_at IS NULL
          OR ad.last_heartbeat_at<v_now-interval '60 seconds' THEN 'OFFLINE'
        WHEN coalesce(ad.stardesk_session_active,false)
          OR coalesce(ad.stardesk_session_state,'unknown')<>'idle' THEN 'CHECK_REQUIRED'
        ELSE 'READY'
      END AS pc_state
    FROM androiddb_v0.owner_pc_assignments ass
    JOIN androiddb_v0.rental_pcs pc
      ON pc.id=ass.rental_pc_id AND pc.org_id=ass.owner_org_id
    LEFT JOIN LATERAL (
      SELECT d.* FROM androiddb_v0.agent_devices d
      WHERE d.rental_pc_id=pc.id AND d.org_id=pc.org_id
      ORDER BY (d.revoked_at IS NULL) DESC,d.updated_at DESC,d.id DESC LIMIT 1
    ) ad ON TRUE
    LEFT JOIN LATERAL (
      SELECT cs.* FROM androiddb_v0.coin_rental_sessions cs
      WHERE cs.org_id=pc.org_id AND cs.rental_pc_id=pc.id
        AND cs.status IN ('requested','connected')
      ORDER BY CASE WHEN cs.status='connected' THEN 0 ELSE 1 END,
        cs.requested_at DESC,cs.id DESC LIMIT 1
    ) s ON TRUE
    LEFT JOIN LATERAL (
      SELECT private.androiddb_v0_coin_projected_end_at(s.id) AS estimated_finish_at
      WHERE s.status='connected'
    ) projection ON TRUE
    WHERE ass.partner_org_id=a.org_id AND ass.unassigned_at IS NULL
  ) x;
  RETURN jsonb_build_object('ok',true,'rows',rows_json,'server_time',v_now);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_owner_active_sessions(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  rows_json jsonb;
  v_now timestamptz:=clock_timestamp();
BEGIN
  a:=private.androiddb_v0_require_owner_partner(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.connected_at DESC NULLS LAST),'[]'::jsonb)
  INTO rows_json
  FROM (
    SELECT pc.id AS pc_id,pc.display_name,s.id AS session_id,s.status,
      s.connected_at,s.requested_at,s.hourly_coin_units,s.debited_coin_units,
      projection.estimated_finish_at,
      CASE WHEN projection.estimated_finish_at IS NULL THEN NULL
        ELSE greatest(0,ceil(extract(epoch FROM (projection.estimated_finish_at-v_now))))::bigint
      END AS remaining_seconds,
      CASE WHEN length(coalesce(r.code,''))<=3 THEN '***'
        ELSE left(r.code,2)||repeat('*',greatest(length(r.code)-3,1))||right(r.code,1) END AS masked_user
    FROM androiddb_v0.owner_pc_assignments ass
    JOIN androiddb_v0.coin_rental_sessions s
      ON s.rental_pc_id=ass.rental_pc_id AND s.org_id=ass.owner_org_id
    JOIN androiddb_v0.rental_pcs pc ON pc.id=s.rental_pc_id
    LEFT JOIN androiddb_v0.rental_accounts r ON r.id=s.rental_account_id
    LEFT JOIN LATERAL (
      SELECT private.androiddb_v0_coin_projected_end_at(s.id) AS estimated_finish_at
      WHERE s.status='connected'
    ) projection ON TRUE
    WHERE ass.partner_org_id=a.org_id AND ass.unassigned_at IS NULL
      AND s.status IN ('requested','connected')
  ) x;
  RETURN jsonb_build_object('ok',true,'rows',rows_json,'server_time',v_now);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_owner_reports(
  p_session_token text,p_from timestamptz DEFAULT NULL,p_to timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  v_from timestamptz:=coalesce(p_from,clock_timestamp()-interval '30 days');
  v_to timestamptz:=coalesce(p_to,clock_timestamp()+interval '1 second');
  v_summary jsonb;
  v_daily jsonb;
  v_pcs jsonb;
  v_users jsonb;
BEGIN
  a:=private.androiddb_v0_require_owner_partner(p_session_token);
  IF v_to<=v_from OR v_to-v_from>interval '366 days' THEN
    RAISE EXCEPTION 'OWNER_PRO_REPORT_PERIOD_INVALID';
  END IF;

  SELECT jsonb_build_object(
    'sessions',count(DISTINCT session_id),
    'gross_rp',coalesce(sum(gross_rp),0),
    'partner_fee_rp',coalesce(sum(partner_fee_rp),0),
    'admin_fee_rp',coalesce(sum(admin_fee_rp),0),
    'owner_net_rp',coalesce(sum(owner_net_rp),0),
    'coin_spent',coalesce(sum(charged_coin),0),
    'pending_hold_rp',coalesce(sum(owner_net_rp) FILTER(WHERE available_at>clock_timestamp()),0)
  ) INTO v_summary
  FROM androiddb_v0.owner_pc_revenue_ledger
  WHERE partner_org_id=a.org_id AND created_at>=v_from AND created_at<v_to;

  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.day),'[]'::jsonb)
  INTO v_daily
  FROM (
    SELECT (created_at AT TIME ZONE 'Asia/Jakarta')::date AS day,
      sum(gross_rp)::bigint AS gross_rp,sum(owner_net_rp)::bigint AS owner_net_rp,
      count(DISTINCT session_id)::integer AS sessions
    FROM androiddb_v0.owner_pc_revenue_ledger
    WHERE partner_org_id=a.org_id AND created_at>=v_from AND created_at<v_to
    GROUP BY 1 ORDER BY 1
  ) x;

  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.owner_net_rp DESC),'[]'::jsonb)
  INTO v_pcs
  FROM (
    SELECT pc.id AS pc_id,pc.display_name,
      sum(l.gross_rp)::bigint AS gross_rp,sum(l.owner_net_rp)::bigint AS owner_net_rp,
      count(DISTINCT l.session_id)::integer AS sessions,
      sum(l.charged_coin)::numeric(20,4) AS coin_spent
    FROM androiddb_v0.owner_pc_revenue_ledger l
    JOIN androiddb_v0.rental_pcs pc ON pc.id=l.rental_pc_id
    WHERE l.partner_org_id=a.org_id AND l.created_at>=v_from AND l.created_at<v_to
    GROUP BY pc.id,pc.display_name ORDER BY owner_net_rp DESC LIMIT 20
  ) x;

  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.gross_rp DESC),'[]'::jsonb)
  INTO v_users
  FROM (
    SELECT CASE WHEN length(coalesce(r.code,''))<=3 THEN '***'
      ELSE left(r.code,2)||repeat('*',greatest(length(r.code)-3,1))||right(r.code,1) END AS masked_user,
      sum(l.gross_rp)::bigint AS gross_rp,sum(l.owner_net_rp)::bigint AS owner_net_rp,
      count(DISTINCT l.session_id)::integer AS sessions
    FROM androiddb_v0.owner_pc_revenue_ledger l
    JOIN androiddb_v0.rental_accounts r ON r.id=l.rental_account_id
    WHERE l.partner_org_id=a.org_id AND l.created_at>=v_from AND l.created_at<v_to
    GROUP BY r.id,r.code ORDER BY gross_rp DESC LIMIT 20
  ) x;

  RETURN jsonb_build_object('ok',true,'from',v_from,'to',v_to,
    'timezone','Asia/Jakarta','summary',v_summary,
    'daily',v_daily,'top_pcs',v_pcs,'top_users',v_users);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_owner_history(
  p_session_token text,p_limit integer DEFAULT 200
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  lim integer:=least(greatest(coalesce(p_limit,200),1),500);
  v_claims jsonb;
  v_revenue jsonb;
BEGIN
  a:=private.androiddb_v0_require_owner_partner(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.requested_at DESC),'[]'::jsonb)
  INTO v_claims
  FROM (
    SELECT id,amount_rp,payout_method,status,requested_at,reviewed_at,
      paid_at,payout_reference,admin_note
    FROM androiddb_v0.owner_claim_requests
    WHERE partner_org_id=a.org_id
    ORDER BY requested_at DESC LIMIT lim
  ) x;
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb)
  INTO v_revenue
  FROM (
    SELECT l.id,l.rental_pc_id,pc.display_name,l.charged_coin,
      l.gross_rp,l.partner_fee_percent,l.admin_fee_percent,
      l.partner_fee_rp,l.admin_fee_rp,l.owner_net_rp,
      l.available_at,l.created_at
    FROM androiddb_v0.owner_pc_revenue_ledger l
    JOIN androiddb_v0.rental_pcs pc ON pc.id=l.rental_pc_id
    WHERE l.partner_org_id=a.org_id
    ORDER BY l.created_at DESC LIMIT lim
  ) x;
  RETURN jsonb_build_object('ok',true,'claims',v_claims,'revenue',v_revenue);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_owner_claim_create(
  p_session_token text,p_amount_rp bigint,p_payout_method text,p_payout_destination text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  p androiddb_v0.partner_profiles%ROWTYPE;
  f androiddb_v0.owner_fee_policies%ROWTYPE;
  v_earned bigint;
  v_reserved bigint;
  v_claim uuid;
BEGIN
  a:=private.androiddb_v0_require_owner_partner(p_session_token);
  PERFORM pg_advisory_xact_lock(hashtextextended(a.org_id::text,0));
  SELECT * INTO p FROM androiddb_v0.partner_profiles WHERE partner_org_id=a.org_id;
  SELECT * INTO f FROM androiddb_v0.owner_fee_policies
  WHERE owner_org_id=p.owner_org_id AND active_to IS NULL
  ORDER BY active_from DESC LIMIT 1;
  IF p_amount_rp IS NULL OR p_amount_rp<=0
     OR p_amount_rp<coalesce(f.minimum_claim_rp,50000) THEN
    RAISE EXCEPTION 'OWNER_PRO_CLAIM_BELOW_MINIMUM';
  END IF;
  IF p_payout_method NOT IN ('bank','ewallet')
     OR length(btrim(coalesce(p_payout_destination,''))) NOT BETWEEN 4 AND 120 THEN
    RAISE EXCEPTION 'OWNER_PRO_PAYOUT_DESTINATION_INVALID';
  END IF;

  SELECT coalesce(sum(owner_net_rp),0) INTO v_earned
  FROM androiddb_v0.owner_pc_revenue_ledger
  WHERE partner_org_id=a.org_id AND available_at<=clock_timestamp();
  SELECT coalesce(sum(amount_rp),0) INTO v_reserved
  FROM androiddb_v0.owner_claim_requests
  WHERE partner_org_id=a.org_id AND status IN ('pending','approved','paid');
  IF p_amount_rp>v_earned-v_reserved THEN
    RAISE EXCEPTION 'OWNER_PRO_CLAIM_EXCEEDS_AVAILABLE_BALANCE';
  END IF;

  INSERT INTO androiddb_v0.owner_claim_requests(
    owner_org_id,partner_org_id,amount_rp,payout_method,payout_destination
  ) VALUES(p.owner_org_id,a.org_id,p_amount_rp,p_payout_method,btrim(p_payout_destination))
  RETURNING id INTO v_claim;

  INSERT INTO androiddb_v0.owner_audit_events(
    owner_org_id,partner_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(p.owner_org_id,a.org_id,'owner',a.id,'owner_pro_claim_requested',
    'owner_claim',v_claim::text,jsonb_build_object('amount_rp',p_amount_rp,'method',p_payout_method));
  RETURN jsonb_build_object('ok',true,'claim_id',v_claim,'amount_rp',p_amount_rp,'status','pending');
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_owner_directory(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  v_partners jsonb;
  v_pcs jsonb;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.partner_name),'[]'::jsonb)
  INTO v_partners
  FROM (
    SELECT p.partner_org_id,o.name AS partner_name,p.status,p.referral_code,
      p.minimum_claim_rp,count(ass.id) FILTER(WHERE ass.unassigned_at IS NULL)::integer AS assigned_pc_count
    FROM androiddb_v0.partner_profiles p
    JOIN public.organizations o ON o.id=p.partner_org_id
    LEFT JOIN androiddb_v0.owner_pc_assignments ass ON ass.partner_org_id=p.partner_org_id
    WHERE p.owner_org_id=a.org_id
    GROUP BY p.partner_org_id,o.name,p.status,p.referral_code,p.minimum_claim_rp
  ) x;

  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.display_name),'[]'::jsonb)
  INTO v_pcs
  FROM (
    SELECT pc.id AS pc_id,pc.display_name,pc.gpu_class,pc.hourly_rupiah,
      pc.hourly_coin_units,pc.enabled,ass.id AS assignment_id,
      ass.partner_org_id,org.name AS partner_name,ass.assigned_at
    FROM androiddb_v0.rental_pcs pc
    LEFT JOIN androiddb_v0.owner_pc_assignments ass
      ON ass.rental_pc_id=pc.id AND ass.unassigned_at IS NULL
    LEFT JOIN public.organizations org ON org.id=ass.partner_org_id
    WHERE pc.org_id=a.org_id
  ) x;
  RETURN jsonb_build_object('ok',true,'partners',v_partners,'pcs',v_pcs);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_owner_fee_get(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  f androiddb_v0.owner_fee_policies%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO f FROM androiddb_v0.owner_fee_policies
  WHERE owner_org_id=a.org_id AND active_to IS NULL
  ORDER BY active_from DESC LIMIT 1;
  IF NOT FOUND THEN
    INSERT INTO androiddb_v0.owner_fee_policies(owner_org_id,created_by)
    VALUES(a.org_id,a.auth_user_id) RETURNING * INTO f;
  END IF;
  RETURN jsonb_build_object('ok',true,'total_fee_percent',f.total_fee_percent,
    'partner_fee_percent',f.partner_fee_percent,'admin_fee_percent',f.admin_fee_percent,
    'minimum_claim_rp',f.minimum_claim_rp,'hold_hours',f.hold_hours,
    'effective_from',f.active_from);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_owner_fee_set(
  p_session_token text,p_total_fee_percent numeric,p_partner_fee_percent numeric,
  p_admin_fee_percent numeric,p_minimum_claim_rp bigint
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  f androiddb_v0.owner_fee_policies%ROWTYPE;
  v_now timestamptz:=clock_timestamp();
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF p_total_fee_percent IS NULL OR p_partner_fee_percent IS NULL OR p_admin_fee_percent IS NULL
     OR p_total_fee_percent<0 OR p_total_fee_percent>50
     OR p_partner_fee_percent<0 OR p_admin_fee_percent<0
     OR round(p_partner_fee_percent+p_admin_fee_percent,2)<>round(p_total_fee_percent,2)
     OR coalesce(p_minimum_claim_rp,-1)<0 THEN
    RAISE EXCEPTION 'OWNER_PRO_FEE_POLICY_INVALID';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(a.org_id::text,46046));
  UPDATE androiddb_v0.owner_fee_policies SET active_to=v_now
  WHERE owner_org_id=a.org_id AND active_to IS NULL;
  INSERT INTO androiddb_v0.owner_fee_policies(
    owner_org_id,total_fee_percent,partner_fee_percent,admin_fee_percent,
    minimum_claim_rp,hold_hours,active_from,created_by
  ) VALUES (
    a.org_id,p_total_fee_percent,p_partner_fee_percent,p_admin_fee_percent,
    p_minimum_claim_rp,24,v_now,a.auth_user_id
  ) RETURNING * INTO f;
  INSERT INTO androiddb_v0.owner_audit_events(
    owner_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(a.org_id,'admin',a.auth_user_id,'owner_fee_policy_changed',
    'owner_fee_policy',f.id::text,
    jsonb_build_object('total_fee_percent',f.total_fee_percent,
      'partner_fee_percent',f.partner_fee_percent,'admin_fee_percent',f.admin_fee_percent,
      'minimum_claim_rp',f.minimum_claim_rp));
  RETURN jsonb_build_object('ok',true,'total_fee_percent',f.total_fee_percent,
    'partner_fee_percent',f.partner_fee_percent,'admin_fee_percent',f.admin_fee_percent,
    'minimum_claim_rp',f.minimum_claim_rp,'effective_from',f.active_from);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_owner_assign_pc(
  p_session_token text,p_partner_org_id uuid,p_pc_id uuid,p_note text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  p androiddb_v0.partner_profiles%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
  v_assignment uuid;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  PERFORM pg_advisory_xact_lock(hashtextextended(p_pc_id::text,46046));
  SELECT * INTO p FROM androiddb_v0.partner_profiles
  WHERE partner_org_id=p_partner_org_id AND owner_org_id=a.org_id AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'OWNER_PRO_PARTNER_INVALID'; END IF;
  SELECT * INTO pc FROM androiddb_v0.rental_pcs
  WHERE id=p_pc_id AND org_id=a.org_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'OWNER_PRO_PC_NOT_IN_ADMIN_ORG'; END IF;
  SELECT id INTO v_assignment FROM androiddb_v0.owner_pc_assignments
  WHERE rental_pc_id=pc.id AND unassigned_at IS NULL;
  IF v_assignment IS NOT NULL THEN
    IF EXISTS(SELECT 1 FROM androiddb_v0.owner_pc_assignments
      WHERE id=v_assignment AND partner_org_id=p_partner_org_id) THEN
      RETURN jsonb_build_object('ok',true,'assignment_id',v_assignment,'idempotent',true);
    END IF;
    RAISE EXCEPTION 'OWNER_PRO_PC_ALREADY_ASSIGNED';
  END IF;
  INSERT INTO androiddb_v0.owner_pc_assignments(
    owner_org_id,partner_org_id,rental_pc_id,assigned_by,note
  ) VALUES(a.org_id,p_partner_org_id,pc.id,a.auth_user_id,left(coalesce(p_note,''),500))
  RETURNING id INTO v_assignment;
  INSERT INTO androiddb_v0.owner_audit_events(
    owner_org_id,partner_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(a.org_id,p_partner_org_id,'admin',a.auth_user_id,'owner_pc_assigned',
    'rental_pc',pc.id::text,jsonb_build_object('assignment_id',v_assignment,'pc_name',pc.display_name));
  RETURN jsonb_build_object('ok',true,'assignment_id',v_assignment,'partner_org_id',p_partner_org_id,'pc_id',pc.id);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_owner_unassign_pc(
  p_session_token text,p_assignment_id uuid,p_note text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  x androiddb_v0.owner_pc_assignments%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  UPDATE androiddb_v0.owner_pc_assignments
  SET unassigned_at=clock_timestamp(),unassigned_by=a.auth_user_id,
      note=concat_ws(E'\n',nullif(note,''),left(coalesce(p_note,''),500))
  WHERE id=p_assignment_id AND owner_org_id=a.org_id AND unassigned_at IS NULL
  RETURNING * INTO x;
  IF NOT FOUND THEN RAISE EXCEPTION 'OWNER_PRO_ASSIGNMENT_NOT_FOUND'; END IF;
  INSERT INTO androiddb_v0.owner_audit_events(
    owner_org_id,partner_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(a.org_id,x.partner_org_id,'admin',a.auth_user_id,'owner_pc_unassigned',
    'rental_pc',x.rental_pc_id::text,jsonb_build_object('assignment_id',x.id,'note',left(coalesce(p_note,''),500)));
  RETURN jsonb_build_object('ok',true,'assignment_id',x.id,'unassigned_at',x.unassigned_at);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_owner_claims(
  p_session_token text,p_limit integer DEFAULT 300
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  rows_json jsonb;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.requested_at DESC),'[]'::jsonb)
  INTO rows_json
  FROM (
    SELECT c.id,c.partner_org_id,o.name AS partner_name,c.amount_rp,
      c.payout_method,c.payout_destination,c.status,c.requested_at,
      c.reviewed_at,c.paid_at,c.payout_reference,c.admin_note
    FROM androiddb_v0.owner_claim_requests c
    JOIN androiddb_v0.partner_profiles p ON p.partner_org_id=c.partner_org_id
    JOIN public.organizations o ON o.id=c.partner_org_id
    WHERE c.owner_org_id=a.org_id
    ORDER BY c.requested_at DESC
    LIMIT least(greatest(coalesce(p_limit,300),1),1000)
  ) x;
  RETURN jsonb_build_object('ok',true,'claims',rows_json);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_owner_claim_action(
  p_session_token text,p_claim_id uuid,p_action text,p_note text DEFAULT NULL,
  p_payout_reference text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  c androiddb_v0.owner_claim_requests%ROWTYPE;
  v_next text;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO c FROM androiddb_v0.owner_claim_requests
  WHERE id=p_claim_id AND owner_org_id=a.org_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'OWNER_PRO_CLAIM_NOT_FOUND'; END IF;
  IF p_action='approve' AND c.status='pending' THEN
    v_next:='approved';
  ELSIF p_action='reject' AND c.status IN ('pending','approved') THEN
    IF length(btrim(coalesce(p_note,'')))<3 THEN
      RAISE EXCEPTION 'OWNER_PRO_REJECTION_NOTE_REQUIRED';
    END IF;
    v_next:='rejected';
  ELSIF p_action='pay' AND c.status='approved' THEN
    IF length(btrim(coalesce(p_payout_reference,'')))<3 THEN
      RAISE EXCEPTION 'OWNER_PRO_PAYOUT_REFERENCE_REQUIRED';
    END IF;
    v_next:='paid';
  ELSE
    RAISE EXCEPTION 'OWNER_PRO_CLAIM_TRANSITION_INVALID';
  END IF;

  UPDATE androiddb_v0.owner_claim_requests
  SET status=v_next,reviewed_by=a.auth_user_id,reviewed_at=clock_timestamp(),
    paid_at=CASE WHEN v_next='paid' THEN clock_timestamp() ELSE paid_at END,
    payout_reference=CASE WHEN v_next='paid' THEN left(trim(p_payout_reference),160) ELSE payout_reference END,
    admin_note=CASE WHEN p_note IS NOT NULL THEN left(trim(p_note),500) ELSE admin_note END
  WHERE id=c.id RETURNING * INTO c;

  INSERT INTO androiddb_v0.owner_audit_events(
    owner_org_id,partner_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(c.owner_org_id,c.partner_org_id,'admin',a.auth_user_id,
    'owner_pro_claim_'||v_next,'owner_claim',c.id::text,
    jsonb_build_object('amount_rp',c.amount_rp,'payout_reference',c.payout_reference,'note',c.admin_note));
  RETURN jsonb_build_object('ok',true,'claim_id',c.id,'status',c.status,'paid_at',c.paid_at);
END;
$function$;

DO $owner046_grants$
DECLARE fn record;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='api' AND p.proname IN (
      'androiddb_v0_owner_context','androiddb_v0_owner_pc_list',
      'androiddb_v0_owner_active_sessions','androiddb_v0_owner_reports',
      'androiddb_v0_owner_history','androiddb_v0_owner_claim_create',
      'androiddb_v0_admin_owner_directory','androiddb_v0_admin_owner_fee_get',
      'androiddb_v0_admin_owner_fee_set','androiddb_v0_admin_owner_assign_pc',
      'androiddb_v0_admin_owner_unassign_pc','androiddb_v0_admin_owner_claims',
      'androiddb_v0_admin_owner_claim_action'
    )
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',fn.signature);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO stardesk_v0_runtime',fn.signature);
  END LOOP;
END;
$owner046_grants$;

REVOKE ALL ON FUNCTION private.androiddb_v0_require_owner_partner(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.androiddb_v0_owner_revenue_on_billing_event() FROM PUBLIC;

DO $owner046_postflight$
BEGIN
  IF to_regclass('androiddb_v0.owner_pc_assignments') IS NULL
     OR to_regclass('androiddb_v0.owner_pc_revenue_ledger') IS NULL
     OR to_regclass('androiddb_v0.owner_claim_requests') IS NULL
     OR to_regprocedure('api.androiddb_v0_owner_context(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_owner_assign_pc(text,uuid,uuid,text)') IS NULL
     OR NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_owner_context(text)','EXECUTE')
     OR has_table_privilege('stardesk_v0_runtime','androiddb_v0.owner_claim_requests','SELECT') THEN
    RAISE EXCEPTION 'OWNER_PRO_046_POSTFLIGHT_FAILED';
  END IF;
  IF (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton)
       <>'androiddb_v0_044_admin_daily_rental_pc_schedule' THEN
    RAISE EXCEPTION 'OWNER_PRO_046_CHANGED_SHARED_SCHEMA_MARKER';
  END IF;
END;
$owner046_postflight$;

COMMIT;
