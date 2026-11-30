-- E2E Partner fixture. The smoke starts from the 036/037 verified baseline and tests 038.
\set ON_ERROR_STOP on
\i tests/reseller-admin-reporting-037-postgres-smoke.sql
\echo 'Apply Partner 038'
\i backend/android-db/migrations/038_partner_admin_reporting.sql

ALTER TABLE public.billing_control_accounts
  ADD COLUMN IF NOT EXISTS password_hash text,
  ADD COLUMN IF NOT EXISTS must_change_password boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS failed_attempts integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS locked_until timestamptz,
  ADD COLUMN IF NOT EXISTS last_login_at timestamptz,
  ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT clock_timestamp();
CREATE TABLE IF NOT EXISTS public.billing_control_sessions(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  billing_account_id uuid NOT NULL REFERENCES public.billing_control_accounts(id) ON DELETE CASCADE,
  token_hash text NOT NULL, expires_at timestamptz NOT NULL,
  refresh_token_hash text, refresh_expires_at timestamptz,
  last_seen_at timestamptz NOT NULL DEFAULT clock_timestamp(), revoked_at timestamptz
);
CREATE TABLE IF NOT EXISTS public.org_members(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  auth_user_id uuid NOT NULL,
  role text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

DO $partner_e2e$
DECLARE
  a public.admin_accounts%ROWTYPE;
  admin_token text;
  partner_org uuid;
  partner_token text:='fixture-partner';
  req_id uuid;
  rental_id uuid;
  order_id uuid;
  result jsonb;
  cnt integer;
  total bigint;
  i integer;
  claim_id uuid;
BEGIN
  SELECT * INTO a FROM public.admin_accounts ORDER BY id LIMIT 1;
  IF NOT FOUND OR a.org_id IS NULL THEN RAISE EXCEPTION 'PARTNER_TEST_ADMIN_MISSING'; END IF;
  admin_token:=a.id::text;

  result:=api.androiddb_v0_admin_partner_create(admin_token,'Fixture Partner','fixture-partner');
  IF result->>'ok'<>'true' THEN RAISE EXCEPTION 'PARTNER_CREATE_FAILED:%',result; END IF;
  partner_org:=(result->>'partner_org_id')::uuid;
  IF (result->>'minimum_claim_rp')::bigint<>50000 THEN
    RAISE EXCEPTION 'PARTNER_DEFAULT_MINIMUM_CLAIM_FAILED:%',result;
  END IF;
  PERFORM api.androiddb_v0_admin_partner_update(admin_token,partner_org,'active',0);

  result:=api.androiddb_v0_admin_partner_account(
    admin_token,'create',partner_token,repeat('x',16),'active',partner_org,'Fixture Partner',NULL
  );
  IF result->>'role'<>'PARTNER_ADMIN' THEN RAISE EXCEPTION 'PARTNER_ACCOUNT_FAILED:%',result; END IF;

  result:=api.androiddb_v0_partner_register_client(
    partner_token,'PARTNER-CLIENT-01','Fixture Client','081234567890'
  );
  req_id:=(result->>'request_id')::uuid;
  IF result->>'status'<>'pending' OR EXISTS(
    SELECT 1 FROM androiddb_v0.rental_accounts WHERE code='PARTNER-CLIENT-01'
  ) THEN RAISE EXCEPTION 'PARTNER_REGISTRATION_PREAPPROVAL_FAILED:%',result; END IF;

  result:=api.androiddb_v0_admin_partner_registration_review(admin_token,req_id,'approve','Verified');
  rental_id:=(result->>'rental_account_id')::uuid;
  IF rental_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM androiddb_v0.partner_member_attributions
    WHERE rental_account_id=rental_id AND partner_org_id=partner_org
  ) THEN RAISE EXCEPTION 'PARTNER_ATTRIBUTION_FAILED:%',result; END IF;

  -- Partner sees masked personal identifiers; Admin reporting retains full verification data.
  result:=api.androiddb_v0_partner_registrations(partner_token,100);
  IF result->'registrations'->0->>'client_code'='PARTNER-CLIENT-01'
     OR result->'registrations'->0->>'client_name'='Fixture Client'
     OR result->'registrations'->0->>'phone_e164'=' +6281234567890' THEN
    RAISE EXCEPTION 'PARTNER_REGISTRATION_PRIVACY_MASK_FAILED:%',result;
  END IF;
  result:=api.androiddb_v0_partner_members(partner_token,100);
  IF result->'members'->0->>'client_code'='PARTNER-CLIENT-01'
     OR result->'members'->0->>'client_name'='Fixture Client'
     OR result->'members'->0->>'phone_e164'='+6281234567890' THEN
    RAISE EXCEPTION 'PARTNER_MEMBER_PRIVACY_MASK_FAILED:%',result;
  END IF;

  FOR i IN 1..6 LOOP
    INSERT INTO androiddb_v0.coin_topup_orders(
      rental_account_id,amount_rupiah,coin_amount,expiry_days,payment_method,status,idempotency_key,expires_at
    ) VALUES(rental_id,5000,500,7,'qris_static','pending',
      'partner-e2e-'||i,clock_timestamp()+interval '1 day') RETURNING id INTO order_id;
    PERFORM api.androiddb_v0_admin_approve_topup(admin_token,order_id);
    IF i<=5 AND NOT EXISTS(
      SELECT 1 FROM androiddb_v0.partner_commission_ledger
      WHERE source_order_id=order_id AND topup_no=i AND rate_percent=10 AND commission_amount_rp=500
    ) THEN RAISE EXCEPTION 'PARTNER_FIRST_FIVE_COMMISSION_FAILED:%',i; END IF;
    IF i=6 AND EXISTS(SELECT 1 FROM androiddb_v0.partner_commission_ledger WHERE source_order_id=order_id) THEN
      RAISE EXCEPTION 'PARTNER_SIXTH_TOPUP_MUST_NOT_EARN';
    END IF;
  END LOOP;

  SELECT count(*),coalesce(sum(commission_amount_rp),0) INTO cnt,total
  FROM androiddb_v0.partner_commission_ledger WHERE partner_org_id=partner_org;
  IF cnt<>5 OR total<>2500 THEN RAISE EXCEPTION 'PARTNER_COMMISSION_TOTAL_FAILED:%:%',cnt,total; END IF;

  UPDATE androiddb_v0.partner_commission_ledger SET available_at=clock_timestamp()-interval '1 minute'
  WHERE partner_org_id=partner_org;
  result:=api.androiddb_v0_partner_context(partner_token);
  IF (result->>'commission_available_rp')::bigint<>2500
     OR (result->>'topup_volume_rp')::bigint<>30000 THEN
    RAISE EXCEPTION 'PARTNER_CONTEXT_FAILED:%',result;
  END IF;

  result:=api.androiddb_v0_partner_history(partner_token,100);
  IF result->'registrations'->0->>'client_code'='PARTNER-CLIENT-01'
     OR result->'commissions'->0->>'client_code'='PARTNER-CLIENT-01' THEN
    RAISE EXCEPTION 'PARTNER_HISTORY_PRIVACY_MASK_FAILED:%',result;
  END IF;

  result:=api.androiddb_v0_partner_claim_create(partner_token,2500,'bank','fixture');
  claim_id:=(result->>'claim_id')::uuid;
  result:=api.androiddb_v0_admin_partner_claim_action(admin_token,claim_id,'approve','Verified',NULL);
  IF result->>'status'<>'approved' THEN RAISE EXCEPTION 'PARTNER_CLAIM_APPROVAL_FAILED:%',result; END IF;
  result:=api.androiddb_v0_admin_partner_claim_action(admin_token,claim_id,'paid','Paid','fixture-transfer');
  IF result->>'status'<>'paid' THEN RAISE EXCEPTION 'PARTNER_CLAIM_PAYOUT_FAILED:%',result; END IF;

  result:=api.androiddb_v0_admin_partner_reporting_summary(
    admin_token,clock_timestamp()-interval '1 day',clock_timestamp()+interval '1 day'
  );
  IF (result->>'partner_count')::integer<>1
     OR (result->>'partner_commission_total_rp')::bigint<>2500
     OR (result->>'partner_claim_paid_rp')::bigint<>2500 THEN
    RAISE EXCEPTION 'PARTNER_REPORT_SUMMARY_FAILED:%',result;
  END IF;
  FOR result IN
    SELECT api.androiddb_v0_admin_partner_reporting_rows(
      admin_token,s,clock_timestamp()-interval '1 day',clock_timestamp()+interval '1 day',500,0
    ) FROM unnest(ARRAY['partners','partner_clients','partner_commissions','partner_claims']) s
  LOOP
    IF result->>'ok'<>'true' OR jsonb_array_length(result->'rows')<1 THEN
      RAISE EXCEPTION 'PARTNER_REPORT_SHEET_FAILED:%',result;
    END IF;
  END LOOP;
  RAISE NOTICE 'PASS: Partner role, registration, Admin approval, QRIS first-five commission only, 24h hold, claim payout and Partner reports.';
END;
$partner_e2e$;
\echo 'PASS: StarDesk Partner 038 PostgreSQL smoke.'
