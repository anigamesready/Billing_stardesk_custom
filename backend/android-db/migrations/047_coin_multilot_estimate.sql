-- StarDesk Custom 047: fix Remote end-time projection across multiple unexpired Coin lots.
-- The wallet balance and the session meter are unchanged. Only the display-only
-- projected-end helper is corrected: consume each FIFO lot in sequence, then
-- continue to later lots instead of returning after the first usable lot.
BEGIN;

DO $coin_multilot_047$
DECLARE
  v_schema_version text;
  v_runtime_role text;
  v_login_role text;
  v_oid oid;
  v_definition text;
  v_compact text;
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
    RAISE EXCEPTION 'ANDROIDDB_V0_047_ROLE_BASELINE_MISMATCH';
  END IF;

  v_oid:=to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)');
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_047_PROJECTED_END_HELPER_MISSING';
  END IF;

  v_definition:=pg_get_functiondef(v_oid);
  v_compact:=regexp_replace(v_definition,'[[:space:]]+','','g');

  IF v_schema_version='androiddb_v0_047_coin_multilot_estimate' THEN
    IF position('v_cursor:=v_cursor+make_interval' IN v_compact)=0
       OR position('RETURNv_cursor+make_interval' IN v_compact)>0 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_047_MARKER_WITHOUT_MULTILOT_FIX';
    END IF;
    RAISE NOTICE 'StarDesk Custom 047 already applied; no changes made.';
    RETURN;
  END IF;

  IF v_schema_version<>'androiddb_v0_046_agent_pulse_request_batch' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_047_REQUIRES_DB_046 (found %)',v_schema_version;
  END IF;

  IF position('private.androiddb_v0_coin_projected_end_at' IN v_definition)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_047_PROJECTED_END_HELPER_DEFINITION_INVALID';
  END IF;

  CREATE OR REPLACE FUNCTION private.androiddb_v0_coin_projected_end_at(p_session_id uuid)
  RETURNS timestamptz
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'androiddb_v0','pg_catalog'
  AS $function$
  DECLARE
    s androiddb_v0.coin_rental_sessions%ROWTYPE;
    v_wallet_id uuid;
    v_now timestamptz:=clock_timestamp();
    v_unbilled numeric(28,8);
    v_available numeric(28,8);
    v_cursor timestamptz;
    lot_row record;
    v_seconds_to_expiry numeric;
    v_seconds_to_spend numeric;
  BEGIN
    SELECT * INTO s
    FROM androiddb_v0.coin_rental_sessions
    WHERE id=p_session_id;

    IF NOT FOUND OR s.status<>'connected'
       OR s.hourly_coin_units<=0 OR s.last_billed_at IS NULL THEN
      RETURN NULL;
    END IF;

    SELECT id INTO v_wallet_id
    FROM androiddb_v0.coin_wallets
    WHERE rental_account_id=s.rental_account_id;

    IF v_wallet_id IS NULL THEN
      RETURN v_now;
    END IF;

    SELECT coalesce(sum(l.remaining_coins),0)
    INTO v_available
    FROM androiddb_v0.coin_lots l
    WHERE l.wallet_id=v_wallet_id
      AND l.remaining_coins>0
      AND l.expires_at>v_now;

    IF v_available<=0 THEN
      RETURN v_now;
    END IF;

    v_unbilled:=round(
      s.hourly_coin_units::numeric
      *greatest(0,extract(epoch FROM (v_now-s.last_billed_at)))/3600,8
    );

    IF v_unbilled>=v_available THEN
      RETURN v_now;
    END IF;

    v_cursor:=v_now;

    FOR lot_row IN
      WITH ordered_lots AS (
        SELECT
          l.expires_at,
          l.remaining_coins,
          coalesce(
            sum(l.remaining_coins) OVER (
              ORDER BY l.expires_at,l.created_at,l.id
              ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
            ),0
          ) AS prior_remaining
        FROM androiddb_v0.coin_lots l
        WHERE l.wallet_id=v_wallet_id
          AND l.remaining_coins>0
          AND l.expires_at>v_now
      )
      SELECT
        expires_at,
        greatest(
          0,
          remaining_coins-greatest(0,v_unbilled-prior_remaining)
        ) AS remaining_after_unbilled
      FROM ordered_lots
      WHERE remaining_coins>greatest(0,v_unbilled-prior_remaining)
      ORDER BY expires_at,prior_remaining
    LOOP
      IF lot_row.remaining_after_unbilled<=0 THEN
        CONTINUE;
      END IF;

      v_seconds_to_expiry:=greatest(
        0,extract(epoch FROM (lot_row.expires_at-v_cursor))
      );

      IF v_seconds_to_expiry<=0 THEN
        CONTINUE;
      END IF;

      v_seconds_to_spend:=
        lot_row.remaining_after_unbilled*3600/s.hourly_coin_units::numeric;

      IF v_seconds_to_spend<=v_seconds_to_expiry THEN
        -- This lot is fully consumed before its own expiry. Advance the cursor
        -- and continue to the next FIFO lot instead of ending the projection.
        v_cursor:=v_cursor+
          make_interval(secs=>v_seconds_to_spend::double precision);
      ELSE
        -- Any unused remainder of this lot expires; later lots may still fund
        -- the rental, so continue the loop from this lot's expiry timestamp.
        v_cursor:=lot_row.expires_at;
      END IF;
    END LOOP;

    RETURN v_cursor;
  END;
  $function$;

  REVOKE ALL ON FUNCTION private.androiddb_v0_coin_projected_end_at(uuid)
    FROM PUBLIC,stardesk_v0_runtime;

  v_definition:=pg_get_functiondef(v_oid);
  v_compact:=regexp_replace(v_definition,'[[:space:]]+','','g');

  IF position('v_cursor:=v_cursor+make_interval' IN v_compact)=0
     OR position('RETURNv_cursor+make_interval' IN v_compact)>0
     OR position('v_cursor:=lot_row.expires_at' IN v_compact)=0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_047_POSTCHECK_FAILED';
  END IF;

  UPDATE private.stardesk_custom_install_meta
  SET schema_version='androiddb_v0_047_coin_multilot_estimate',
      source_ref='COIN_MULTILOT_ESTIMATE_047'
  WHERE singleton IS TRUE
    AND runtime_role='stardesk_v0_runtime'
    AND api_login_role='stardesk_v0_login'
    AND schema_version='androiddb_v0_046_agent_pulse_request_batch';
  GET DIAGNOSTICS v_rows=ROW_COUNT;

  IF v_rows<>1 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_047_SCHEMA_MARKER_UPDATE_FAILED';
  END IF;
END;
$coin_multilot_047$;

COMMIT;
