-- StarDesk Custom migration 041: restore the Partner domain on the existing DB 040 baseline.
-- Additive Partner-only schema; does not install or enable legacy Reseller stock/commerce tables.
-- Partner client accounts are created only after explicit Admin review (manual verification in this release).
BEGIN;

DO $preflight$
DECLARE v text; scale_value integer; price_value integer;
BEGIN
  SELECT schema_version INTO v FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE FOR UPDATE;
  SELECT coin_scale,coin_price_rupiah INTO scale_value,price_value
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF v <> 'androiddb_v0_040_remote_coin_session_safety' OR scale_value <> 1 OR price_value <> 10 THEN
    RAISE EXCEPTION 'STAR_DESK_041_REQUIRES_040_COIN_SESSION_SAFETY (schema %, scale %, price %)',v,scale_value,price_value;
  END IF;
END;
$preflight$;

-- Internal organizations keep kind='reseller' only for compatibility with the existing
-- organization-kind constraint. All user-facing surfaces identify these as Partner.
ALTER TABLE public.billing_control_accounts
  DROP CONSTRAINT IF EXISTS billing_control_accounts_role_ck;
ALTER TABLE public.billing_control_accounts
  ADD CONSTRAINT billing_control_accounts_role_ck
  CHECK (role IN ('SUPER_ADMIN','RESELLER_ADMIN','PARTNER_ADMIN'));

