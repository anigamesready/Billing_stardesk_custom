-- StarDesk Custom 053: cap Partner referral turnover to each client's first five
-- approved QRIS top-ups over the client's full history. Wallet credits/top-ups remain untouched.
BEGIN;

DO $partner_cap_053$
DECLARE
  v_context oid;
  v_reporting oid;
  v_context_def text;
  v_reporting_def text;
  v_old text;
  v_new text;
  v_rows integer;
BEGIN
  IF to_regprocedure('api.androiddb_v0_partner_context(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)') IS NULL
     OR to_regclass('androiddb_v0.partner_member_attributions') IS NULL
     OR to_regclass('androiddb_v0.coin_topup_orders') IS NULL THEN
    RAISE EXCEPTION 'PARTNER_5_TOPUP_CAP_053_REQUIRED_OBJECT_MISSING';
  END IF;

  v_context:='api.androiddb_v0_partner_context(text)'::regprocedure;
  v_reporting:='api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)'::regprocedure;
  v_context_def:=pg_get_functiondef(v_context);
  v_reporting_def:=pg_get_functiondef(v_reporting);

  v_old:=$needle$
  SELECT count(DISTINCT m.rental_account_id),
         coalesce(sum(o.amount_rupiah),0)
    INTO v_paying,v_topup_volume
  FROM androiddb_v0.partner_member_attributions m
  JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
  WHERE m.partner_org_id=a.org_id AND o.payment_method='qris_static' AND o.status='approved';
$needle$;
  v_new:=$replacement$
  WITH ranked_partner_topups AS (
    SELECT o.rental_account_id,o.amount_rupiah,
      row_number() OVER (
        PARTITION BY o.rental_account_id
        ORDER BY o.approved_at ASC NULLS LAST,o.created_at ASC,o.id ASC
      ) AS topup_no
    FROM androiddb_v0.partner_member_attributions m
    JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
    WHERE m.partner_org_id=a.org_id
      AND o.payment_method='qris_static' AND o.status='approved'
  )
  SELECT count(DISTINCT rental_account_id),
         coalesce(sum(amount_rupiah) FILTER (WHERE topup_no<=5),0)
    INTO v_paying,v_topup_volume
  FROM ranked_partner_topups;
$replacement$;
  IF position(v_old IN v_context_def)=0 THEN
    RAISE EXCEPTION 'PARTNER_5_TOPUP_CAP_053_CONTEXT_ANCHOR_MISSING';
  END IF;
  v_context_def:=replace(v_context_def,v_old,v_new);
  EXECUTE v_context_def;

  v_old:=$needle$
  SELECT coalesce(sum(o.amount_rupiah),0) INTO v_topups
  FROM androiddb_v0.partner_member_attributions m
  JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
  WHERE m.owner_org_id=a.org_id AND o.payment_method='qris_static' AND o.status='approved'
    AND o.approved_at>=v_from AND o.approved_at<v_to+interval '1 microsecond';
$needle$;
  v_new:=$replacement$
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
$replacement$;
  IF position(v_old IN v_reporting_def)=0 THEN
    RAISE EXCEPTION 'PARTNER_5_TOPUP_CAP_053_REPORTING_ANCHOR_MISSING';
  END IF;
  v_reporting_def:=replace(v_reporting_def,v_old,v_new);
  EXECUTE v_reporting_def;

  UPDATE private.stardesk_custom_install_meta
  SET source_ref='PARTNER_5_TOPUP_CAP_053'
  WHERE singleton IS TRUE
    AND runtime_role='stardesk_v0_runtime'
    AND api_login_role='stardesk_v0_login'
    AND schema_version='androiddb_v0_048_agent_pulse_request_batch'
    AND source_ref='AGENT_PULSE_REQUEST_BATCH_048';
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN
    RAISE EXCEPTION 'PARTNER_5_TOPUP_CAP_053_METADATA_MISMATCH';
  END IF;

  IF position('ranked_partner_topups' IN pg_get_functiondef(v_context))=0
     OR position('ranked_owner_partner_topups' IN pg_get_functiondef(v_reporting))=0 THEN
    RAISE EXCEPTION 'PARTNER_5_TOPUP_CAP_053_POSTFLIGHT_FAILED';
  END IF;
END;
$partner_cap_053$;

COMMIT;
