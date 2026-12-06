-- StarDesk Custom Remote 045: anonymized public Coin and finish estimate for DB 044.
-- Reuses the FIFO/lot-expiry-aware projection from migration 040 and the existing Remote RPC.
-- Keeps schema_version at 044 so the currently deployed Admin 0.5.2 / DB 044 updater
-- remains compatible; source_ref records this additive Remote-only capability.
BEGIN;

DO $preflight$
DECLARE
  v_schema text;
  v_source text;
  v_scale integer;
  v_price integer;
  v_dashboard oid;
  v_definition text;
BEGIN
  SELECT schema_version,source_ref
    INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;

  SELECT coin_scale,coin_price_rupiah
    INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE;

  IF v_schema<>'androiddb_v0_044_admin_daily_rental_pc_schedule'
     OR v_scale<>1 OR v_price<>10 THEN
    RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_REQUIRES_DB_044_NATIVE_COIN (schema %, scale %, price %)',
      v_schema,v_scale,v_price;
  END IF;

  v_dashboard:=to_regprocedure('api.androiddb_v0_remote_dashboard(text)');
  IF v_dashboard IS NULL
     OR to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NULL THEN
    RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_REQUIRED_040_FUNCTION_MISSING';
  END IF;

  v_definition:=pg_get_functiondef(v_dashboard);
  IF v_source='REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045' THEN
    IF position('public_session_estimate' IN v_definition)=0 THEN
      RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_MARKER_WITHOUT_RPC_PATCH';
    END IF;
    RAISE NOTICE 'Remote public PC estimate 045 already applied; no changes needed.';
  ELSIF v_source<>'ADMIN_DAILY_RENTAL_PC_SCHEDULE_044' THEN
    RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_UNEXPECTED_044_SOURCE_REF (found %)',v_source;
  ELSIF position('public_session_estimate' IN v_definition)>0 THEN
    RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_RPC_PATCH_WITHOUT_SOURCE_MARKER';
  END IF;
END;
$preflight$;