CREATE TABLE IF NOT EXISTS androiddb_v0.partner_profiles (
  partner_org_id uuid PRIMARY KEY REFERENCES public.organizations(id) ON DELETE RESTRICT,
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  referral_code text NOT NULL UNIQUE CHECK (referral_code ~ '^[A-Z0-9_-]{6,24}$'),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','suspended','closed')),
  minimum_claim_rp bigint NOT NULL DEFAULT 50000 CHECK (minimum_claim_rp >= 0),
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_partner_profiles_owner_idx
  ON androiddb_v0.partner_profiles(owner_org_id,status);

CREATE TABLE IF NOT EXISTS androiddb_v0.partner_registration_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  partner_org_id uuid NOT NULL REFERENCES androiddb_v0.partner_profiles(partner_org_id) ON DELETE RESTRICT,
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  referral_code_snapshot text NOT NULL,
  client_code text NOT NULL CHECK (client_code ~ '^[A-Z0-9_-]{3,40}$'),
  client_name text NOT NULL CHECK (length(btrim(client_name)) BETWEEN 2 AND 120),
  phone_e164 text NOT NULL CHECK (phone_e164 ~ '^\+628[0-9]{8,12}$'),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected','cancelled')),
  created_by_billing_account_id uuid NOT NULL REFERENCES public.billing_control_accounts(id) ON DELETE RESTRICT,
  rental_account_id uuid UNIQUE REFERENCES androiddb_v0.rental_accounts(id) ON DELETE RESTRICT,
  reviewed_by uuid,
  reviewed_at timestamptz,
  review_note text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_partner_registrations_partner_recent_idx
  ON androiddb_v0.partner_registration_requests(partner_org_id,created_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_partner_registrations_owner_status_idx
  ON androiddb_v0.partner_registration_requests(owner_org_id,status,created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_partner_registrations_active_code_uidx
  ON androiddb_v0.partner_registration_requests(client_code)
  WHERE status IN ('pending','approved');

CREATE TABLE IF NOT EXISTS androiddb_v0.partner_member_attributions (
  rental_account_id uuid PRIMARY KEY REFERENCES androiddb_v0.rental_accounts(id) ON DELETE RESTRICT,
  partner_org_id uuid NOT NULL REFERENCES androiddb_v0.partner_profiles(partner_org_id) ON DELETE RESTRICT,
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  referral_code_snapshot text NOT NULL,
  registration_request_id uuid NOT NULL UNIQUE
    REFERENCES androiddb_v0.partner_registration_requests(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_partner_attributions_partner_idx
  ON androiddb_v0.partner_member_attributions(partner_org_id,created_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.partner_commission_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  partner_org_id uuid NOT NULL REFERENCES androiddb_v0.partner_profiles(partner_org_id) ON DELETE RESTRICT,
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id) ON DELETE RESTRICT,
  source_order_id uuid NOT NULL UNIQUE REFERENCES androiddb_v0.coin_topup_orders(id) ON DELETE RESTRICT,
  topup_no smallint NOT NULL CHECK (topup_no BETWEEN 1 AND 5),
  base_amount_rp bigint NOT NULL CHECK (base_amount_rp > 0),
  rate_percent numeric(5,2) NOT NULL DEFAULT 10 CHECK (rate_percent=10),
  commission_amount_rp bigint NOT NULL CHECK (commission_amount_rp >= 0),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','available','reversed')),
  available_at timestamptz NOT NULL,
  reversal_of uuid REFERENCES androiddb_v0.partner_commission_ledger(id) ON DELETE RESTRICT,
  reversal_reason text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(partner_org_id,rental_account_id,topup_no)
);
CREATE INDEX IF NOT EXISTS androiddb_v0_partner_commissions_recent_idx
  ON androiddb_v0.partner_commission_ledger(partner_org_id,created_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_partner_commissions_status_idx
  ON androiddb_v0.partner_commission_ledger(partner_org_id,status,available_at);

CREATE TABLE IF NOT EXISTS androiddb_v0.partner_claim_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  partner_org_id uuid NOT NULL REFERENCES androiddb_v0.partner_profiles(partner_org_id) ON DELETE RESTRICT,
  amount_rp bigint NOT NULL CHECK (amount_rp > 0),
  payout_method text NOT NULL CHECK (payout_method IN ('bank','ewallet')),
  payout_destination text NOT NULL CHECK (length(btrim(payout_destination)) BETWEEN 4 AND 120),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','paid','rejected','cancelled')),
  requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  reviewed_by uuid,
  reviewed_at timestamptz,
  paid_at timestamptz,
  payout_reference text,
  admin_note text
);
CREATE INDEX IF NOT EXISTS androiddb_v0_partner_claim_queue_idx
  ON androiddb_v0.partner_claim_requests(status,requested_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_partner_claim_partner_idx
  ON androiddb_v0.partner_claim_requests(partner_org_id,requested_at DESC);

CREATE TABLE IF NOT EXISTS androiddb_v0.partner_audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  partner_org_id uuid NOT NULL REFERENCES androiddb_v0.partner_profiles(partner_org_id) ON DELETE RESTRICT,
  actor_type text NOT NULL CHECK (actor_type IN ('partner','admin','system')),
  actor_id uuid,
  action text NOT NULL,
  target_type text,
  target_id text,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_partner_audit_recent_idx
  ON androiddb_v0.partner_audit_events(partner_org_id,created_at DESC);

ALTER TABLE androiddb_v0.partner_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.partner_registration_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.partner_member_attributions ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.partner_commission_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.partner_claim_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE androiddb_v0.partner_audit_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
  androiddb_v0.partner_profiles,
  androiddb_v0.partner_registration_requests,
  androiddb_v0.partner_member_attributions,
  androiddb_v0.partner_commission_ledger,
  androiddb_v0.partner_claim_requests,
  androiddb_v0.partner_audit_events
FROM PUBLIC,stardesk_v0_runtime,stardesk_v0_login;

CREATE OR REPLACE FUNCTION private.androiddb_v0_require_partner(p_session_token text)
RETURNS public.billing_control_accounts
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','private','androiddb_v0','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  o public.organizations%ROWTYPE;
  p androiddb_v0.partner_profiles%ROWTYPE;
BEGIN
  a:=private.billing_account_by_token(p_session_token);
  IF a.role<>'PARTNER_ADMIN' THEN RAISE EXCEPTION 'PARTNER_ROLE_REQUIRED'; END IF;
  SELECT * INTO o FROM public.organizations WHERE id=a.org_id AND status='active';
  IF NOT FOUND OR o.kind<>'reseller' OR o.parent_org_id IS NULL THEN
    RAISE EXCEPTION 'PARTNER_ORGANIZATION_INVALID';
  END IF;
  SELECT * INTO p FROM androiddb_v0.partner_profiles
  WHERE partner_org_id=a.org_id AND owner_org_id=o.parent_org_id AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'PARTNER_NOT_CONFIGURED_OR_SUSPENDED'; END IF;
  RETURN a;
END;
$function$;

-- Admin creates a Partner organization and receives an automatically generated code.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_create(
  p_session_token text,p_name text,p_slug text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','private','androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  v_name text:=trim(coalesce(p_name,''));
  v_slug text;
  v_org uuid;
  v_code text;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF length(v_name) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'PARTNER_NAME_INVALID'; END IF;
  v_slug:=lower(regexp_replace(coalesce(nullif(trim(p_slug),''),v_name),'[^a-zA-Z0-9]+','-','g'));
  v_slug:=trim(both '-' from v_slug);
  IF length(v_slug)<2 THEN v_slug:='partner'; END IF;
  v_slug:=left(v_slug,40)||'-'||substr(replace(gen_random_uuid()::text,'-',''),1,8);
  v_code:='AGR-P-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));

  INSERT INTO public.organizations(id,parent_org_id,name,slug,kind,status)
  VALUES(gen_random_uuid(),a.org_id,v_name,v_slug,'reseller','active')
  RETURNING id INTO v_org;

  IF a.auth_user_id IS NOT NULL THEN
    INSERT INTO public.org_members(org_id,auth_user_id,role)
    VALUES(v_org,a.auth_user_id,'owner') ON CONFLICT DO NOTHING;
  END IF;

  INSERT INTO androiddb_v0.partner_profiles(partner_org_id,owner_org_id,referral_code,created_by)
  VALUES(v_org,a.org_id,v_code,a.auth_user_id);

  INSERT INTO androiddb_v0.partner_audit_events(
    partner_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(v_org,'admin',a.auth_user_id,'partner_created','partner_profile',v_org::text,
    jsonb_build_object('name',v_name,'referral_code',v_code));

  RETURN jsonb_build_object('ok',true,'partner_org_id',v_org,'partner_name',v_name,
    'partner_slug',v_slug,'referral_code',v_code,'minimum_claim_rp',50000,'status','active');
END;
$function$;

-- Partner Billing Control account management is intentionally separate from legacy Reseller roles.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_account(
  p_session_token text,p_action text,p_username text DEFAULT NULL,p_password text DEFAULT NULL,
  p_status text DEFAULT 'active',p_partner_org_id uuid DEFAULT NULL,
  p_display_name text DEFAULT NULL,p_user_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','private','androiddb_v0','extensions','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  b public.billing_control_accounts%ROWTYPE;
  v_username text:=lower(trim(coalesce(p_username,'')));
  p androiddb_v0.partner_profiles%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF p_action='create' THEN
    SELECT * INTO p FROM androiddb_v0.partner_profiles
    WHERE partner_org_id=p_partner_org_id AND owner_org_id=a.org_id AND status='active';
    IF NOT FOUND THEN RAISE EXCEPTION 'PARTNER_NOT_FOUND_OR_INACTIVE'; END IF;
    IF v_username !~ '^[a-z0-9][a-z0-9._-]{2,39}$' THEN RAISE EXCEPTION 'PARTNER_USERNAME_INVALID'; END IF;
    IF length(coalesce(p_password,''))<12 THEN RAISE EXCEPTION 'PARTNER_PASSWORD_MIN_12'; END IF;
    IF p_status NOT IN ('active','disabled') THEN RAISE EXCEPTION 'PARTNER_ACCOUNT_STATUS_INVALID'; END IF;
    IF EXISTS(SELECT 1 FROM public.billing_control_accounts WHERE lower(username)=v_username) THEN
      RAISE EXCEPTION 'USERNAME_EXISTS';
    END IF;
    INSERT INTO public.billing_control_accounts(
      auth_user_id,username,role,org_id,status,display_name,must_change_password,password_hash
    ) VALUES (
      NULL,v_username,'PARTNER_ADMIN',p_partner_org_id,p_status,
      nullif(trim(p_display_name),''),true,extensions.crypt(p_password,extensions.gen_salt('bf'))
    ) RETURNING * INTO b;
  ELSIF p_action='update' THEN
    SELECT * INTO b FROM public.billing_control_accounts bca
    WHERE bca.id=p_user_id AND bca.role='PARTNER_ADMIN' AND bca.org_id=p_partner_org_id
      AND EXISTS(SELECT 1 FROM androiddb_v0.partner_profiles pp
        WHERE pp.partner_org_id=bca.org_id AND pp.owner_org_id=a.org_id)
    FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'PARTNER_ACCOUNT_NOT_FOUND'; END IF;
    IF v_username !~ '^[a-z0-9][a-z0-9._-]{2,39}$' THEN RAISE EXCEPTION 'PARTNER_USERNAME_INVALID'; END IF;
    IF p_status NOT IN ('active','disabled') THEN RAISE EXCEPTION 'PARTNER_ACCOUNT_STATUS_INVALID'; END IF;
    IF EXISTS(SELECT 1 FROM public.billing_control_accounts WHERE lower(username)=v_username AND id<>b.id) THEN
      RAISE EXCEPTION 'USERNAME_EXISTS';
    END IF;
    IF p_password IS NOT NULL AND p_password<>'' AND length(p_password)<12 THEN
      RAISE EXCEPTION 'PARTNER_PASSWORD_MIN_12';
    END IF;
    UPDATE public.billing_control_accounts SET
      username=v_username,status=p_status,display_name=nullif(trim(p_display_name),''),
      updated_at=clock_timestamp()
    WHERE id=b.id;
    IF p_password IS NOT NULL AND p_password<>'' THEN
      UPDATE public.billing_control_accounts SET
        password_hash=extensions.crypt(p_password,extensions.gen_salt('bf')),
        must_change_password=true,failed_attempts=0,locked_until=NULL
      WHERE id=b.id;
      UPDATE public.billing_control_sessions SET revoked_at=clock_timestamp()
      WHERE billing_account_id=b.id AND revoked_at IS NULL;
    END IF;
    IF p_status='disabled' THEN
      UPDATE public.billing_control_sessions SET revoked_at=clock_timestamp()
      WHERE billing_account_id=b.id AND revoked_at IS NULL;
    END IF;
    SELECT * INTO b FROM public.billing_control_accounts WHERE id=b.id;
  ELSIF p_action='delete' THEN
    SELECT * INTO b FROM public.billing_control_accounts bca
    WHERE bca.id=p_user_id AND bca.role='PARTNER_ADMIN' AND bca.org_id=p_partner_org_id
      AND EXISTS(SELECT 1 FROM androiddb_v0.partner_profiles pp
        WHERE pp.partner_org_id=bca.org_id AND pp.owner_org_id=a.org_id)
    FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'PARTNER_ACCOUNT_NOT_FOUND'; END IF;
    UPDATE public.billing_control_sessions SET revoked_at=clock_timestamp()
    WHERE billing_account_id=b.id AND revoked_at IS NULL;
    DELETE FROM public.billing_control_accounts WHERE id=b.id;
    INSERT INTO androiddb_v0.partner_audit_events(partner_org_id,actor_type,actor_id,action,target_type,target_id,payload)
    VALUES(p_partner_org_id,'admin',a.auth_user_id,'partner_account_deleted','billing_account',b.id::text,
      jsonb_build_object('username',b.username));
    RETURN jsonb_build_object('ok',true,'deleted',true,'id',b.id);
  ELSE
    RAISE EXCEPTION 'PARTNER_ACCOUNT_ACTION_INVALID';
  END IF;

  INSERT INTO androiddb_v0.partner_audit_events(partner_org_id,actor_type,actor_id,action,target_type,target_id,payload)
  VALUES(p_partner_org_id,'admin',a.auth_user_id,'partner_account_'||p_action,'billing_account',b.id::text,
    jsonb_build_object('username',b.username,'status',b.status,'must_change_password',b.must_change_password));

  RETURN jsonb_build_object('ok',true,'id',b.id,'username',b.username,'role',b.role,
    'partner_org_id',b.org_id,'status',b.status,'must_change_password',b.must_change_password);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_update(
  p_session_token text,p_partner_org_id uuid,p_status text DEFAULT 'active',
  p_minimum_claim_rp bigint DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','private','androiddb_v0','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; p androiddb_v0.partner_profiles%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO p FROM androiddb_v0.partner_profiles
  WHERE partner_org_id=p_partner_org_id AND owner_org_id=a.org_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'PARTNER_NOT_FOUND'; END IF;
  IF p_status NOT IN ('active','suspended','closed') THEN RAISE EXCEPTION 'PARTNER_STATUS_INVALID'; END IF;
  IF coalesce(p_minimum_claim_rp,0)<0 THEN RAISE EXCEPTION 'PARTNER_MINIMUM_CLAIM_INVALID'; END IF;
  UPDATE androiddb_v0.partner_profiles
    SET status=p_status,minimum_claim_rp=coalesce(p_minimum_claim_rp,0),updated_at=clock_timestamp()
  WHERE partner_org_id=p_partner_org_id;
  INSERT INTO androiddb_v0.partner_audit_events(partner_org_id,actor_type,actor_id,action,target_type,target_id,payload)
  VALUES(p_partner_org_id,'admin',a.auth_user_id,'partner_policy_updated','partner_profile',p_partner_org_id::text,
    jsonb_build_object('status',p_status,'minimum_claim_rp',p_minimum_claim_rp));
  RETURN jsonb_build_object('ok',true,'partner_org_id',p_partner_org_id,'status',p_status,
    'minimum_claim_rp',coalesce(p_minimum_claim_rp,0));
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_partner_register_client(
  p_session_token text,p_client_code text,p_client_name text,p_phone_number text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','private','androiddb_v0','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  p androiddb_v0.partner_profiles%ROWTYPE;
  v_code text:=upper(trim(coalesce(p_client_code,'')));
  v_name text:=trim(coalesce(p_client_name,''));
  v_phone text:=regexp_replace(coalesce(p_phone_number,''),'[^0-9+]','','g');
  request_id uuid;
BEGIN
  a:=private.androiddb_v0_require_partner(p_session_token);
  IF v_code !~ '^[A-Z0-9_-]{3,40}$' THEN RAISE EXCEPTION 'PARTNER_CLIENT_CODE_INVALID'; END IF;
  IF length(v_name) NOT BETWEEN 2 AND 120 THEN RAISE EXCEPTION 'PARTNER_CLIENT_NAME_INVALID'; END IF;
  IF v_phone ~ '^08[0-9]{8,12}$' THEN
    v_phone:='+62'||substr(v_phone,2);
  ELSIF v_phone ~ '^628[0-9]{8,12}$' THEN
    v_phone:='+'||v_phone;
  END IF;
  IF v_phone !~ '^\+628[0-9]{8,12}$' THEN RAISE EXCEPTION 'PARTNER_PHONE_INVALID'; END IF;

  SELECT * INTO p FROM androiddb_v0.partner_profiles
  WHERE partner_org_id=a.org_id AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'PARTNER_NOT_CONFIGURED_OR_SUSPENDED'; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_code,0));
  IF EXISTS(SELECT 1 FROM androiddb_v0.rental_accounts WHERE upper(code)=v_code) THEN
    RAISE EXCEPTION 'PARTNER_CLIENT_ALREADY_EXISTS';
  END IF;
  IF EXISTS(SELECT 1 FROM androiddb_v0.partner_registration_requests
            WHERE client_code=v_code AND status IN ('pending','approved')) THEN
    RAISE EXCEPTION 'PARTNER_CLIENT_REGISTRATION_EXISTS';
  END IF;

  INSERT INTO androiddb_v0.partner_registration_requests(
    partner_org_id,owner_org_id,referral_code_snapshot,client_code,client_name,phone_e164,
    created_by_billing_account_id
  ) VALUES(a.org_id,p.owner_org_id,p.referral_code,v_code,v_name,v_phone,a.id)
  RETURNING id INTO request_id;

  INSERT INTO androiddb_v0.partner_audit_events(partner_org_id,actor_type,actor_id,action,target_type,target_id,payload)
  VALUES(a.org_id,'partner',a.id,'client_registration_submitted','registration',request_id::text,
    jsonb_build_object('client_code',v_code,'client_name',v_name,'phone_e164',v_phone));

  RETURN jsonb_build_object('ok',true,'request_id',request_id,'client_code',v_code,
    'referral_code',p.referral_code,'status','pending','message','Pendaftaran menunggu verifikasi Admin.');
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_partner_registrations(
  p_session_token text,p_limit integer DEFAULT 200
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.billing_control_accounts%ROWTYPE; rows_json jsonb;
BEGIN
  a:=private.androiddb_v0_require_partner(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO rows_json
  FROM (
    SELECT id AS request_id,
      CASE WHEN length(client_code)<=4 THEN repeat('*',length(client_code))
           ELSE left(client_code,2)||repeat('*',greatest(length(client_code)-4,2))||right(client_code,2) END AS client_code,
      CASE WHEN length(client_name)<=1 THEN '***' ELSE left(client_name,1)||'***' END AS client_name,
      CASE WHEN length(phone_e164)<=7 THEN '***'
           ELSE left(phone_e164,4)||repeat('*',greatest(length(phone_e164)-7,3))||right(phone_e164,3) END AS phone_e164,
      status,review_note,created_at,reviewed_at
    FROM androiddb_v0.partner_registration_requests
    WHERE partner_org_id=a.org_id
    ORDER BY created_at DESC LIMIT least(greatest(coalesce(p_limit,200),1),500)
  ) x;
  RETURN jsonb_build_object('ok',true,'registrations',rows_json);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_partner_members(
  p_session_token text,p_limit integer DEFAULT 200
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.billing_control_accounts%ROWTYPE; rows_json jsonb;
BEGIN
  a:=private.androiddb_v0_require_partner(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO rows_json
  FROM (
    SELECT r.id AS rental_account_id,
      CASE WHEN length(r.code)<=4 THEN repeat('*',length(r.code))
           ELSE left(r.code,2)||repeat('*',greatest(length(r.code)-4,2))||right(r.code,2) END AS client_code,
      CASE WHEN length(r.client_label)<=1 THEN '***' ELSE left(r.client_label,1)||'***' END AS client_name,
      CASE WHEN length(pr.phone_e164)<=7 THEN '***'
           ELSE left(pr.phone_e164,4)||repeat('*',greatest(length(pr.phone_e164)-7,3))||right(pr.phone_e164,3) END AS phone_e164,
      pr.status AS registration_status,r.status AS account_status,pr.created_at,
      count(c.id)::integer AS commission_topups_used,
      coalesce(sum(c.commission_amount_rp) FILTER(WHERE c.status<>'reversed'),0)::bigint AS commission_earned_rp,
      coalesce(w.balance,0) AS coin_balance,
      (SELECT count(*)::integer FROM androiddb_v0.coin_topup_orders o
       WHERE o.rental_account_id=r.id AND o.payment_method='qris_static' AND o.status='approved') AS approved_topup_count
    FROM androiddb_v0.partner_member_attributions m
    JOIN androiddb_v0.partner_registration_requests pr ON pr.id=m.registration_request_id
    JOIN androiddb_v0.rental_accounts r ON r.id=m.rental_account_id
    LEFT JOIN androiddb_v0.partner_commission_ledger c
      ON c.rental_account_id=r.id AND c.reversal_of IS NULL
    LEFT JOIN androiddb_v0.coin_wallets w ON w.rental_account_id=r.id
    WHERE m.partner_org_id=a.org_id
    GROUP BY r.id,r.code,r.client_label,pr.phone_e164,pr.status,pr.created_at,w.balance
    ORDER BY pr.created_at DESC
    LIMIT least(greatest(coalesce(p_limit,200),1),500)
  ) x;
  RETURN jsonb_build_object('ok',true,'members',rows_json);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_partner_context(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  p androiddb_v0.partner_profiles%ROWTYPE;
  v_clients bigint:=0;
  v_pending bigint:=0;
  v_paying bigint:=0;
  v_topup_volume bigint:=0;
  v_commission_total bigint:=0;
  v_commission_pending bigint:=0;
  v_commission_available bigint:=0;
  v_claim_reserved bigint:=0;
  v_claim_paid bigint:=0;
BEGIN
  a:=private.androiddb_v0_require_partner(p_session_token);
  SELECT * INTO p FROM androiddb_v0.partner_profiles WHERE partner_org_id=a.org_id;
  UPDATE androiddb_v0.partner_commission_ledger
  SET status='available'
  WHERE partner_org_id=a.org_id AND status='pending' AND available_at<=clock_timestamp();

  SELECT count(*) FILTER(WHERE status='approved'),
         count(*) FILTER(WHERE status='pending')
    INTO v_clients,v_pending
  FROM androiddb_v0.partner_registration_requests WHERE partner_org_id=a.org_id;

  SELECT count(DISTINCT m.rental_account_id),
         coalesce(sum(o.amount_rupiah),0)
    INTO v_paying,v_topup_volume
  FROM androiddb_v0.partner_member_attributions m
  JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
  WHERE m.partner_org_id=a.org_id AND o.payment_method='qris_static' AND o.status='approved';

  SELECT coalesce(sum(commission_amount_rp) FILTER(WHERE status<>'reversed'),0),
         coalesce(sum(commission_amount_rp) FILTER(WHERE status='pending'),0),
         coalesce(sum(commission_amount_rp) FILTER(WHERE status='available'),0)
    INTO v_commission_total,v_commission_pending,v_commission_available
  FROM androiddb_v0.partner_commission_ledger
  WHERE partner_org_id=a.org_id AND reversal_of IS NULL;

  SELECT coalesce(sum(amount_rp) FILTER(WHERE status IN ('pending','approved')),0),
         coalesce(sum(amount_rp) FILTER(WHERE status='paid'),0)
    INTO v_claim_reserved,v_claim_paid
  FROM androiddb_v0.partner_claim_requests WHERE partner_org_id=a.org_id;

  RETURN jsonb_build_object(
    'ok',true,'partner_org_id',a.org_id,'username',a.username,
    'display_name',coalesce(a.display_name,a.username),'referral_code',p.referral_code,
    'partner_status',p.status,'minimum_claim_rp',p.minimum_claim_rp,
    'total_clients',v_clients,'pending_registrations',v_pending,
    'clients_with_topup',v_paying,'topup_volume_rp',v_topup_volume,
    'commission_total_rp',v_commission_total,'commission_pending_rp',v_commission_pending,
    'commission_available_rp',greatest(0,v_commission_available-v_claim_reserved-v_claim_paid),
    'commission_paid_rp',v_claim_paid
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_partner_claim_create(
  p_session_token text,p_amount_rp bigint,p_payout_method text,p_payout_destination text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.billing_control_accounts%ROWTYPE;
  p androiddb_v0.partner_profiles%ROWTYPE;
  earned bigint;
  reserved bigint;
  claim_id uuid;
BEGIN
  a:=private.androiddb_v0_require_partner(p_session_token);
  PERFORM pg_advisory_xact_lock(hashtextextended(a.org_id::text,0));
  SELECT * INTO p FROM androiddb_v0.partner_profiles WHERE partner_org_id=a.org_id;
  UPDATE androiddb_v0.partner_commission_ledger SET status='available'
  WHERE partner_org_id=a.org_id AND status='pending' AND available_at<=clock_timestamp();
  IF p_amount_rp IS NULL OR p_amount_rp<=0 OR p_amount_rp<p.minimum_claim_rp THEN
    RAISE EXCEPTION 'PARTNER_CLAIM_BELOW_MINIMUM';
  END IF;
  IF p_payout_method NOT IN ('bank','ewallet')
     OR length(trim(coalesce(p_payout_destination,''))) NOT BETWEEN 4 AND 120 THEN
    RAISE EXCEPTION 'PARTNER_PAYOUT_DESTINATION_INVALID';
  END IF;
  SELECT coalesce(sum(commission_amount_rp),0) INTO earned
  FROM androiddb_v0.partner_commission_ledger
  WHERE partner_org_id=a.org_id AND status='available' AND reversal_of IS NULL;
  SELECT coalesce(sum(amount_rp),0) INTO reserved
  FROM androiddb_v0.partner_claim_requests
  WHERE partner_org_id=a.org_id AND status IN ('pending','approved','paid');
  IF p_amount_rp>earned-reserved THEN RAISE EXCEPTION 'PARTNER_CLAIM_EXCEEDS_AVAILABLE_BALANCE'; END IF;

  INSERT INTO androiddb_v0.partner_claim_requests(partner_org_id,amount_rp,payout_method,payout_destination)
  VALUES(a.org_id,p_amount_rp,p_payout_method,trim(p_payout_destination))
  RETURNING id INTO claim_id;
  INSERT INTO androiddb_v0.partner_audit_events(partner_org_id,actor_type,actor_id,action,target_type,target_id,payload)
  VALUES(a.org_id,'partner',a.id,'claim_requested','partner_claim',claim_id::text,
    jsonb_build_object('amount_rp',p_amount_rp,'payout_method',p_payout_method));
  RETURN jsonb_build_object('ok',true,'claim_id',claim_id,'amount_rp',p_amount_rp,'status','pending');
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_partner_history(
  p_session_token text,p_limit integer DEFAULT 200
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.billing_control_accounts%ROWTYPE; lim integer;
BEGIN
  a:=private.androiddb_v0_require_partner(p_session_token);
  lim:=least(greatest(coalesce(p_limit,200),1),500);
  UPDATE androiddb_v0.partner_commission_ledger SET status='available'
  WHERE partner_org_id=a.org_id AND status='pending' AND available_at<=clock_timestamp();
  RETURN jsonb_build_object(
    'ok',true,
    'registrations',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC) FROM (
      SELECT id AS request_id,
        CASE WHEN length(client_code)<=4 THEN repeat('*',length(client_code))
             ELSE left(client_code,2)||repeat('*',greatest(length(client_code)-4,2))||right(client_code,2) END AS client_code,
        CASE WHEN length(client_name)<=1 THEN '***' ELSE left(client_name,1)||'***' END AS client_name,
        CASE WHEN length(phone_e164)<=7 THEN '***'
             ELSE left(phone_e164,4)||repeat('*',greatest(length(phone_e164)-7,3))||right(phone_e164,3) END AS phone_e164,
        status,review_note,created_at,reviewed_at
      FROM androiddb_v0.partner_registration_requests WHERE partner_org_id=a.org_id
      ORDER BY created_at DESC LIMIT lim) x),'[]'::jsonb),
    'commissions',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC) FROM (
      SELECT c.id,c.source_order_id,
        CASE WHEN length(r.code)<=4 THEN repeat('*',length(r.code))
             ELSE left(r.code,2)||repeat('*',greatest(length(r.code)-4,2))||right(r.code,2) END AS client_code,
        c.topup_no,c.base_amount_rp,
        c.rate_percent,c.commission_amount_rp,c.status,c.available_at,c.created_at
      FROM androiddb_v0.partner_commission_ledger c
      JOIN androiddb_v0.rental_accounts r ON r.id=c.rental_account_id
      WHERE c.partner_org_id=a.org_id
      ORDER BY c.created_at DESC LIMIT lim) x),'[]'::jsonb),
    'claims',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.requested_at DESC) FROM (
      SELECT id,amount_rp,payout_method,status,requested_at,reviewed_at,paid_at,
        payout_reference,admin_note
      FROM androiddb_v0.partner_claim_requests WHERE partner_org_id=a.org_id
      ORDER BY requested_at DESC LIMIT lim) x),'[]'::jsonb)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_profiles(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; rows_json jsonb;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.partner_name),'[]'::jsonb) INTO rows_json
  FROM (
    SELECT p.partner_org_id,p.owner_org_id,o.name AS partner_name,o.slug AS partner_slug,
      p.referral_code,p.status,p.minimum_claim_rp,p.created_at,
      coalesce((SELECT jsonb_agg(jsonb_build_object('id',b.id,'username',b.username,
        'display_name',b.display_name,'status',b.status,'last_login_at',b.last_login_at)
        ORDER BY b.username) FROM public.billing_control_accounts b
        WHERE b.org_id=p.partner_org_id AND b.role='PARTNER_ADMIN'),'[]'::jsonb) AS accounts,
      (SELECT count(*)::integer FROM androiddb_v0.partner_registration_requests pr
        WHERE pr.partner_org_id=p.partner_org_id AND pr.status='approved') AS client_count,
      (SELECT count(*)::integer FROM androiddb_v0.partner_registration_requests pr
        WHERE pr.partner_org_id=p.partner_org_id AND pr.status='pending') AS pending_client_count
    FROM androiddb_v0.partner_profiles p
    JOIN public.organizations o ON o.id=p.partner_org_id
    WHERE p.owner_org_id=a.org_id
  ) x;
  RETURN jsonb_build_object('ok',true,'partners',rows_json);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_registrations(
  p_session_token text,p_status text DEFAULT 'pending',p_limit integer DEFAULT 300
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; rows_json jsonb; v_status text:=coalesce(p_status,'pending');
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF v_status NOT IN ('pending','approved','rejected','cancelled','all') THEN
    RAISE EXCEPTION 'PARTNER_REGISTRATION_FILTER_INVALID';
  END IF;
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO rows_json
  FROM (
    SELECT pr.id AS request_id,pr.partner_org_id,o.name AS partner_name,p.referral_code,
      pr.client_code,pr.client_name,pr.phone_e164,pr.status,pr.created_at,
      pr.reviewed_at,pr.review_note,pr.rental_account_id
    FROM androiddb_v0.partner_registration_requests pr
    JOIN androiddb_v0.partner_profiles p ON p.partner_org_id=pr.partner_org_id
    JOIN public.organizations o ON o.id=pr.partner_org_id
    WHERE pr.owner_org_id=a.org_id AND (v_status='all' OR pr.status=v_status)
    ORDER BY pr.created_at DESC LIMIT least(greatest(coalesce(p_limit,300),1),1000)
  ) x;
  RETURN jsonb_build_object('ok',true,'registrations',rows_json);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_registration_review(
  p_session_token text,p_request_id uuid,p_action text,p_note text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  pr androiddb_v0.partner_registration_requests%ROWTYPE;
  p androiddb_v0.partner_profiles%ROWTYPE;
  rental_id uuid;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO pr FROM androiddb_v0.partner_registration_requests
  WHERE id=p_request_id AND owner_org_id=a.org_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'PARTNER_REGISTRATION_NOT_FOUND'; END IF;
  IF pr.status<>'pending' THEN RAISE EXCEPTION 'PARTNER_REGISTRATION_NOT_PENDING'; END IF;
  SELECT * INTO p FROM androiddb_v0.partner_profiles
  WHERE partner_org_id=pr.partner_org_id AND owner_org_id=a.org_id FOR UPDATE;
  IF NOT FOUND OR p.status<>'active' THEN RAISE EXCEPTION 'PARTNER_NOT_ACTIVE'; END IF;

  IF p_action='approve' THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(pr.client_code,0));
    IF EXISTS(SELECT 1 FROM androiddb_v0.rental_accounts WHERE upper(code)=pr.client_code) THEN
      RAISE EXCEPTION 'PARTNER_CLIENT_ALREADY_EXISTS';
    END IF;
    INSERT INTO androiddb_v0.rental_accounts(org_id,code,client_label,status,created_by)
    VALUES(pr.owner_org_id,pr.client_code,pr.client_name,'active',a.auth_user_id)
    RETURNING id INTO rental_id;
    INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
    VALUES(rental_id) ON CONFLICT(rental_account_id) DO NOTHING;
    INSERT INTO androiddb_v0.partner_member_attributions(
      rental_account_id,partner_org_id,owner_org_id,referral_code_snapshot,registration_request_id
    ) VALUES(rental_id,pr.partner_org_id,pr.owner_org_id,pr.referral_code_snapshot,pr.id);
    UPDATE androiddb_v0.partner_registration_requests
      SET status='approved',rental_account_id=rental_id,reviewed_by=a.auth_user_id,
          reviewed_at=clock_timestamp(),review_note=left(coalesce(p_note,'Verified by Admin'),500),
          updated_at=clock_timestamp()
    WHERE id=pr.id;
    INSERT INTO androiddb_v0.partner_audit_events(partner_org_id,actor_type,actor_id,action,target_type,target_id,payload)
    VALUES(pr.partner_org_id,'admin',a.auth_user_id,'client_registration_approved','registration',pr.id::text,
      jsonb_build_object('rental_account_id',rental_id,'client_code',pr.client_code));
    RETURN jsonb_build_object('ok',true,'request_id',pr.id,'rental_account_id',rental_id,
      'client_code',pr.client_code,'status','approved');
  ELSIF p_action='reject' THEN
    IF length(trim(coalesce(p_note,'')))<3 THEN RAISE EXCEPTION 'PARTNER_REJECTION_NOTE_REQUIRED'; END IF;
    UPDATE androiddb_v0.partner_registration_requests
      SET status='rejected',reviewed_by=a.auth_user_id,reviewed_at=clock_timestamp(),
          review_note=left(trim(p_note),500),updated_at=clock_timestamp()
    WHERE id=pr.id;
    INSERT INTO androiddb_v0.partner_audit_events(partner_org_id,actor_type,actor_id,action,target_type,target_id,payload)
    VALUES(pr.partner_org_id,'admin',a.auth_user_id,'client_registration_rejected','registration',pr.id::text,
      jsonb_build_object('client_code',pr.client_code,'note',left(trim(p_note),500)));
    RETURN jsonb_build_object('ok',true,'request_id',pr.id,'client_code',pr.client_code,'status','rejected');
  ELSE
    RAISE EXCEPTION 'PARTNER_REGISTRATION_ACTION_INVALID';
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_claims(
  p_session_token text,p_limit integer DEFAULT 300
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; rows_json jsonb;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.requested_at DESC),'[]'::jsonb) INTO rows_json
  FROM (
    SELECT c.id AS claim_id,c.partner_org_id,o.name AS partner_name,c.amount_rp,
      c.payout_method,c.payout_destination,c.status,c.requested_at,c.reviewed_at,
      c.paid_at,c.payout_reference,c.admin_note
    FROM androiddb_v0.partner_claim_requests c
    JOIN public.organizations o ON o.id=c.partner_org_id
    JOIN androiddb_v0.partner_profiles p ON p.partner_org_id=c.partner_org_id
    WHERE p.owner_org_id=a.org_id
    ORDER BY c.requested_at DESC LIMIT least(greatest(coalesce(p_limit,300),1),1000)
  ) x;
  RETURN jsonb_build_object('ok',true,'claims',rows_json);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_claim_action(
  p_session_token text,p_claim_id uuid,p_action text,p_note text DEFAULT NULL,
  p_payout_reference text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; c androiddb_v0.partner_claim_requests%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO c FROM androiddb_v0.partner_claim_requests
  WHERE id=p_claim_id AND partner_org_id IN (
    SELECT p.partner_org_id FROM androiddb_v0.partner_profiles p WHERE p.owner_org_id=a.org_id
  ) FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'PARTNER_CLAIM_NOT_FOUND'; END IF;
  IF p_action='approve' AND c.status='pending' THEN
    UPDATE androiddb_v0.partner_claim_requests SET status='approved',
      reviewed_by=a.auth_user_id,reviewed_at=clock_timestamp(),admin_note=left(coalesce(p_note,''),500)
    WHERE id=c.id;
  ELSIF p_action='reject' AND c.status='pending' THEN
    IF length(trim(coalesce(p_note,'')))<3 THEN RAISE EXCEPTION 'PARTNER_REJECTION_NOTE_REQUIRED'; END IF;
    UPDATE androiddb_v0.partner_claim_requests SET status='rejected',
      reviewed_by=a.auth_user_id,reviewed_at=clock_timestamp(),admin_note=left(trim(p_note),500)
    WHERE id=c.id;
  ELSIF p_action='paid' AND c.status='approved' THEN
    IF length(trim(coalesce(p_payout_reference,'')))<3 THEN RAISE EXCEPTION 'PARTNER_PAYOUT_REFERENCE_REQUIRED'; END IF;
    UPDATE androiddb_v0.partner_claim_requests SET status='paid',paid_at=clock_timestamp(),
      payout_reference=left(trim(p_payout_reference),120),
      admin_note=coalesce(nullif(left(trim(coalesce(p_note,'')),500),''),admin_note)
    WHERE id=c.id;
  ELSE
    RAISE EXCEPTION 'PARTNER_CLAIM_ACTION_INVALID';
  END IF;
  INSERT INTO androiddb_v0.partner_audit_events(partner_org_id,actor_type,actor_id,action,target_type,target_id,payload)
  VALUES(c.partner_org_id,'admin',a.auth_user_id,'claim_'||p_action,'partner_claim',c.id::text,
    jsonb_build_object('amount_rp',c.amount_rp,'note',left(coalesce(p_note,''),500),
      'payout_reference',left(coalesce(p_payout_reference,''),120)));
  RETURN jsonb_build_object('ok',true,'claim_id',c.id,'status',
    CASE WHEN p_action='approve' THEN 'approved' WHEN p_action='reject' THEN 'rejected' ELSE 'paid' END);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_reporting_summary(
  p_session_token text,p_from timestamptz,p_to timestamptz
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  v_from timestamptz:=coalesce(p_from,date_trunc('month',clock_timestamp()));
  v_to timestamptz:=coalesce(p_to,clock_timestamp());
  v_partners bigint:=0; v_clients bigint:=0; v_pending_clients bigint:=0;
  v_topups bigint:=0; v_commissions bigint:=0; v_pending_commissions bigint:=0;
  v_available_commissions bigint:=0; v_claim_pending bigint:=0; v_claim_paid bigint:=0;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF v_to<v_from THEN RAISE EXCEPTION 'REPORT_DATE_RANGE_INVALID'; END IF;
  SELECT count(*) INTO v_partners FROM androiddb_v0.partner_profiles WHERE owner_org_id=a.org_id AND status='active';
  SELECT count(*) FILTER(WHERE status='approved'),count(*) FILTER(WHERE status='pending')
    INTO v_clients,v_pending_clients
  FROM androiddb_v0.partner_registration_requests
  WHERE owner_org_id=a.org_id AND created_at>=v_from AND created_at<v_to+interval '1 microsecond';
  SELECT coalesce(sum(o.amount_rupiah),0) INTO v_topups
  FROM androiddb_v0.partner_member_attributions m
  JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
  WHERE m.owner_org_id=a.org_id AND o.payment_method='qris_static' AND o.status='approved'
    AND o.approved_at>=v_from AND o.approved_at<v_to+interval '1 microsecond';
  SELECT coalesce(sum(c.commission_amount_rp) FILTER(WHERE c.status<>'reversed'),0),
         coalesce(sum(c.commission_amount_rp) FILTER(WHERE c.status='pending'),0),
         coalesce(sum(c.commission_amount_rp) FILTER(WHERE c.status='available'),0)
    INTO v_commissions,v_pending_commissions,v_available_commissions
  FROM androiddb_v0.partner_commission_ledger c
  JOIN androiddb_v0.partner_profiles p ON p.partner_org_id=c.partner_org_id
  WHERE p.owner_org_id=a.org_id AND c.reversal_of IS NULL
    AND c.created_at>=v_from AND c.created_at<v_to+interval '1 microsecond';
  SELECT coalesce(sum(c.amount_rp) FILTER(WHERE c.status IN ('pending','approved')),0),
         coalesce(sum(c.amount_rp) FILTER(WHERE c.status='paid'),0)
    INTO v_claim_pending,v_claim_paid
  FROM androiddb_v0.partner_claim_requests c
  JOIN androiddb_v0.partner_profiles p ON p.partner_org_id=c.partner_org_id
  WHERE p.owner_org_id=a.org_id AND c.requested_at>=v_from AND c.requested_at<v_to+interval '1 microsecond';
  RETURN jsonb_build_object('ok',true,'period_from',v_from,'period_to',v_to,'timezone','Asia/Jakarta',
    'partner_count',v_partners,'partner_clients_approved',v_clients,
    'partner_clients_pending',v_pending_clients,'partner_topup_volume_rp',v_topups,
    'partner_commission_total_rp',v_commissions,'partner_commission_pending_rp',v_pending_commissions,
    'partner_commission_available_rp',v_available_commissions,
    'partner_claim_pending_rp',v_claim_pending,'partner_claim_paid_rp',v_claim_paid);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_reporting_rows(
  p_session_token text,p_sheet text,p_from timestamptz,p_to timestamptz,
  p_limit integer DEFAULT 500,p_offset integer DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  v_from timestamptz:=coalesce(p_from,date_trunc('month',clock_timestamp()));
  v_to timestamptz:=coalesce(p_to,clock_timestamp());
  rows_json jsonb:='[]'::jsonb;
  lim integer:=least(greatest(coalesce(p_limit,500),1),500);
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF v_to<v_from THEN RAISE EXCEPTION 'REPORT_DATE_RANGE_INVALID'; END IF;
  IF p_sheet='partners' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.partner_name),'[]'::jsonb) INTO rows_json
    FROM (
      SELECT p.partner_org_id,o.name AS partner_name,p.referral_code,p.status,p.minimum_claim_rp,
        p.created_at,
        (SELECT count(*) FROM androiddb_v0.partner_member_attributions m WHERE m.partner_org_id=p.partner_org_id) AS client_count,
        (SELECT count(*) FROM androiddb_v0.partner_registration_requests pr
          WHERE pr.partner_org_id=p.partner_org_id AND pr.status='pending') AS pending_client_count
      FROM androiddb_v0.partner_profiles p JOIN public.organizations o ON o.id=p.partner_org_id
      WHERE p.owner_org_id=a.org_id AND p.created_at>=v_from AND p.created_at<v_to+interval '1 microsecond'
      ORDER BY o.name LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='partner_clients' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO rows_json
    FROM (
      SELECT pr.id AS request_id,o.name AS partner_name,pr.referral_code_snapshot,
        pr.client_code,pr.client_name,pr.phone_e164,pr.status,pr.created_at,
        pr.reviewed_at,pr.review_note,pr.rental_account_id
      FROM androiddb_v0.partner_registration_requests pr
      JOIN androiddb_v0.partner_profiles p ON p.partner_org_id=pr.partner_org_id
      JOIN public.organizations o ON o.id=pr.partner_org_id
      WHERE pr.owner_org_id=a.org_id AND pr.created_at>=v_from AND pr.created_at<v_to+interval '1 microsecond'
      ORDER BY pr.created_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='partner_commissions' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO rows_json
    FROM (
      SELECT c.id,c.source_order_id,o.name AS partner_name,r.code AS client_code,
        c.topup_no,c.base_amount_rp,c.rate_percent,c.commission_amount_rp,
        c.status,c.available_at,c.created_at
      FROM androiddb_v0.partner_commission_ledger c
      JOIN androiddb_v0.partner_profiles p ON p.partner_org_id=c.partner_org_id
      JOIN public.organizations o ON o.id=c.partner_org_id
      JOIN androiddb_v0.rental_accounts r ON r.id=c.rental_account_id
      WHERE p.owner_org_id=a.org_id AND c.created_at>=v_from AND c.created_at<v_to+interval '1 microsecond'
      ORDER BY c.created_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSIF p_sheet='partner_claims' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.requested_at DESC),'[]'::jsonb) INTO rows_json
    FROM (
      SELECT c.id,c.partner_org_id,o.name AS partner_name,c.amount_rp,c.payout_method,
        c.payout_destination,c.status,c.requested_at,c.reviewed_at,c.paid_at,
        c.payout_reference,c.admin_note
      FROM androiddb_v0.partner_claim_requests c
      JOIN androiddb_v0.partner_profiles p ON p.partner_org_id=c.partner_org_id
      JOIN public.organizations o ON o.id=c.partner_org_id
      WHERE p.owner_org_id=a.org_id AND c.requested_at>=v_from AND c.requested_at<v_to+interval '1 microsecond'
      ORDER BY c.requested_at DESC LIMIT lim OFFSET greatest(coalesce(p_offset,0),0)
    ) x;
  ELSE
    RAISE EXCEPTION 'PARTNER_REPORT_SHEET_NOT_SUPPORTED';
  END IF;
  RETURN jsonb_build_object('ok',true,'sheet',p_sheet,'period_from',v_from,'period_to',v_to,
    'timezone','Asia/Jakarta','limit',lim,'rows',rows_json,'row_count',jsonb_array_length(rows_json));
END;
$function$;

-- Commission is posted only for approved QRIS top-ups, once per order,
-- and only for each client's first five approved QRIS top-ups.
CREATE OR REPLACE FUNCTION private.androiddb_v0_partner_commission_on_topup()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  attribution androiddb_v0.partner_member_attributions%ROWTYPE;
  v_topup_no integer;
  v_commission bigint;
BEGIN
  IF NEW.status<>'approved' OR OLD.status='approved' OR NEW.payment_method<>'qris_static' THEN
    RETURN NEW;
  END IF;
  SELECT * INTO attribution FROM androiddb_v0.partner_member_attributions
  WHERE rental_account_id=NEW.rental_account_id;
  IF NOT FOUND THEN RETURN NEW; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.rental_account_id::text,0));
  SELECT count(*) INTO v_topup_no
  FROM androiddb_v0.coin_topup_orders
  WHERE rental_account_id=NEW.rental_account_id
    AND payment_method='qris_static' AND status='approved';
  IF v_topup_no<1 OR v_topup_no>5 THEN RETURN NEW; END IF;

  v_commission:=round(NEW.amount_rupiah::numeric*0.10)::bigint;
  INSERT INTO androiddb_v0.partner_commission_ledger(
    partner_org_id,rental_account_id,source_order_id,topup_no,
    base_amount_rp,rate_percent,commission_amount_rp,status,available_at
  ) VALUES (
    attribution.partner_org_id,NEW.rental_account_id,NEW.id,v_topup_no,
    NEW.amount_rupiah,10,v_commission,'pending',clock_timestamp()+interval '24 hours'
  ) ON CONFLICT(source_order_id) DO NOTHING;

  INSERT INTO androiddb_v0.partner_audit_events(
    partner_org_id,actor_type,action,target_type,target_id,payload
  ) VALUES (
    attribution.partner_org_id,'system','commission_created','coin_topup_order',NEW.id::text,
    jsonb_build_object('topup_no',v_topup_no,'rate_percent',10,'commission_rp',v_commission)
  );
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS androiddb_v0_partner_commission_after_topup ON androiddb_v0.coin_topup_orders;
CREATE TRIGGER androiddb_v0_partner_commission_after_topup
AFTER UPDATE OF status ON androiddb_v0.coin_topup_orders
FOR EACH ROW EXECUTE FUNCTION private.androiddb_v0_partner_commission_on_topup();

DO $grants$
DECLARE fn record;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='api' AND p.proname IN (
      'androiddb_v0_admin_partner_create','androiddb_v0_admin_partner_account',
      'androiddb_v0_admin_partner_update','androiddb_v0_admin_partner_profiles',
      'androiddb_v0_admin_partner_registrations','androiddb_v0_admin_partner_registration_review',
      'androiddb_v0_admin_partner_claims','androiddb_v0_admin_partner_claim_action',
      'androiddb_v0_admin_partner_reporting_summary','androiddb_v0_admin_partner_reporting_rows',
      'androiddb_v0_partner_register_client','androiddb_v0_partner_registrations',
      'androiddb_v0_partner_members','androiddb_v0_partner_context',
      'androiddb_v0_partner_claim_create','androiddb_v0_partner_history'
    )
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',fn.signature);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO stardesk_v0_runtime',fn.signature);
  END LOOP;
END;
$grants$;

REVOKE ALL ON FUNCTION private.androiddb_v0_require_partner(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.androiddb_v0_partner_commission_on_topup() FROM PUBLIC;

UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_041_partner_admin_reporting_recovery',
    source_ref='PARTNER_ADMIN_REPORTING_041_RECOVERY'
WHERE singleton AND schema_version='androiddb_v0_040_remote_coin_session_safety';

DO $postflight$
BEGIN
  IF (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton)
       <>'androiddb_v0_041_partner_admin_reporting_recovery' THEN
    RAISE EXCEPTION 'STAR_DESK_041_SCHEMA_MARKER_FAILED';
  END IF;
  IF to_regclass('androiddb_v0.partner_profiles') IS NULL
     OR to_regclass('androiddb_v0.partner_registration_requests') IS NULL
     OR to_regclass('androiddb_v0.partner_member_attributions') IS NULL
     OR to_regclass('androiddb_v0.partner_commission_ledger') IS NULL
     OR to_regclass('androiddb_v0.partner_claim_requests') IS NULL
     OR to_regprocedure('api.androiddb_v0_partner_context(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_partner_registration_review(text,uuid,text,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'STAR_DESK_041_PARTNER_RPC_MISSING';
  END IF;
  IF NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_partner_context(text)','EXECUTE')
     OR has_table_privilege('stardesk_v0_runtime','androiddb_v0.partner_registration_requests','SELECT')
     OR has_table_privilege('stardesk_v0_login','androiddb_v0.partner_commission_ledger','SELECT') THEN
    RAISE EXCEPTION 'STAR_DESK_041_PARTNER_PRIVILEGE_CHECK_FAILED';
  END IF;
  IF (SELECT coin_scale FROM androiddb_v0.coin_unit_config WHERE singleton)<>1
     OR (SELECT coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton)<>10 THEN
    RAISE EXCEPTION 'STAR_DESK_041_NATIVE_COIN_BASELINE_CHANGED';
  END IF;
END;
$postflight$;

COMMIT;
