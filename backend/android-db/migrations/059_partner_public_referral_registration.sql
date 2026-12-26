-- StarDesk Custom additive Partner public referral registration.
-- Reuses the existing Partner profiles, registration requests and attribution flow.
-- No tables, columns, indexes, Coin data, or referral commission rules are changed.
BEGIN;

DO $preflight$
DECLARE
  v_scale integer;
  v_price integer;
BEGIN
  IF to_regclass('androiddb_v0.partner_profiles') IS NULL
     OR to_regclass('androiddb_v0.partner_registration_requests') IS NULL
     OR to_regclass('androiddb_v0.partner_member_attributions') IS NULL
     OR to_regclass('androiddb_v0.partner_audit_events') IS NULL
     OR to_regclass('androiddb_v0.rental_accounts') IS NULL
     OR to_regprocedure('api.androiddb_v0_partner_register_client(text,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'PARTNER_PUBLIC_REGISTRATION_REQUIRES_PARTNER_041';
  END IF;

  SELECT coin_scale,coin_price_rupiah INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF v_scale IS DISTINCT FROM 1 OR v_price IS DISTINCT FROM 10 THEN
    RAISE EXCEPTION 'PARTNER_PUBLIC_REGISTRATION_COIN_BASELINE_MISMATCH';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='stardesk_v0_runtime') THEN
    RAISE EXCEPTION 'PARTNER_PUBLIC_REGISTRATION_RUNTIME_ROLE_MISSING';
  END IF;
END;
$preflight$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_partner_public_register_client(
  p_referral_code text,
  p_client_code text,
  p_client_name text,
  p_phone_number text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','pg_catalog'
AS $function$
DECLARE
  p androiddb_v0.partner_profiles%ROWTYPE;
  v_referral text:=upper(trim(coalesce(p_referral_code,'')));
  v_code text:=upper(trim(coalesce(p_client_code,'')));
  v_name text:=trim(coalesce(p_client_name,''));
  v_phone text:=regexp_replace(coalesce(p_phone_number,''),'[^0-9+]','','g');
  v_partner_name text;
  v_created_by uuid;
  v_request_id uuid;
BEGIN
  IF v_referral !~ '^[A-Z0-9_-]{6,24}$' THEN
    RAISE EXCEPTION 'PARTNER_REFERRAL_CODE_INVALID';
  END IF;
  IF v_code !~ '^[A-Z0-9_-]{3,40}$' THEN
    RAISE EXCEPTION 'PARTNER_CLIENT_CODE_INVALID';
  END IF;
  IF length(v_name) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'PARTNER_CLIENT_NAME_INVALID';
  END IF;

  IF v_phone ~ '^08[0-9]{8,12}$' THEN
    v_phone:='+62'||substr(v_phone,2);
  ELSIF v_phone ~ '^628[0-9]{8,12}$' THEN
    v_phone:='+'||v_phone;
  END IF;
  IF v_phone !~ '^\+628[0-9]{8,12}$' THEN
    RAISE EXCEPTION 'PARTNER_PHONE_INVALID';
  END IF;

  SELECT pp.*
    INTO p
  FROM androiddb_v0.partner_profiles pp
  JOIN public.organizations po
    ON po.id=pp.partner_org_id
   AND po.kind='reseller'
   AND po.status='active'
   AND po.parent_org_id=pp.owner_org_id
  JOIN public.organizations owner
    ON owner.id=pp.owner_org_id
   AND owner.status='active'
  WHERE pp.referral_code=v_referral
    AND pp.status='active'
  FOR SHARE OF pp;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'PARTNER_REFERRAL_CODE_INVALID';
  END IF;

  SELECT name INTO v_partner_name
  FROM public.organizations
  WHERE id=p.partner_org_id;

  -- The existing registration table requires a Partner billing account as its
  -- creator. Select an active account belonging to the Partner identified by
  -- the submitted referral; no customer can choose the partner_org_id directly.
  SELECT bca.id INTO v_created_by
  FROM public.billing_control_accounts bca
  WHERE bca.org_id=p.partner_org_id
    AND bca.role='PARTNER_ADMIN'
    AND bca.status='active'
  ORDER BY bca.id
  LIMIT 1;

  IF v_created_by IS NULL THEN
    RAISE EXCEPTION 'PARTNER_REFERRAL_OWNER_NOT_READY';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_code,0));

  IF EXISTS (
    SELECT 1 FROM androiddb_v0.rental_accounts r
    WHERE upper(trim(r.code))=v_code
  ) THEN
    RAISE EXCEPTION 'PARTNER_CLIENT_ALREADY_EXISTS';
  END IF;

  IF EXISTS (
    SELECT 1 FROM androiddb_v0.partner_registration_requests pr
    WHERE upper(trim(pr.client_code))=v_code
      AND pr.status IN ('pending','approved')
  ) THEN
    RAISE EXCEPTION 'PARTNER_CLIENT_REGISTRATION_EXISTS';
  END IF;

  INSERT INTO androiddb_v0.partner_registration_requests(
    partner_org_id,owner_org_id,referral_code_snapshot,
    client_code,client_name,phone_e164,created_by_billing_account_id
  ) VALUES(
    p.partner_org_id,p.owner_org_id,p.referral_code,
    v_code,v_name,v_phone,v_created_by
  )
  RETURNING id INTO v_request_id;

  INSERT INTO androiddb_v0.partner_audit_events(
    partner_org_id,actor_type,actor_id,action,target_type,target_id,payload
  ) VALUES(
    p.partner_org_id,'system',NULL,'public_client_registration_submitted',
    'registration',v_request_id::text,
    jsonb_build_object('client_code',v_code,'referral_code',p.referral_code)
  );

  RETURN jsonb_build_object(
    'ok',true,
    'request_id',v_request_id,
    'client_code',v_code,
    'partner_name',v_partner_name,
    'referral_code',p.referral_code,
    'status','pending',
    'message','Pendaftaran diterima dan menunggu verifikasi Admin.'
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_partner_public_register_client(text,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_partner_public_register_client(text,text,text,text) TO stardesk_v0_runtime;
COMMENT ON FUNCTION api.androiddb_v0_partner_public_register_client(text,text,text,text)
  IS 'STAR_DESK_PARTNER_PUBLIC_REFERRAL_REGISTRATION_059';

DO $postflight$
BEGIN
  IF to_regprocedure('api.androiddb_v0_partner_public_register_client(text,text,text,text)') IS NULL
     OR obj_description(to_regprocedure('api.androiddb_v0_partner_public_register_client(text,text,text,text)')::oid,'pg_proc')
          IS DISTINCT FROM 'STAR_DESK_PARTNER_PUBLIC_REFERRAL_REGISTRATION_059'
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_partner_public_register_client(text,text,text,text)',
       'EXECUTE'
     )
     OR has_table_privilege('stardesk_v0_runtime','androiddb_v0.partner_registration_requests','SELECT')
     OR has_table_privilege('stardesk_v0_runtime','androiddb_v0.partner_registration_requests','INSERT') THEN
    RAISE EXCEPTION 'PARTNER_PUBLIC_REGISTRATION_POSTFLIGHT_FAILED';
  END IF;
END;
$postflight$;

COMMIT;
