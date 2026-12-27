-- StarDesk Custom DB060: keep renter-visible PC inventory tied to a valid Agent.
-- Fixes stale/revoked PC cards after revoke/recovery without deleting any records.
-- Paired-but-offline Agents remain visible; only revoked or unpaired PCs are excluded.
BEGIN;

SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

DO $remote_pc_inventory_060$
DECLARE
  v_schema text;
  v_source text;
  v_runtime text;
  v_login text;
  v_oid oid;
  v_definition text;
  v_rewritten text;
  v_old_direct text;
  v_old_lateral text;
  v_old_applied text;
  v_new text;
BEGIN
  SELECT schema_version,source_ref,runtime_role,api_login_role
    INTO v_schema,v_source,v_runtime,v_login
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;

  IF NOT FOUND
     OR v_runtime<>'stardesk_v0_runtime'
     OR v_login<>'stardesk_v0_login'
     OR NOT (
       (v_schema='androiddb_v0_044_admin_daily_rental_pc_schedule'
         AND v_source='REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045')
       OR
       (v_schema='androiddb_v0_048_agent_pulse_request_batch'
         AND v_source='WOL_MULTI_PC_056')
     ) THEN
    RAISE EXCEPTION
      'REMOTE_PC_INVENTORY_060_UNSUPPORTED_BASELINE (schema %, source %, runtime %, login %)',
      v_schema,v_source,v_runtime,v_login;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM androiddb_v0.coin_unit_config
    WHERE singleton IS TRUE AND coin_scale=1 AND coin_price_rupiah=10
  ) THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_NATIVE_COIN_BASELINE_MISMATCH';
  END IF;

  v_oid:=to_regprocedure('api.androiddb_v0_remote_dashboard(text)');
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_REMOTE_DASHBOARD_FUNCTION_MISSING';
  END IF;
  IF NOT has_function_privilege('stardesk_v0_runtime',v_oid,'EXECUTE') THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_RUNTIME_GRANT_MISSING';
  END IF;

  v_definition:=pg_get_functiondef(v_oid);

  -- Two deployed DB056 dashboard shapes are known:
  -- (a) the direct Agent join used by the live Redmi database;
  -- (b) an earlier lateral Agent join used by the isolated DB044/045 path.
  -- Match only the Agent relation, never the separate active-session LATERAL join.
  v_old_direct:=$old_direct_agent_join$LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id$old_direct_agent_join$;

  v_old_lateral:=$old_lateral_agent_join$LEFT JOIN LATERAL (
      SELECT ad.*
      FROM androiddb_v0.agent_devices ad
      WHERE ad.rental_pc_id=pc.id AND ad.org_id=pc.org_id
      ORDER BY (ad.revoked_at IS NULL AND ad.status IS DISTINCT FROM 'revoked') DESC,
               ad.updated_at DESC NULLS LAST,ad.id DESC
      LIMIT 1
    ) d ON TRUE$old_lateral_agent_join$;

  v_old_applied:=$old_applied_agent_join$JOIN LATERAL (
      SELECT ad.*
      FROM androiddb_v0.agent_devices ad
      WHERE ad.rental_pc_id=pc.id
        AND ad.org_id=pc.org_id
        AND ad.revoked_at IS NULL
        AND ad.status IS DISTINCT FROM 'revoked'
      ORDER BY ad.last_heartbeat_at DESC NULLS LAST,
               ad.updated_at DESC NULLS LAST,ad.id DESC
      LIMIT 1
    ) d ON TRUE$old_applied_agent_join$;

  v_new:=$new_agent_join$JOIN LATERAL (
      SELECT ad.*
      FROM androiddb_v0.agent_devices ad
      WHERE ad.rental_pc_id=pc.id
        AND ad.org_id=pc.org_id
        AND ad.revoked_at IS NULL
        AND ad.status IS DISTINCT FROM 'revoked'
      ORDER BY ad.last_heartbeat_at DESC NULLS LAST,
               ad.updated_at DESC NULLS LAST,ad.id DESC
      LIMIT 1
    ) d ON pc.enabled IS TRUE$new_agent_join$;

  IF position(v_new IN v_definition)>0 THEN
    IF position(v_old_direct IN v_definition)>0
       OR position(v_old_lateral IN v_definition)>0
       OR position('ad.revoked_at IS NULL' IN v_definition)=0
       OR position($marker$ad.status IS DISTINCT FROM 'revoked'$marker$ IN v_definition)=0
       OR position('ON pc.enabled IS TRUE' IN v_definition)=0
       OR position('public_session_estimate' IN v_definition)=0 THEN
      RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_PARTIAL_PATCH_DETECTED';
    END IF;
    RAISE NOTICE 'REMOTE_PC_INVENTORY_060 already applied; no changes needed.';
    RETURN;
  END IF;

  IF position('public_session_estimate' IN v_definition)=0 THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_UNEXPECTED_REMOTE_DASHBOARD_DEFINITION';
  END IF;

  IF position(v_old_applied IN v_definition)>0 THEN
    v_rewritten:=replace(v_definition,v_old_applied,v_new);
  ELSIF position(v_old_direct IN v_definition)>0
     AND position(v_old_lateral IN v_definition)>0 THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_AMBIGUOUS_AGENT_JOIN';
  ELSIF position(v_old_direct IN v_definition)>0 THEN
    v_rewritten:=replace(v_definition,v_old_direct,v_new);
  ELSIF position(v_old_lateral IN v_definition)>0 THEN
    v_rewritten:=replace(v_definition,v_old_lateral,v_new);
  ELSE
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_UNEXPECTED_REMOTE_DASHBOARD_DEFINITION';
  END IF;

  IF v_rewritten=v_definition
     OR position(v_old_direct IN v_rewritten)>0
     OR position(v_old_lateral IN v_rewritten)>0
     OR position(v_new IN v_rewritten)=0
     OR position('public_session_estimate' IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_REWRITE_VALIDATION_FAILED';
  END IF;

  EXECUTE v_rewritten;

  v_definition:=pg_get_functiondef(v_oid);
  IF position(v_old_direct IN v_definition)>0
     OR position(v_old_lateral IN v_definition)>0
     OR position(v_new IN v_definition)=0
     OR position('ad.revoked_at IS NULL' IN v_definition)=0
     OR position($marker$ad.status IS DISTINCT FROM 'revoked'$marker$ IN v_definition)=0
     OR position('ON pc.enabled IS TRUE' IN v_definition)=0
     OR position('public_session_estimate' IN v_definition)=0
     OR NOT has_function_privilege('stardesk_v0_runtime',v_oid,'EXECUTE') THEN
    RAISE EXCEPTION 'REMOTE_PC_INVENTORY_060_POSTFLIGHT_FAILED';
  END IF;
END;
$remote_pc_inventory_060$;

COMMIT;
