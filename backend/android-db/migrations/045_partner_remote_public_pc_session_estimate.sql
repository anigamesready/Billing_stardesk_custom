-- StarDesk Custom 045: anonymized public Remote PC rental estimate + Partner RPC compatibility.
-- Baseline: DB 044. This changes only the Remote dashboard function definition
-- and schema marker. It never edits balances, Coin lots/ledger, rental sessions,
-- PC tariffs, credentials, or pairing records.
BEGIN;

DO $public_pc_estimate_045$
DECLARE
  v_schema_version text;
  v_runtime_role text;
  v_login_role text;
  v_oid oid;
  v_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
  v_rows integer;
BEGIN
  SELECT schema_version,runtime_role,api_login_role
    INTO v_schema_version,v_runtime_role,v_login_role
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_INSTALL_METADATA_MISSING';
  END IF;
  IF v_runtime_role<>'stardesk_v0_runtime'
     OR v_login_role<>'stardesk_v0_login' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_045_ROLE_BASELINE_MISMATCH';
  END IF;

  v_oid:=to_regprocedure('api.androiddb_v0_remote_dashboard(text)');
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_DASHBOARD_FUNCTION_MISSING';
  END IF;
  v_definition:=pg_get_functiondef(v_oid);

  IF v_schema_version='androiddb_v0_045_partner_remote_estimate' THEN
    IF position('public_session_estimate' IN v_definition)=0
       OR position('remaining_coins' IN v_definition)=0
       OR position('remaining_seconds' IN v_definition)=0
       OR position('finish_at' IN v_definition)=0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_045_MARKER_WITHOUT_PUBLIC_ESTIMATE';
    END IF;
    RAISE NOTICE 'StarDesk Custom 045 already applied; no changes made.';
    RETURN;
  END IF;

  IF v_schema_version<>'androiddb_v0_044_admin_daily_rental_pc_schedule' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_045_REQUIRES_DB_044 (found %)',v_schema_version;
  END IF;

  IF NOT EXISTS(
    SELECT 1 FROM androiddb_v0.coin_unit_config
    WHERE singleton IS TRUE AND coin_scale=1 AND coin_price_rupiah=10
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_045_NATIVE_COIN_CONFIG_MISMATCH';
  END IF;

  IF position('public_session_estimate' IN v_definition)>0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_045_FUNCTION_PATCH_WITHOUT_SCHEMA_MARKER';
  END IF;

  -- One timestamp is shared by the public estimate and dashboard server_time.
  IF position('  unit_scale integer;' IN v_definition)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_045_UNIT_SCALE_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_rewritten:=replace(
    v_definition,
    '  unit_scale integer;',
    '  unit_scale integer;
  v_public_estimate_now timestamptz := clock_timestamp();'
  );

  -- Keep the public projection scoped to this organization, exact PC/Agent
  -- mapping, a confirmed Coin CONNECTED session and a live ACTIVE StarDesk host.
  -- Its JSON contains exactly three values and no renter/account/session identity.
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

  -- The Remote screen represents one physical rental PC, not every historical
  -- Agent row ever paired to it. Prefer the newest non-revoked Agent and use
  -- exactly that Agent ID for the public session projection and countdown.
  v_old:=$agent_join$LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id$agent_join$;
  v_new:=$agent_join_replacement$LEFT JOIN LATERAL (
    SELECT ad.*
    FROM androiddb_v0.agent_devices ad
    WHERE ad.rental_pc_id=pc.id AND ad.org_id=pc.org_id
    ORDER BY (ad.revoked_at IS NULL AND ad.status<>'revoked') DESC,
             ad.updated_at DESC NULLS LAST,ad.id DESC
    LIMIT 1
  ) d ON TRUE$agent_join_replacement$;
  IF position(v_old IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_045_REMOTE_AGENT_JOIN_ANCHOR_MISSING';
  END IF;
  v_rewritten:=replace(v_rewritten,v_old,v_new);

  IF v_rewritten=v_definition
     OR position('public_session_estimate' IN v_rewritten)=0
     OR position('remaining_coins' IN v_rewritten)=0
     OR position('remaining_seconds' IN v_rewritten)=0
     OR position('finish_at' IN v_rewritten)=0
     OR position('v_public_estimate_now' IN v_rewritten)=0
     OR position('private.androiddb_v0_coin_projected_end_at(s.id)' IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_045_PUBLIC_ESTIMATE_PATCH_INCOMPLETE';
  END IF;

  EXECUTE v_rewritten;

  UPDATE private.stardesk_custom_install_meta
  SET schema_version='androiddb_v0_045_partner_remote_estimate',
      source_ref='PARTNER_REMOTE_PUBLIC_PC_ESTIMATE_045'
  WHERE singleton IS TRUE
    AND schema_version='androiddb_v0_044_admin_daily_rental_pc_schedule'
    AND runtime_role='stardesk_v0_runtime'
    AND api_login_role='stardesk_v0_login';
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_045_SCHEMA_MARKER_UPDATE_FAILED';
  END IF;

  v_definition:=pg_get_functiondef(v_oid);
  IF position('public_session_estimate' IN v_definition)=0
     OR position('remaining_coins' IN v_definition)=0
     OR position('remaining_seconds' IN v_definition)=0
     OR position('finish_at' IN v_definition)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_045_POSTCHECK_FAILED';
  END IF;
END;
$public_pc_estimate_045$;

COMMIT;