CREATE OR REPLACE FUNCTION private.androiddb_v0_public_pc_session_estimate(
  p_session_id uuid,
  p_estimate_now timestamptz
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  v_wallet_coins numeric(28,8);
  v_unbilled_coins numeric(28,8);
  v_remaining_coins numeric(28,8);
  v_finish_at timestamptz;
  v_remaining_seconds bigint;
  v_now timestamptz:=coalesce(p_estimate_now,clock_timestamp());
BEGIN
  SELECT session_row.* INTO s
  FROM androiddb_v0.coin_rental_sessions session_row
  JOIN androiddb_v0.rental_pcs pc
    ON pc.id=session_row.rental_pc_id
   AND pc.org_id=session_row.org_id
  JOIN androiddb_v0.agent_devices d
    ON d.id=session_row.agent_device_id
   AND d.rental_pc_id=pc.id
   AND d.org_id=pc.org_id
  WHERE session_row.id=p_session_id
    AND session_row.status='connected'
    AND session_row.last_billed_at IS NOT NULL
    AND session_row.hourly_coin_units>0
    AND coalesce(d.stardesk_session_state,'unknown')='active';

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  SELECT coalesce(sum(l.remaining_coins),0)::numeric
    INTO v_wallet_coins
  FROM androiddb_v0.coin_wallets w
  JOIN androiddb_v0.coin_lots l ON l.wallet_id=w.id
  WHERE w.rental_account_id=s.rental_account_id
    AND l.expires_at>v_now
    AND l.remaining_coins>0;

  v_unbilled_coins:=round(
    s.hourly_coin_units::numeric
      *greatest(0,extract(epoch FROM (v_now-s.last_billed_at)))/3600,
    8
  );
  v_remaining_coins:=greatest(0::numeric,v_wallet_coins-v_unbilled_coins);

  -- Use the same established FIFO/expiry-aware finish projection as Admin 044.
  v_finish_at:=private.androiddb_v0_coin_projected_end_at(s.id);
  IF v_finish_at IS NULL THEN
    RETURN NULL;
  END IF;
  v_remaining_seconds:=greatest(
    0::numeric,
    ceil(extract(epoch FROM (v_finish_at-v_now)))
  )::bigint;

  -- Deliberately limited public contract: no renter, account, PC, Agent or session identifiers.
  RETURN jsonb_build_object(
    'remaining_coins',v_remaining_coins,
    'remaining_seconds',v_remaining_seconds,
    'finish_at',v_finish_at
  );
END;
$function$;

REVOKE ALL ON FUNCTION private.androiddb_v0_public_pc_session_estimate(uuid,timestamptz)
  FROM PUBLIC,stardesk_v0_runtime;

DO $remote_public_projection$
DECLARE
  v_oid oid;
  v_dashboard_owner text;
  v_definition text;
  v_rewritten text;
  v_old text;
  v_new text;
BEGIN
  v_oid:=to_regprocedure('api.androiddb_v0_remote_dashboard(text)');
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_DASHBOARD_MISSING';
  END IF;

  SELECT r.rolname INTO v_dashboard_owner
  FROM pg_proc p
  JOIN pg_roles r ON r.oid=p.proowner
  WHERE p.oid=v_oid;
  IF v_dashboard_owner IS NULL THEN
    RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_DASHBOARD_OWNER_MISSING';
  END IF;

  -- Execute the helper only as the existing dashboard SECURITY DEFINER owner.
  EXECUTE format(
    'ALTER FUNCTION private.androiddb_v0_public_pc_session_estimate(uuid,timestamptz) OWNER TO %I',
    v_dashboard_owner
  );
  EXECUTE format(
    'GRANT EXECUTE ON FUNCTION private.androiddb_v0_public_pc_session_estimate(uuid,timestamptz) TO %I',
    v_dashboard_owner
  );
  EXECUTE format(
    'GRANT EXECUTE ON FUNCTION private.androiddb_v0_coin_projected_end_at(uuid) TO %I',
    v_dashboard_owner
  );

  v_definition:=pg_get_functiondef(v_oid);
  IF position('public_session_estimate' IN v_definition)=0 THEN
    IF position('  unit_scale integer;' IN v_definition)=0 THEN
      RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_UNIT_SCALE_ANCHOR_MISSING';
    END IF;
    v_rewritten:=replace(
      v_definition,
      '  unit_scale integer;',
      '  unit_scale integer;
  v_public_estimate_now timestamptz := clock_timestamp();'
    );

    v_old:=$needle$'active_session_projected_end_at',CASE
      WHEN active_pc_session.status='connected'
        THEN private.androiddb_v0_coin_projected_end_at(active_pc_session.id)
      ELSE NULL END,$needle$;
    v_new:=$replacement$'active_session_projected_end_at',CASE WHEN active_pc_session.status='connected'
          THEN private.androiddb_v0_coin_projected_end_at(active_pc_session.id)
        ELSE NULL END,
        'public_session_estimate',CASE
          WHEN active_pc_session.status='connected'
          THEN private.androiddb_v0_public_pc_session_estimate(active_pc_session.id,v_public_estimate_now)
          ELSE NULL END,$replacement$;
    IF position(v_old IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_HOST_JSON_ANCHOR_MISSING';
    END IF;
    v_rewritten:=replace(v_rewritten,v_old,v_new);

    v_old:=$needle$'coin_unit_scale',unit_scale,'server_time',clock_timestamp()$needle$;
    IF position(v_old IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_SERVER_CLOCK_ANCHOR_MISSING';
    END IF;
    v_rewritten:=replace(
      v_rewritten,
      v_old,
      $replacement$'coin_unit_scale',unit_scale,'server_time',v_public_estimate_now$replacement$
    );

    IF v_rewritten=v_definition
       OR position('public_session_estimate' IN v_rewritten)=0
       OR position('v_public_estimate_now' IN v_rewritten)=0 THEN
      RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_DASHBOARD_PATCH_INCOMPLETE';
    END IF;
    EXECUTE v_rewritten;
  END IF;

  IF position(
    'public_session_estimate',
    pg_get_functiondef(v_oid)
  )=0 THEN
    RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_DASHBOARD_POSTCHECK_FAILED';
  END IF;
END;
$remote_public_projection$;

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

DO $postflight$
DECLARE
  v_source text;
  v_schema text;
BEGIN
  SELECT schema_version,source_ref INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;
  IF v_schema<>'androiddb_v0_044_admin_daily_rental_pc_schedule'
     OR v_source<>'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'
     OR to_regprocedure('private.androiddb_v0_public_pc_session_estimate(uuid,timestamptz)') IS NULL
     OR position(
       'public_session_estimate',
       pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure)
     )=0 THEN
    RAISE EXCEPTION 'REMOTE_PUBLIC_PC_ESTIMATE_045_POSTCHECK_FAILED';
  END IF;
END;
$postflight$;

COMMIT;
