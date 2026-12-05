-- StarDesk Custom 037: read-only public PC session estimate.
-- Adds only anonymized, per-PC Coin/time projection to Remote's existing dashboard RPC.
-- The estimate is visible to authenticated Remote clients inside the same organization.
-- No renter/account/session identifiers are added to the per-PC public estimate payload.
-- Does not alter wallet balances, Coin lots, billing, session state, or StarDesk/Agent flow.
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
    SELECT 1 FROM androiddb_v0.coin_unit_config
    WHERE singleton IS TRUE AND coin_scale=1 AND coin_price_rupiah=10
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_NATIVE_COIN_CONFIG_MISMATCH';
  END IF;

  IF position('public_session_estimate' IN v_definition)>0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_FUNCTION_ALREADY_PATCHED_WITHOUT_037_METADATA';
  END IF;

  v_rewritten:=v_definition;

  -- Anchor all estimates to one server timestamp returned by this dashboard response.
  IF position($needle$  unit_scale integer;$needle$ IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_UNIT_SCALE_DECLARATION_NOT_FOUND';
  END IF;
  v_rewritten:=replace(
    v_rewritten,
    $needle$  unit_scale integer;$needle$,
    $replacement$  unit_scale integer;
  v_now timestamptz := clock_timestamp();$replacement$
  );

  -- Add a nested allow-listed object to each PC row. Its only fields are:
  -- remaining Coin, remaining seconds, and estimated finish timestamp.
  -- The query is tenant-scoped, requires a confirmed CONNECTED + ACTIVE host,
  -- and reads only non-expired wallet lots for the session's rental account.
  IF position($needle$'active_session',coalesce(d.stardesk_session_state,'unknown')='active'$needle$ IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_HOST_JSON_ANCHOR_NOT_FOUND';
  END IF;
  v_rewritten:=replace(
    v_rewritten,
    $needle$'active_session',coalesce(d.stardesk_session_state,'unknown')='active'$needle$,
    $replacement$'active_session',coalesce(d.stardesk_session_state,'unknown')='active',
    'public_session_estimate',(
      SELECT jsonb_build_object(
        'remaining_coins',public_estimate.remaining_coins,
        'remaining_seconds',ceil(
          public_estimate.remaining_coins*3600/s.hourly_coin_units
        )::bigint,
        'finish_at',v_now+make_interval(secs=>(
          public_estimate.remaining_coins*3600/s.hourly_coin_units
        )::double precision)
      )
      FROM androiddb_v0.coin_rental_sessions s
      LEFT JOIN LATERAL (
        SELECT coalesce(sum(l.remaining_coins),0)::numeric AS valid_coins
        FROM androiddb_v0.coin_wallets w
        JOIN androiddb_v0.coin_lots l ON l.wallet_id=w.id
        WHERE w.rental_account_id=s.rental_account_id
          AND l.expires_at>v_now
          AND l.remaining_coins>0
      ) wallet ON TRUE
      CROSS JOIN LATERAL (
        SELECT greatest(
          0::numeric,
          wallet.valid_coins-round(
            s.hourly_coin_units::numeric*
              greatest(0::numeric,extract(epoch FROM (v_now-s.last_billed_at)))/3600,
            8
          )
        ) AS remaining_coins
      ) public_estimate
      WHERE s.org_id=pc.org_id
        AND s.rental_pc_id=pc.id
        AND s.status='connected'
        AND s.last_billed_at IS NOT NULL
        AND s.hourly_coin_units>0
        AND coalesce(d.stardesk_session_state,'unknown')='active'
      ORDER BY s.connected_at DESC NULLS LAST,s.requested_at DESC
      LIMIT 1
    )$replacement$
  );

  -- Keep the top-level server clock aligned with the estimate timestamps.
  IF position($needle$'coin_unit_scale',unit_scale,'server_time',clock_timestamp()$needle$ IN v_rewritten)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_PUBLIC_PC_ESTIMATE_SERVER_TIME_ANCHOR_NOT_FOUND';
  END IF;
  v_rewritten:=replace(
    v_rewritten,
    $needle$'coin_unit_scale',unit_scale,'server_time',clock_timestamp()$needle$,
    $replacement$'coin_unit_scale',unit_scale,'server_time',v_now$replacement$
  );

  IF v_rewritten=v_definition
     OR position('public_session_estimate' IN v_rewritten)=0
     OR position('remaining_coins' IN v_rewritten)=0
     OR position('remaining_seconds' IN v_rewritten)=0
     OR position('finish_at' IN v_rewritten)=0
     OR position($needle=0 THEN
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
server_time',v_now$needle$ IN v_rewritten)=0 THEN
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
