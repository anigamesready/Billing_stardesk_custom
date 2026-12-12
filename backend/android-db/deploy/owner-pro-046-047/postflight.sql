-- Read-only postflight for DB046/047. No data or schema changes.
DO $owner_pro_deploy_postflight$
DECLARE fn text;
BEGIN
  IF to_regclass('androiddb_v0.owner_pc_assignments') IS NULL
     OR to_regclass('androiddb_v0.owner_fee_policies') IS NULL
     OR to_regclass('androiddb_v0.owner_pc_revenue_ledger') IS NULL
     OR to_regclass('androiddb_v0.owner_claim_requests') IS NULL
     OR to_regclass('androiddb_v0.owner_audit_events') IS NULL THEN
    RAISE EXCEPTION 'POSTFLIGHT FAILED: one or more Owner Pro tables are missing';
  END IF;
  IF to_regprocedure('api.androiddb_v0_owner_context(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_owner_pc_list(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_owner_active_sessions(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_owner_reports(text,timestamptz,timestamptz)') IS NULL
     OR to_regprocedure('api.androiddb_v0_owner_history(text,integer)') IS NULL
     OR to_regprocedure('api.androiddb_v0_owner_claim_create(text,bigint,text,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_owner_directory(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_owner_fee_get(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_owner_fee_set(text,numeric,numeric,numeric,bigint)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_owner_assign_pc(text,uuid,uuid,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_owner_unassign_pc(text,uuid,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_owner_claims(text,integer)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_owner_claim_action(text,uuid,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'POSTFLIGHT FAILED: one or more Owner Pro API functions are missing';
  END IF;
  IF NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_owner_context(text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_owner_claim_action(text,uuid,text,text,text)','EXECUTE') THEN
    RAISE EXCEPTION 'POSTFLIGHT FAILED: runtime role lacks required RPC execute grants';
  END IF;
  IF has_table_privilege('stardesk_v0_runtime','androiddb_v0.owner_claim_requests','SELECT')
     OR has_table_privilege('stardesk_v0_runtime','androiddb_v0.owner_pc_revenue_ledger','SELECT') THEN
    RAISE EXCEPTION 'POSTFLIGHT FAILED: runtime role has direct table SELECT; RPC-only access expected';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname='androiddb_v0_owner_revenue_after_coin_billing'
      AND NOT tgisinternal AND tgenabled IN ('O','A')) THEN
    RAISE EXCEPTION 'POSTFLIGHT FAILED: Owner revenue billing trigger is missing or disabled';
  END IF;
  IF to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NULL THEN
    RAISE EXCEPTION 'POSTFLIGHT FAILED: Coin projected finish helper is missing';
  END IF;
  SELECT pg_get_functiondef('private.androiddb_v0_coin_projected_end_at(uuid)'::regprocedure) INTO fn;
  IF position('v_cursor:=v_cursor+' IN fn)=0 OR position('RETURN v_cursor+' IN fn)>0 THEN
    RAISE EXCEPTION 'POSTFLIGHT FAILED: DB047 multi-lot cursor logic not installed';
  END IF;
  IF (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)
       <>'androiddb_v0_044_admin_daily_rental_pc_schedule' THEN
    RAISE EXCEPTION 'POSTFLIGHT FAILED: shared schema marker changed unexpectedly';
  END IF;
END;
$owner_pro_deploy_postflight$;

SELECT 'OWNER_PRO_DB046_DB047_POSTFLIGHT_PASS' AS result,
  (SELECT count(*) FROM androiddb_v0.owner_fee_policies WHERE active_to IS NULL) AS active_fee_policies,
  (SELECT count(*) FROM androiddb_v0.owner_pc_assignments WHERE unassigned_at IS NULL) AS active_pc_assignments,
  (SELECT count(*) FROM androiddb_v0.owner_pc_revenue_ledger) AS owner_revenue_rows,
  (SELECT count(*) FROM androiddb_v0.owner_claim_requests) AS owner_claim_rows,
  (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE) AS schema_version;
