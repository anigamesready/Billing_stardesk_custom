-- StarDesk Custom DB061: rebase the multi-lot Coin end-time projection onto the current DB048/WOL_MULTI_PC_056 baseline.
-- This is display-only; the existing billing function continues to debit every eligible lot FIFO in one transaction.
-- Never physically merge/delete Coin lot rows: each lot retains its own expiry and ledger provenance.
BEGIN;

DO $coin_lot_061_preflight$
DECLARE
  v_schema text;
  v_source text;
  v_scale integer;
  v_price integer;
  v_charge_definition text;
BEGIN
  SELECT schema_version,source_ref INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE FOR UPDATE;

  SELECT coin_scale,coin_price_rupiah INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;

  IF v_schema<>'androiddb_v0_048_agent_pulse_request_batch'
     OR v_source<>'WOL_MULTI_PC_056'
     OR v_scale IS DISTINCT FROM 1 OR v_price IS DISTINCT FROM 10 THEN
    RAISE EXCEPTION
      'COIN_LOT_061_REQUIRES_DB048_WOL_MULTI_PC_056_NATIVE_COIN_BASELINE (schema %, source %, scale %, price %)',
      v_schema,v_source,v_scale,v_price;
  END IF;

  IF to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NULL
     OR to_regclass('androiddb_v0.coin_lots') IS NULL
     OR to_regclass('androiddb_v0.coin_wallets') IS NULL
     OR to_regclass('androiddb_v0.coin_rental_sessions') IS NULL THEN
    RAISE EXCEPTION 'COIN_LOT_061_REQUIRED_OBJECT_MISSING';
  END IF;

  -- The production debit remains the original server-owned FIFO loop.
  -- Fail closed if its essential order, locks, balance carry-over or exact-zero
  -- exhaustion condition has drifted from the reviewed contract.
  SELECT pg_get_functiondef(
    'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'::regprocedure
  ) INTO v_charge_definition;

  IF position('ORDER BY expires_at,created_at,id' IN v_charge_definition)=0
     OR position('FOR UPDATE' IN v_charge_definition)=0
     OR position('v_left:=v_charge;' IN v_charge_definition)=0
     OR position('v_left:=v_left-v_taken;' IN v_charge_definition)=0
     OR position('v_exhausted:=v_due>=v_available;' IN v_charge_definition)=0
     OR position('coin-session:' IN v_charge_definition)=0 THEN
    RAISE EXCEPTION 'COIN_LOT_061_EXISTING_FIFO_DEBIT_CONTRACT_MISMATCH';
  END IF;
END;
$coin_lot_061_preflight$;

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

  -- Whole wallet balance across every valid lot; not only the most recent lot.
  SELECT coalesce(sum(l.remaining_coins),0)
  INTO v_available
  FROM androiddb_v0.coin_lots l
  WHERE l.wallet_id=v_wallet_id
    AND l.remaining_coins>0
    AND l.expires_at>v_now;

  IF v_available<=0 THEN
    RETURN v_now;
  END IF;

  -- Account for elapsed usage not yet posted by the next billing tick.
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
      -- This lot is fully consumed before expiry. Advance the cursor and
      -- CONTINUE into the next lot instead of returning at this boundary.
      v_cursor:=v_cursor+
        make_interval(secs=>v_seconds_to_spend::double precision);
    ELSE
      -- The lot expires first. Its remaining balance is discarded and the
      -- next FIFO lot can only contribute from this expiry timestamp onward.
      v_cursor:=lot_row.expires_at;
    END IF;
  END LOOP;

  RETURN v_cursor;
END;
$function$;

DO $coin_lot_061_postflight$
DECLARE
  v_definition text;
  v_charge_definition text;
BEGIN
  SELECT pg_get_functiondef('private.androiddb_v0_coin_projected_end_at(uuid)'::regprocedure)
    INTO v_definition;
  IF position('v_cursor:=v_cursor+' IN v_definition)=0
     OR position('RETURN v_cursor+' IN v_definition)>0
     OR position('ORDER BY l.expires_at,l.created_at,l.id' IN v_definition)=0 THEN
    RAISE EXCEPTION 'COIN_LOT_061_PROJECTION_POSTFLIGHT_FAILED';
  END IF;
  COMMENT ON FUNCTION private.androiddb_v0_coin_projected_end_at(uuid)
    IS 'STAR_DESK_COIN_LOT_CONTINUITY_061';

  SELECT pg_get_functiondef(
    'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'::regprocedure
  ) INTO v_charge_definition;
  IF position('ORDER BY expires_at,created_at,id' IN v_charge_definition)=0
     OR position('v_left:=v_charge;' IN v_charge_definition)=0
     OR position('v_left:=v_left-v_taken;' IN v_charge_definition)=0
     OR position('v_exhausted:=v_due>=v_available;' IN v_charge_definition)=0 THEN
    RAISE EXCEPTION 'COIN_LOT_061_FIFO_DEBIT_POSTFLIGHT_FAILED';
  END IF;

  IF (SELECT schema_version||'|'||source_ref
      FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)
       <>'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056' THEN
    RAISE EXCEPTION 'COIN_LOT_061_CHANGED_SHARED_SCHEMA_MARKER';
  END IF;
END;
$coin_lot_061_postflight$;

COMMIT;
