-- StarDesk Custom DB062: per-Partner commission rate + Partner transaction privacy.
-- Additive/function-only. Existing ledger rows and commission snapshots are never recalculated.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

DO $partner_commission_privacy_062$
DECLARE
  v_profiles oid;
  v_context oid;
  v_members oid;
  v_history oid;
  v_trigger oid;
  v_admin_profiles oid;
  v_reporting oid;
  v_profiles_def text;
  v_context_def text;
  v_members_def text;
  v_history_def text;
  v_trigger_def text;
  v_admin_profiles_def text;
  v_reporting_def text;
  v_old text;
  v_new text;
  v_count integer;
  c record;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM private.stardesk_custom_install_meta
    WHERE singleton IS TRUE
      AND schema_version='androiddb_v0_048_agent_pulse_request_batch'
      AND source_ref='WOL_MULTI_PC_056'
      AND runtime_role='stardesk_v0_runtime'
      AND api_login_role='stardesk_v0_login'
  ) THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_UNSUPPORTED_BASELINE';
  END IF;

  v_profiles:=to_regclass('androiddb_v0.partner_profiles');
  IF v_profiles IS NULL
     OR to_regclass('androiddb_v0.partner_commission_ledger') IS NULL
     OR to_regclass('androiddb_v0.partner_audit_events') IS NULL
     OR to_regclass('androiddb_v0.partner_member_attributions') IS NULL
     OR to_regclass('androiddb_v0.coin_topup_orders') IS NULL THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_REQUIRED_TABLE_MISSING';
  END IF;

  v_context:=to_regprocedure('api.androiddb_v0_partner_context(text)');
  v_members:=to_regprocedure('api.androiddb_v0_partner_members(text,integer)');
  v_history:=to_regprocedure('api.androiddb_v0_partner_history(text,integer)');
  v_trigger:=to_regprocedure('private.androiddb_v0_partner_commission_on_topup()');
  v_admin_profiles:=to_regprocedure('api.androiddb_v0_admin_partner_profiles(text)');
  v_reporting:=to_regprocedure('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)');
  IF v_context IS NULL OR v_members IS NULL OR v_history IS NULL
     OR v_trigger IS NULL OR v_admin_profiles IS NULL OR v_reporting IS NULL
     OR to_regprocedure('private.androiddb_v0_require_admin(text)') IS NULL
     OR to_regprocedure('private.androiddb_v0_require_partner(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamp with time zone,timestamp with time zone,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_REQUIRED_FUNCTION_MISSING';
  END IF;

  -- Add the rate on each Partner profile. Existing Partners keep the current 10%.
  ALTER TABLE androiddb_v0.partner_profiles
    ADD COLUMN IF NOT EXISTS commission_rate_percent numeric(5,2) NOT NULL DEFAULT 10;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='androiddb_v0.partner_profiles'::regclass
      AND conname='partner_profiles_commission_rate_percent_062_ck'
  ) THEN
    ALTER TABLE androiddb_v0.partner_profiles
      ADD CONSTRAINT partner_profiles_commission_rate_percent_062_ck
      CHECK (commission_rate_percent >= 0 AND commission_rate_percent <= 100);
  END IF;

  -- Remove only the legacy fixed-10% CHECK on the commission snapshot column.
  -- Do not alter/recalculate a single historical commission ledger row.
  FOR c IN
    SELECT conname,regexp_replace(lower(pg_get_constraintdef(oid)),'[[:space:]]','','g') AS normalized
    FROM pg_constraint
    WHERE conrelid='androiddb_v0.partner_commission_ledger'::regclass
      AND contype='c'
  LOOP
    IF c.normalized IN ('check((rate_percent=10))','check(rate_percent=10)') THEN
      EXECUTE format('ALTER TABLE androiddb_v0.partner_commission_ledger DROP CONSTRAINT %I',c.conname);
    END IF;
  END LOOP;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='androiddb_v0.partner_commission_ledger'::regclass
      AND conname='partner_commission_ledger_rate_percent_062_ck'
  ) THEN
    ALTER TABLE androiddb_v0.partner_commission_ledger
      ADD CONSTRAINT partner_commission_ledger_rate_percent_062_ck
      CHECK (rate_percent >= 0 AND rate_percent <= 100);
  END IF;

  -- Admin-only RPC to set a Partner's future commission rate.
  CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_partner_set_commission_rate(
    p_session_token text,
    p_partner_org_id uuid,
    p_rate_percent numeric
  ) RETURNS jsonb
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'androiddb_v0','public','private','pg_catalog'
  AS $function$
  DECLARE
    a public.admin_accounts%ROWTYPE;
    p androiddb_v0.partner_profiles%ROWTYPE;
    v_old_rate numeric(5,2);
    v_new_rate numeric(5,2);
  BEGIN
    a:=private.androiddb_v0_require_admin(p_session_token);
    IF p_partner_org_id IS NULL
       OR p_rate_percent IS NULL
       OR p_rate_percent<0 OR p_rate_percent>100
       OR round(p_rate_percent,2)<>p_rate_percent THEN
      RAISE EXCEPTION 'PARTNER_COMMISSION_RATE_INVALID (allowed 0.00-100.00, max 2 decimals)';
    END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended(p_partner_org_id::text,0));
    SELECT * INTO p
    FROM androiddb_v0.partner_profiles
    WHERE partner_org_id=p_partner_org_id AND owner_org_id=a.org_id
    FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'PARTNER_NOT_FOUND'; END IF;

    v_old_rate:=p.commission_rate_percent;
    v_new_rate:=p_rate_percent::numeric(5,2);
    UPDATE androiddb_v0.partner_profiles
      SET commission_rate_percent=v_new_rate,updated_at=clock_timestamp()
    WHERE partner_org_id=p_partner_org_id;

    INSERT INTO androiddb_v0.partner_audit_events(
      partner_org_id,actor_type,actor_id,action,target_type,target_id,payload
    ) VALUES(
      p_partner_org_id,'admin',a.auth_user_id,'partner_commission_rate_updated',
      'partner_profile',p_partner_org_id::text,
      jsonb_build_object(
        'old_rate_percent',v_old_rate,
        'new_rate_percent',v_new_rate,
        'effective_for_new_topups_only',true,
        'historical_ledger_unchanged',true
      )
    );

    RETURN jsonb_build_object(
      'ok',true,'partner_org_id',p_partner_org_id,
      'old_rate_percent',v_old_rate,'commission_rate_percent',v_new_rate,
      'effective_for_new_topups_only',true
    );
  END;
  $function$;

  REVOKE ALL ON FUNCTION api.androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric) FROM PUBLIC;
  GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric)
    TO stardesk_v0_runtime;

  -- Extend the Admin partner directory so the Admin UI can render the saved rate.
  v_admin_profiles_def:=pg_get_functiondef(v_admin_profiles);
  v_old:='p.referral_code,p.status,p.minimum_claim_rp,p.created_at,';
  v_new:='p.referral_code,p.status,p.minimum_claim_rp,p.commission_rate_percent,p.created_at,';
  IF position(v_new IN v_admin_profiles_def)=0 THEN
    IF position(v_old IN v_admin_profiles_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_ADMIN_PROFILE_ANCHOR_MISSING';
    END IF;
    v_admin_profiles_def:=replace(v_admin_profiles_def,v_old,v_new);
    EXECUTE v_admin_profiles_def;
  END IF;

  -- Partner API never exposes aggregate top-up turnover. Admin reporting is untouched.
  v_context_def:=pg_get_functiondef(v_context);
  v_old:=$old_partner_volume$
  SELECT count(DISTINCT m.rental_account_id),
         coalesce(sum(o.amount_rupiah),0)
    INTO v_paying,v_topup_volume
  FROM androiddb_v0.partner_member_attributions m
  JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
  WHERE m.partner_org_id=a.org_id AND o.payment_method='qris_static' AND o.status='approved';
$old_partner_volume$;
  v_new:=$new_partner_volume$
  SELECT count(DISTINCT m.rental_account_id)
    INTO v_paying
  FROM androiddb_v0.partner_member_attributions m
  JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
  WHERE m.partner_org_id=a.org_id AND o.payment_method='qris_static' AND o.status='approved';
$new_partner_volume$;
  -- Earlier installations may already contain DB053's ranked_partner_topups CTE.
  -- Keep its Partner-side first-five calculation but never return the aggregate.
  IF position('ranked_partner_topups' IN v_context_def)=0
     AND position(v_new IN v_context_def)=0 THEN
    IF position(v_old IN v_context_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_CONTEXT_VOLUME_ANCHOR_MISSING';
    END IF;
    v_context_def:=replace(v_context_def,v_old,v_new);
  END IF;
  v_old:=$old_volume_key$'clients_with_topup',v_paying,'topup_volume_rp',v_topup_volume,$old_volume_key$;
  v_new:=$new_volume_key$'clients_with_topup',v_paying,$new_volume_key$;
  IF position(v_new IN v_context_def)=0 THEN
    IF position(v_old IN v_context_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_CONTEXT_JSON_ANCHOR_MISSING';
    END IF;
    v_context_def:=replace(v_context_def,v_old,v_new);
  END IF;
  v_old:=$old_rate_key$'partner_status',p.status,'minimum_claim_rp',p.minimum_claim_rp,$old_rate_key$;
  v_new:=$new_rate_key$'partner_status',p.status,'minimum_claim_rp',p.minimum_claim_rp,
    'commission_rate_percent',p.commission_rate_percent,$new_rate_key$;
  IF position(v_new IN v_context_def)=0 THEN
    IF position(v_old IN v_context_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_CONTEXT_RATE_ANCHOR_MISSING';
    END IF;
    v_context_def:=replace(v_context_def,v_old,v_new);
  END IF;
  -- Final privacy assertion: remove the Partner-only aggregate key/value pair
  -- regardless of source formatting. This never touches the Admin reporting RPC.
  IF position('topup_volume_rp' IN v_context_def)>0 THEN
    v_context_def:=regexp_replace(
      v_context_def,
      $partner_turnover_key
  -- the Partner first-five display cap to the Owner/Admin aggregate as well.
  -- The five-transaction Partner commission rule remains enforced in the ledger.
  v_reporting_def:=pg_get_functiondef(v_reporting);
  v_old:=$old_admin_ranked_topups$
  WITH ranked_owner_partner_topups AS (
    SELECT o.id,o.amount_rupiah,o.approved_at,
      row_number() OVER (
        PARTITION BY o.rental_account_id
        ORDER BY o.approved_at ASC NULLS LAST,o.created_at ASC,o.id ASC
      ) AS topup_no
    FROM androiddb_v0.partner_member_attributions m
    JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
    WHERE m.owner_org_id=a.org_id
      AND o.payment_method='qris_static' AND o.status='approved'
  )
  SELECT coalesce(sum(amount_rupiah),0) INTO v_topups
  FROM ranked_owner_partner_topups
  WHERE topup_no<=5
    AND approved_at>=v_from AND approved_at<v_to+interval '1 microsecond';
$old_admin_ranked_topups$;
  v_new:=$new_admin_all_topups$
  SELECT coalesce(sum(o.amount_rupiah),0) INTO v_topups
  FROM androiddb_v0.partner_member_attributions m
  JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
  WHERE m.owner_org_id=a.org_id AND o.payment_method='qris_static' AND o.status='approved'
    AND o.approved_at>=v_from AND o.approved_at<v_to+interval '1 microsecond';
$new_admin_all_topups$;
  IF position('ranked_owner_partner_topups' IN v_reporting_def)>0 THEN
    IF position(v_old IN v_reporting_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_ADMIN_REPORT_ANCHOR_MISSING';
    END IF;
    v_reporting_def:=replace(v_reporting_def,v_old,v_new);
    EXECUTE v_reporting_def;
  END IF;

  -- Cap approved QRIS top-ups exposed per member at five. Match whitespace-insensitively
  -- because pg_get_functiondef may re-indent function source on different PostgreSQL builds.
  v_members_def:=pg_get_functiondef(v_members);
  v_new:=$new_member_count$(SELECT least(5,count(*)::integer) FROM androiddb_v0.coin_topup_orders o WHERE o.rental_account_id=r.id AND o.payment_method='qris_static' AND o.status='approved') AS approved_topup_count$new_member_count$;
  IF position(v_new IN v_members_def)=0 THEN
    v_members_def:=regexp_replace(
      v_members_def,
      $member_count_re$\(\s*SELECT count\(\*\)::integer FROM androiddb_v0\.coin_topup_orders o\s+WHERE o\.rental_account_id=r\.id AND o\.payment_method='qris_static' AND o\.status='approved'\)\s+AS approved_topup_count$member_count_re$,
      v_new,
      'g'
    );
  END IF;
  IF position(v_new IN v_members_def)=0 THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_MEMBER_COUNT_ANCHOR_MISSING: %',
      substring(v_members_def FROM greatest(position('approved_topup_count' IN v_members_def)-420,1) FOR 900);
  END IF;
  EXECUTE v_members_def;

  -- Commission history contains only the first five eligible top-ups per member.
  -- The ledger itself already enforces topup_no 1..5; retain that condition at the API boundary.
  v_history_def:=pg_get_functiondef(v_history);
  v_old:='WHERE c.partner_org_id=a.org_id';
  v_new:='WHERE c.partner_org_id=a.org_id AND c.topup_no BETWEEN 1 AND 5';
  IF position(v_new IN v_history_def)=0 THEN
    IF position(v_old IN v_history_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_HISTORY_ANCHOR_MISSING';
    END IF;
    v_history_def:=replace(v_history_def,v_old,v_new);
  END IF;
  EXECUTE v_history_def;

  -- Snapshot the Partner-specific configured rate at approval time.
  -- A rate change must never mutate an existing commission ledger entry.
  v_trigger_def:=pg_get_functiondef(v_trigger);
  IF position('PARTNER_COMMISSION_RATE_062' IN v_trigger_def)=0 THEN
    v_old:='  v_commission bigint;';
    v_new:='  v_commission bigint;'||E'\n'||'  v_rate numeric(5,2);';
    IF position(v_old IN v_trigger_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_TRIGGER_DECLARATION_ANCHOR_MISSING';
    END IF;
    v_trigger_def:=replace(v_trigger_def,v_old,v_new);

    v_old:='  v_commission:=round(NEW.amount_rupiah::numeric*0.10)::bigint;';
    v_new:=$commission_calculation$
  SELECT commission_rate_percent INTO v_rate
  FROM androiddb_v0.partner_profiles
  WHERE partner_org_id=attribution.partner_org_id
  FOR SHARE;
  IF NOT FOUND OR v_rate IS NULL OR v_rate<0 OR v_rate>100 THEN
    RAISE EXCEPTION 'PARTNER_COMMISSION_RATE_NOT_CONFIGURED';
  END IF;
  v_commission:=round(NEW.amount_rupiah::numeric*v_rate/100)::bigint;
$commission_calculation$;
    IF position(v_old IN v_trigger_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_TRIGGER_CALCULATION_ANCHOR_MISSING';
    END IF;
    v_trigger_def:=replace(v_trigger_def,v_old,v_new);

    v_old:='NEW.amount_rupiah,10,v_commission,';
    v_new:='NEW.amount_rupiah,v_rate,v_commission,';
    IF position(v_old IN v_trigger_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_TRIGGER_SNAPSHOT_ANCHOR_MISSING';
    END IF;
    v_trigger_def:=replace(v_trigger_def,v_old,v_new);

    v_old:=$old_audit_rate$'rate_percent',10,'commission_rp',v_commission$old_audit_rate$;
    v_new:=$new_audit_rate$'rate_percent',v_rate,'commission_rp',v_commission$new_audit_rate$;
    IF position(v_old IN v_trigger_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_TRIGGER_AUDIT_ANCHOR_MISSING';
    END IF;
    v_trigger_def:=replace(v_trigger_def,v_old,v_new);
  END IF;
  EXECUTE v_trigger_def;
  COMMENT ON FUNCTION private.androiddb_v0_partner_commission_on_topup()
    IS 'PARTNER_COMMISSION_RATE_062: partner commission rate is snapshotted at approval; only first five QRIS top-ups per member.';

  -- Postflight: prove API privacy, manual rate access, and historic snapshots remain in place.
  v_context_def:=pg_get_functiondef(v_context);
  v_members_def:=pg_get_functiondef(v_members);
  v_history_def:=pg_get_functiondef(v_history);
  v_trigger_def:=pg_get_functiondef(v_trigger);
  v_admin_profiles_def:=pg_get_functiondef(v_admin_profiles);
  v_reporting_def:=pg_get_functiondef(v_reporting);

  IF NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='androiddb_v0' AND table_name='partner_profiles'
         AND column_name='commission_rate_percent'
     )
     OR position('commission_rate_percent' IN v_admin_profiles_def)=0
     OR position('commission_rate_percent' IN v_context_def)=0
     OR position('topup_volume_rp' IN v_context_def)>0
     OR position('approved_topup_count' IN v_members_def)=0
     OR position('least(5,count(*)::integer)' IN v_members_def)=0
     OR position('c.topup_no BETWEEN 1 AND 5' IN v_history_def)=0
     OR position('PARTNER_COMMISSION_RATE_062' IN coalesce(obj_description(v_trigger,'pg_proc'),''))=0
     OR position('commission_rate_percent' IN v_trigger_def)=0
     OR position('v_rate' IN v_trigger_def)=0
     OR position('ranked_owner_partner_topups' IN v_reporting_def)>0
     OR NOT has_function_privilege('stardesk_v0_runtime',
          'api.androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric)','EXECUTE')
     OR to_regprocedure('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamp with time zone,timestamp with time zone,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_POSTFLIGHT_FAILED: column=% admin_profiles=% context_rate=% context_volume_removed=% member_count=% member_cap=% history_cap=% trigger_comment=% trigger_rate=% trigger_var=% admin_report_full=% setter_grant=% summary_rpc=% rows_rpc=%',
      EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='androiddb_v0' AND table_name='partner_profiles' AND column_name='commission_rate_percent'),
      position('commission_rate_percent' IN v_admin_profiles_def)>0,
      position('commission_rate_percent' IN v_context_def)>0,
      position('topup_volume_rp' IN v_context_def)=0,
      position('approved_topup_count' IN v_members_def)>0,
      position('least(5,count(*)::integer)' IN v_members_def)>0,
      position('c.topup_no BETWEEN 1 AND 5' IN v_history_def)>0,
      position('PARTNER_COMMISSION_RATE_062' IN coalesce(obj_description(v_trigger,'pg_proc'),''))>0,
      position('commission_rate_percent' IN v_trigger_def)>0,
      position('v_rate' IN v_trigger_def)>0,
      position('ranked_owner_partner_topups' IN v_reporting_def)=0,
      has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric)','EXECUTE'),
      to_regprocedure('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)') IS NOT NULL,
      to_regprocedure('api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamp with time zone,timestamp with time zone,integer,integer)') IS NOT NULL;
  END IF;
END;
$partner_commission_privacy_062$;

COMMIT;
topup_volume_rp'[[:space:]]*,[[:space:]]*v_topup_volume[[:space:]]*,?$partner_turnover_key$,
      '',
      'g'
    );
  END IF;
  IF position('topup_volume_rp' IN v_context_def)>0 THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_PARTNER_VOLUME_KEY_REMAINS';
  END IF;
  EXECUTE v_context_def;

  -- Restore full top-up visibility in Admin reporting. DB053 previously applied
  -- the Partner first-five display cap to the Owner/Admin aggregate as well.
  -- The five-transaction Partner commission rule remains enforced in the ledger.
  v_reporting_def:=pg_get_functiondef(v_reporting);
  v_old:=$old_admin_ranked_topups$
  WITH ranked_owner_partner_topups AS (
    SELECT o.id,o.amount_rupiah,o.approved_at,
      row_number() OVER (
        PARTITION BY o.rental_account_id
        ORDER BY o.approved_at ASC NULLS LAST,o.created_at ASC,o.id ASC
      ) AS topup_no
    FROM androiddb_v0.partner_member_attributions m
    JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
    WHERE m.owner_org_id=a.org_id
      AND o.payment_method='qris_static' AND o.status='approved'
  )
  SELECT coalesce(sum(amount_rupiah),0) INTO v_topups
  FROM ranked_owner_partner_topups
  WHERE topup_no<=5
    AND approved_at>=v_from AND approved_at<v_to+interval '1 microsecond';
$old_admin_ranked_topups$;
  v_new:=$new_admin_all_topups$
  SELECT coalesce(sum(o.amount_rupiah),0) INTO v_topups
  FROM androiddb_v0.partner_member_attributions m
  JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
  WHERE m.owner_org_id=a.org_id AND o.payment_method='qris_static' AND o.status='approved'
    AND o.approved_at>=v_from AND o.approved_at<v_to+interval '1 microsecond';
$new_admin_all_topups$;
  IF position('ranked_owner_partner_topups' IN v_reporting_def)>0 THEN
    IF position(v_old IN v_reporting_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_ADMIN_REPORT_ANCHOR_MISSING';
    END IF;
    v_reporting_def:=replace(v_reporting_def,v_old,v_new);
    EXECUTE v_reporting_def;
  END IF;

  -- Cap approved QRIS top-ups exposed per member at five. Match whitespace-insensitively
  -- because pg_get_functiondef may re-indent function source on different PostgreSQL builds.
  v_members_def:=pg_get_functiondef(v_members);
  v_new:=$new_member_count$(SELECT least(5,count(*)::integer) FROM androiddb_v0.coin_topup_orders o WHERE o.rental_account_id=r.id AND o.payment_method='qris_static' AND o.status='approved') AS approved_topup_count$new_member_count$;
  IF position(v_new IN v_members_def)=0 THEN
    v_members_def:=regexp_replace(
      v_members_def,
      $member_count_re$\(\s*SELECT count\(\*\)::integer FROM androiddb_v0\.coin_topup_orders o\s+WHERE o\.rental_account_id=r\.id AND o\.payment_method='qris_static' AND o\.status='approved'\)\s+AS approved_topup_count$member_count_re$,
      v_new,
      'g'
    );
  END IF;
  IF position(v_new IN v_members_def)=0 THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_MEMBER_COUNT_ANCHOR_MISSING: %',
      substring(v_members_def FROM greatest(position('approved_topup_count' IN v_members_def)-420,1) FOR 900);
  END IF;
  EXECUTE v_members_def;

  -- Commission history contains only the first five eligible top-ups per member.
  -- The ledger itself already enforces topup_no 1..5; retain that condition at the API boundary.
  v_history_def:=pg_get_functiondef(v_history);
  v_old:='WHERE c.partner_org_id=a.org_id';
  v_new:='WHERE c.partner_org_id=a.org_id AND c.topup_no BETWEEN 1 AND 5';
  IF position(v_new IN v_history_def)=0 THEN
    IF position(v_old IN v_history_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_HISTORY_ANCHOR_MISSING';
    END IF;
    v_history_def:=replace(v_history_def,v_old,v_new);
  END IF;
  EXECUTE v_history_def;

  -- Snapshot the Partner-specific configured rate at approval time.
  -- A rate change must never mutate an existing commission ledger entry.
  v_trigger_def:=pg_get_functiondef(v_trigger);
  IF position('PARTNER_COMMISSION_RATE_062' IN v_trigger_def)=0 THEN
    v_old:='  v_commission bigint;';
    v_new:='  v_commission bigint;'||E'\n'||'  v_rate numeric(5,2);';
    IF position(v_old IN v_trigger_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_TRIGGER_DECLARATION_ANCHOR_MISSING';
    END IF;
    v_trigger_def:=replace(v_trigger_def,v_old,v_new);

    v_old:='  v_commission:=round(NEW.amount_rupiah::numeric*0.10)::bigint;';
    v_new:=$commission_calculation$
  SELECT commission_rate_percent INTO v_rate
  FROM androiddb_v0.partner_profiles
  WHERE partner_org_id=attribution.partner_org_id
  FOR SHARE;
  IF NOT FOUND OR v_rate IS NULL OR v_rate<0 OR v_rate>100 THEN
    RAISE EXCEPTION 'PARTNER_COMMISSION_RATE_NOT_CONFIGURED';
  END IF;
  v_commission:=round(NEW.amount_rupiah::numeric*v_rate/100)::bigint;
$commission_calculation$;
    IF position(v_old IN v_trigger_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_TRIGGER_CALCULATION_ANCHOR_MISSING';
    END IF;
    v_trigger_def:=replace(v_trigger_def,v_old,v_new);

    v_old:='NEW.amount_rupiah,10,v_commission,';
    v_new:='NEW.amount_rupiah,v_rate,v_commission,';
    IF position(v_old IN v_trigger_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_TRIGGER_SNAPSHOT_ANCHOR_MISSING';
    END IF;
    v_trigger_def:=replace(v_trigger_def,v_old,v_new);

    v_old:=$old_audit_rate$'rate_percent',10,'commission_rp',v_commission$old_audit_rate$;
    v_new:=$new_audit_rate$'rate_percent',v_rate,'commission_rp',v_commission$new_audit_rate$;
    IF position(v_old IN v_trigger_def)=0 THEN
      RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_TRIGGER_AUDIT_ANCHOR_MISSING';
    END IF;
    v_trigger_def:=replace(v_trigger_def,v_old,v_new);
  END IF;
  EXECUTE v_trigger_def;
  COMMENT ON FUNCTION private.androiddb_v0_partner_commission_on_topup()
    IS 'PARTNER_COMMISSION_RATE_062: partner commission rate is snapshotted at approval; only first five QRIS top-ups per member.';

  -- Postflight: prove API privacy, manual rate access, and historic snapshots remain in place.
  v_context_def:=pg_get_functiondef(v_context);
  v_members_def:=pg_get_functiondef(v_members);
  v_history_def:=pg_get_functiondef(v_history);
  v_trigger_def:=pg_get_functiondef(v_trigger);
  v_admin_profiles_def:=pg_get_functiondef(v_admin_profiles);
  v_reporting_def:=pg_get_functiondef(v_reporting);

  IF NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='androiddb_v0' AND table_name='partner_profiles'
         AND column_name='commission_rate_percent'
     )
     OR position('commission_rate_percent' IN v_admin_profiles_def)=0
     OR position('commission_rate_percent' IN v_context_def)=0
     OR position('topup_volume_rp' IN v_context_def)>0
     OR position('approved_topup_count' IN v_members_def)=0
     OR position('least(5,count(*)::integer)' IN v_members_def)=0
     OR position('c.topup_no BETWEEN 1 AND 5' IN v_history_def)=0
     OR position('PARTNER_COMMISSION_RATE_062' IN coalesce(obj_description(v_trigger,'pg_proc'),''))=0
     OR position('commission_rate_percent' IN v_trigger_def)=0
     OR position('v_rate' IN v_trigger_def)=0
     OR position('ranked_owner_partner_topups' IN v_reporting_def)>0
     OR NOT has_function_privilege('stardesk_v0_runtime',
          'api.androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric)','EXECUTE')
     OR to_regprocedure('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamp with time zone,timestamp with time zone,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'PARTNER_RATE_PRIVACY_062_POSTFLIGHT_FAILED: column=% admin_profiles=% context_rate=% context_volume_removed=% member_count=% member_cap=% history_cap=% trigger_comment=% trigger_rate=% trigger_var=% admin_report_full=% setter_grant=% summary_rpc=% rows_rpc=%',
      EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='androiddb_v0' AND table_name='partner_profiles' AND column_name='commission_rate_percent'),
      position('commission_rate_percent' IN v_admin_profiles_def)>0,
      position('commission_rate_percent' IN v_context_def)>0,
      position('topup_volume_rp' IN v_context_def)=0,
      position('approved_topup_count' IN v_members_def)>0,
      position('least(5,count(*)::integer)' IN v_members_def)>0,
      position('c.topup_no BETWEEN 1 AND 5' IN v_history_def)>0,
      position('PARTNER_COMMISSION_RATE_062' IN coalesce(obj_description(v_trigger,'pg_proc'),''))>0,
      position('commission_rate_percent' IN v_trigger_def)>0,
      position('v_rate' IN v_trigger_def)>0,
      position('ranked_owner_partner_topups' IN v_reporting_def)=0,
      has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric)','EXECUTE'),
      to_regprocedure('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)') IS NOT NULL,
      to_regprocedure('api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamp with time zone,timestamp with time zone,integer,integer)') IS NOT NULL;
  END IF;
END;
$partner_commission_privacy_062$;

COMMIT;
