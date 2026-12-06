-- StarDesk Custom Partner/Remote compatibility follow-up on DB 044.
-- Supports both a clean DB044 install and the already-applied Remote-only 045 migration.
-- Keeps schema_version at DB044 so Admin 044 remains compatible.
-- No Partner tables/RPC data, Coin balances, lots, ledger, sessions, tariffs or pairing are modified.
BEGIN;

DO $partner_remote_045$
DECLARE
  v_schema_version text;
  v_source_ref text;
  v_runtime_role text;
  v_login_role text;
  v_oid oid;
  v_definition text;
  v_helper_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
  v_rows integer;
  v_has_public_estimate boolean;
  v_has_agent_lateral boolean;
BEGIN
  SELECT schema_version,source_ref,runtime_role,api_login_role
    INTO v_schema_version,v_source_ref,v_runtime_role,v_login_role
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_INSTALL_METADATA_MISSING';
  END IF;

  IF v_schema_version<>'androiddb_v0_044_admin_daily_rental_pc_schedule'
     OR v_runtime_role<>'stardesk_v0_runtime'
     OR v_login_role<>'stardesk_v0_login' THEN
    RAISE EXCEPTION 'PARTNER_REMOTE_045_REQUIRES_DB044_BASELINE (schema %, source %, runtime %, login %)',
      v_schema_version,v_source_ref,v_runtime_role,v_login_role;
  END IF;

  IF NOT EXISTS(
    SELECT 1 FROM androiddb_v0.coin_unit_config
    WHERE singleton IS TRUE AND coin_scale=1 AND coin_price_rupiah=10
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_045_NATIVE_COIN_CONFIG_MISMATCH';
  END IF;

  IF coalesce(v_source_ref,'') NOT IN (
    'ADMIN_DAILY_RENTAL_PC_SCHEDULE_044',
    'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'
  ) THEN
    RAISE EXCEPTION 'PARTNER_REMOTE_045_UNEXPECTED_SOURCE_REF (found %)',v_source_ref;
  END IF;

  v_oid:=to_regprocedure('api.androiddb_v0_remote_dashboard(text)');
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_DASHBOARD_FUNCTION_MISSING';
  END IF;
  v_definition:=pg_get_functiondef(v_oid);
  v_rewritten:=v_definition;
  v_has_public_estimate:=position('public_session_estimate' IN v_definition)>0;
  v_has_agent_lateral:=position('FROM androiddb_v0.agent_devices ad' IN v_definition)>0;

  -- If Remote 045 was already deployed (the user's current live state),
  -- retain its three-field helper projection and only repair the Agent join.
  IF v_has_public_estimate THEN
    IF v_source_ref<>'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'
       OR position('private.androiddb_v0_public_pc_session_estimate' IN v_definition)=0
       OR position('v_public_estimate_now' IN v_definition)=0
       OR to_regprocedure('private.androiddb_v0_public_pc_session_estimate(uuid,timestamptz)') IS NULL THEN
      RAISE EXCEPTION 'PARTNER_REMOTE_045_EXISTING_PUBLIC_ESTIMATE_NOT_COMPATIBLE';
    END IF;
  ELSE
    -- Fresh DB044 path: add the same anonymized projection if Remote 045 was
    -- not separately applied first. Keep one server timestamp for both fields.
    IF v_source_ref<>'ADMIN_DAILY_RENTAL_PC_SCHEDULE_044' THEN
      RAISE EXCEPTION 'PARTNER_REMOTE_045_SOURCE_MARKER_WITHOUT_PUBLIC_ESTIMATE';
    END IF;
    IF position('  unit_scale integer;' IN v_definition)=0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_045_UNIT_SCALE_DECLARATION_ANCHOR_MISSING';
    END IF;
    v_rewritten:=replace(
      v_rewritten,
      '  unit_scale integer;',
      '  unit_scale integer;
  v_public_estimate_now timestamptz := clock_timestamp();'
    );

    v_old:=$anchor$'active_session',coalesce(d.stardesk_session_state,'unknown')='active'$anchor$;
    v_new:=$replacement$
    'active_session',coalesce(d.stardesk_session_state,'unknown')='active',
    'public_session_estimate',(
      SELECT jsonb_build_object(
        'remaining_coins',estimate.remaining_coins,
        'remaining_seconds',estimate.remaining_seconds,
        'finish_at',estimate.finish_at
      )
      FROM androiddb_v0.coin_rental_sessions s
      CROSS JOIN LATERAL (
        SELECT coalesce(sum(l.remaining_coins),0)::numeric AS available_coins
        FROM androiddb_v0.coin_wallets cw
        JOIN androiddb_v0.coin_lots l ON l.wallet_id=cw.id
        WHERE cw.rental_account_id=s.rental_account_id
          AND l.expires_at>v_public_estimate_now
          AND l.remaining_coins>0
      ) wallet
      CROSS JOIN LATERAL (
        SELECT greatest(
          0::numeric,
          wallet.available_coins-round(
            s.hourly_coin_units::numeric
              *greatest(0::numeric,extract(epoch FROM (v_public_estimate_now-s.last_billed_at)))/3600,
            8
          )
        ) AS remaining_coins
      ) projected
      CROSS JOIN LATERAL (
        SELECT private.androiddb_v0_coin_projected_end_at(s.id) AS finish_at
      ) projection
      CROSS JOIN LATERAL (
        SELECT
          projected.remaining_coins,
          CASE WHEN projection.finish_at IS NULL THEN 0::bigint
            ELSE greatest(0,ceil(extract(epoch FROM (projection.finish_at-v_public_estimate_now))))::bigint
          END AS remaining_seconds,
          projection.finish_at
      ) estimate
      WHERE s.org_id=pc.org_id
        AND s.rental_pc_id=pc.id
        AND s.agent_device_id=d.id
        AND s.status='connected'
        AND s.last_billed_at IS NOT NULL
        AND s.hourly_coin_units>0
        AND coalesce(d.stardesk_session_active,false) IS TRUE
        AND coalesce(d.stardesk_session_state,'unknown')='active'
        AND d.status='online'
        AND d.revoked_at IS NULL
        AND d.last_heartbeat_at>v_public_estimate_now-interval '60 seconds'
      ORDER BY s.connected_at DESC NULLS LAST,s.requested_at DESC,s.id DESC
      LIMIT 1
    )$replacement$;

    IF position(v_old IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_045_REMOTE_HOST_JSON_ANCHOR_MISSING';
    END IF;
    v_rewritten:=replace(v_rewritten,v_old,v_new);

    v_old:=$anchor$'coin_unit_scale',unit_scale,'server_time',clock_timestamp()$anchor$;
    v_new:=$replacement$'coin_unit_scale',unit_scale,'server_time',v_public_estimate_now$replacement$;
    IF position(v_old IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_045_SERVER_TIME_ANCHOR_MISSING';
    END IF;
    v_rewritten:=replace(v_rewritten,v_old,v_new);
  END IF;

  -- Always select one current Agent row per physical PC. Historical/revoked Agent
  -- rows must never shadow the Agent referenced by a live Coin rental session.
  IF NOT v_has_agent_lateral THEN
    v_old:=$agent_join$LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id$agent_join$;
    v_new:=$agent_join_replacement$LEFT JOIN LATERAL (
      SELECT ad.*
      FROM androiddb_v0.agent_devices ad
      WHERE ad.rental_pc_id=pc.id AND ad.org_id=pc.org_id
      ORDER BY (ad.revoked_at IS NULL AND ad.status IS DISTINCT FROM 'revoked') DESC,
               ad.updated_at DESC NULLS LAST,ad.id DESC
      LIMIT 1
    ) d ON TRUE$agent_join_replacement$;

    IF position(v_old IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_045_REMOTE_AGENT_JOIN_ANCHOR_MISSING';
    END IF;
    v_rewritten:=replace(v_rewritten,v_old,v_new);
  ELSE
    IF position($marker$ad.revoked_at IS NULL AND ad.status IS DISTINCT FROM 'revoked'$marker$ IN v_rewritten)=0
       OR position('ad.updated_at DESC NULLS LAST' IN v_rewritten)=0
       OR position(') d ON TRUE' IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'PARTNER_REMOTE_045_EXISTING_AGENT_LATERAL_NOT_COMPATIBLE';
    END IF;
  END IF;

  IF v_rewritten=v_definition
     AND v_has_public_estimate
     AND v_has_agent_lateral THEN
    RAISE NOTICE 'Partner/Remote 045 compatibility already applied; no changes made.';
    RETURN;
  END IF;

  IF position('public_session_estimate' IN v_rewritten)=0
     OR position('v_public_estimate_now' IN v_rewritten)=0
     OR position('FROM androiddb_v0.agent_devices ad' IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'PARTNER_REMOTE_045_PUBLIC_ESTIMATE_PATCH_INCOMPLETE';
  END IF;

  IF v_has_public_estimate THEN
    v_helper_definition:=pg_get_functiondef(
      'private.androiddb_v0_public_pc_session_estimate(uuid,timestamptz)'::regprocedure
    );
    IF position('remaining_coins' IN v_helper_definition)=0
       OR position('remaining_seconds' IN v_helper_definition)=0
       OR position('finish_at' IN v_helper_definition)=0 THEN
      RAISE EXCEPTION 'PARTNER_REMOTE_045_EXISTING_REMOTE_HELPER_OUTPUT_INCOMPLETE';
    END IF;
  ELSE
    IF position('remaining_coins' IN v_rewritten)=0
       OR position('remaining_seconds' IN v_rewritten)=0
       OR position('finish_at' IN v_rewritten)=0
       OR position('private.androiddb_v0_coin_projected_end_at(s.id)' IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'PARTNER_REMOTE_045_INLINE_PUBLIC_ESTIMATE_OUTPUT_INCOMPLETE';
    END IF;
  END IF;

  EXECUTE v_rewritten;

  -- Preserve the DB044 schema marker and Remote 045 source marker. This keeps
  -- the installed Admin 044 updater and the earlier Remote 045 updater compatible.
  UPDATE private.stardesk_custom_install_meta
  SET source_ref='REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'
  WHERE singleton IS TRUE
    AND schema_version='androiddb_v0_044_admin_daily_rental_pc_schedule'
    AND runtime_role='stardesk_v0_runtime'
    AND api_login_role='stardesk_v0_login'
    AND source_ref IN (
      'ADMIN_DAILY_RENTAL_PC_SCHEDULE_044',
      'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'
    );
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN
    RAISE EXCEPTION 'PARTNER_REMOTE_045_SOURCE_MARKER_UPDATE_FAILED';
  END IF;

  v_definition:=pg_get_functiondef(v_oid);
  IF position('public_session_estimate' IN v_definition)=0
     OR position('FROM androiddb_v0.agent_devices ad' IN v_definition)=0
     OR position($marker$ad.revoked_at IS NULL AND ad.status IS DISTINCT FROM 'revoked'$marker$ IN v_definition)=0 THEN
    RAISE EXCEPTION 'PARTNER_REMOTE_045_POSTCHECK_FAILED';
  END IF;

  IF v_has_public_estimate THEN
    v_helper_definition:=pg_get_functiondef(
      'private.androiddb_v0_public_pc_session_estimate(uuid,timestamptz)'::regprocedure
    );
    IF position('remaining_coins' IN v_helper_definition)=0
       OR position('remaining_seconds' IN v_helper_definition)=0
       OR position('finish_at' IN v_helper_definition)=0 THEN
      RAISE EXCEPTION 'PARTNER_REMOTE_045_HELPER_POSTCHECK_FAILED';
    END IF;
  ELSE
    IF position('remaining_coins' IN v_definition)=0
       OR position('remaining_seconds' IN v_definition)=0
       OR position('finish_at' IN v_definition)=0 THEN
      RAISE EXCEPTION 'PARTNER_REMOTE_045_INLINE_POSTCHECK_FAILED';
    END IF;
  END IF;
END;
$partner_remote_045$;

COMMIT;
