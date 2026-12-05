-- StarDesk Custom 037: anonymized public PC session estimate.
-- Adds only per-PC remaining Coin/time projections to the existing Remote dashboard RPC.
-- All other PC, wallet, login, reservation, billing, and Agent behavior is preserved.
-- The nested public payload contains no renter/account/session identity fields.
BEGIN;

DO $public_pc_estimate$
DECLARE
  v_schema_version text;
  v_function_oid oid;
  v_definition text;
  v_rewritten text;
  v_rows integer;
BEGIN
  SELECT schema_version
    INTO v_schema_version
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_INSTALL_METADATA_MISSING';
  END IF;

  v_function_oid:=to_regprocedure('api.androiddb_v0_remote_dashboard(text)');
  IF v_function_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_REMOTE_DASHBOARD_MISSING';
  END IF;

  v_definition:=pg_get_functiondef(v_function_oid);

  IF v_schema_version='androiddb_v0_037_public_pc_session_estimate' THEN
    IF position('public_session_estimate' IN v_definition)=0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_037_METADATA_WITHOUT_FUNCTION_PATCH';
    END IF;
    RAISE NOTICE 'Public PC session estimate 037 already applied; no changes made.';
    RETURN;
  END IF;

  IF v_schema_version<>'androiddb_v0_036_coin_native_rp10' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_REQUIRES_036 (found %)',v_schema_version;
  END IF;

  IF NOT EXISTS(
    SELECT 1
    FROM androiddb_v0.coin_unit_config
    WHERE singleton IS TRUE AND coin_scale=1 AND coin_price_rupiah=10
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_NATIVE_COIN_CONFIG_MISMATCH';
  END IF;

  IF position('public_session_estimate' IN v_definition)>0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_FUNCTION_PATCH_WITHOUT_037_METADATA';
  END IF;

  -- Use the same database timestamp for all PC estimates and the dashboard response.
  IF position('  unit_scale integer;' IN v_definition)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_UNIT_SCALE_DECLARATION_NOT_FOUND';
  END IF;
  v_rewritten:=replace(
    v_definition,
    '  unit_scale integer;',
    '  unit_scale integer;
  v_public_estimate_now timestamptz := clock_timestamp();'
  );

  -- Append exactly three informational fields to each PC row.
  -- CONNECTED status and StarDesk Host ACTIVE state are both mandatory.
  -- The query is scoped to the same organization and exact Agent/PC mapping.
  IF position(
    $$'active_session',coalesce(d.stardesk_session_state,'unknown')='active'$$
    IN v_rewritten
  )=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_HOST_JSON_ANCHOR_NOT_FOUND';
  END IF;

  v_rewritten:=replace(
    v_rewritten,
    $$'active_session',coalesce(d.stardesk_session_state,'unknown')='active'$$,
    $$'active_session',coalesce(d.stardesk_session_state,'unknown')='active',
    'public_session_estimate',(
      SELECT jsonb_build_object(
        'remaining_coins',estimate.remaining_coins,
        'remaining_seconds',estimate.remaining_seconds,
        'finish_at',v_public_estimate_now+make_interval(secs=>estimate.remaining_seconds::double precision)
      )
      FROM androiddb_v0.coin_rental_sessions s
      CROSS JOIN LATERAL (
        SELECT coalesce(sum(l.remaining_coins),0)::numeric AS available_coins
        FROM androiddb_v0.coin_wallets estimate_wallet
        JOIN androiddb_v0.coin_lots l ON l.wallet_id=estimate_wallet.id
        WHERE estimate_wallet.rental_account_id=s.rental_account_id
          AND l.expires_at>v_public_estimate_now
          AND l.remaining_coins>0
      ) wallet
      CROSS JOIN LATERAL (
        SELECT greatest(
          0::numeric,
          wallet.available_coins-round(
            s.hourly_coin_units::numeric*
              greatest(0::numeric,extract(epoch FROM (v_public_estimate_now-s.last_billed_at)))/3600,
            8
          )
        ) AS remaining_coins
      ) projected
      CROSS JOIN LATERAL (
        SELECT
          projected.remaining_coins,
          ceil(projected.remaining_coins*3600/s.hourly_coin_units)::bigint AS remaining_seconds
      ) estimate
      WHERE s.org_id=pc.org_id
        AND s.rental_pc_id=pc.id
        AND s.agent_device_id=d.id
        AND s.status='connected'
        AND s.last_billed_at IS NOT NULL
        AND s.hourly_coin_units>0
        AND coalesce(d.stardesk_session_state,'unknown')='active'
      ORDER BY s.connected_at DESC NULLS LAST,s.requested_at DESC
      LIMIT 1
    )$$
  );

  -- Keep finish_at and the dashboard server_time on the exact same server clock.
  IF position(
    $$'coin_unit_scale',unit_scale,'server_time',clock_timestamp()$$
    IN v_rewritten
  )=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_SERVER_TIME_ANCHOR_NOT_FOUND';
  END IF;
  v_rewritten:=replace(
    v_rewritten,
    $$'coin_unit_scale',unit_scale,'server_time',clock_timestamp()$$,
    $$'coin_unit_scale',unit_scale,'server_time',v_public_estimate_now$$
  );

  IF v_rewritten=v_definition
     OR position('public_session_estimate' IN v_rewritten)=0
     OR position('remaining_coins' IN v_rewritten)=0
     OR position('remaining_seconds' IN v_rewritten)=0
     OR position('finish_at' IN v_rewritten)=0
     OR position('v_public_estimate_now' IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_PATCH_INCOMPLETE';
  END IF;

  EXECUTE v_rewritten;

  UPDATE private.stardesk_custom_install_meta
  SET schema_version='androiddb_v0_037_public_pc_session_estimate',
      source_ref='PUBLIC_PC_SESSION_ESTIMATE_037'
  WHERE singleton IS TRUE
    AND runtime_role='stardesk_v0_runtime'
    AND api_login_role='stardesk_v0_login';
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_METADATA_UPDATE_FAILED';
  END IF;

  v_definition:=pg_get_functiondef(v_function_oid);
  IF position('public_session_estimate' IN v_definition)=0
     OR position('remaining_coins' IN v_definition)=0
     OR position('remaining_seconds' IN v_definition)=0
     OR position('finish_at' IN v_definition)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_POSTCHECK_FAILED';
  END IF;
END;
$public_pc_estimate$;

COMMIT;
