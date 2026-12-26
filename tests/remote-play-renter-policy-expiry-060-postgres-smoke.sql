\\set ON_ERROR_STOP on

DO $remote_policy_and_expiry_060_smoke$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_status jsonb;
  v_ack jsonb;
  v_ack_repeat jsonb;
  v_order jsonb;
  v_error text;
  v_threshold integer;
  v_expected integer;
  v_baseline numeric(18,8);
  v_days integer;
  v_i integer:=0;
  v_thresholds integer[]:=ARRAY[
    1000,1001,2000,2001,3000,3001,4000,4001,5001,6001,7001,8000
  ];
  v_days_expected integer[]:=ARRAY[
    3,5,5,7,7,15,15,19,23,27,30,30
  ];
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.org_id IS NULL OR f.pc_id IS NULL OR f.account_id IS NULL
     OR f.client_id IS NULL OR f.wallet_id IS NULL OR f.lot_id IS NULL
     OR f.client_token IS NULL THEN
    RAISE EXCEPTION 'REMOTE_POLICY_EXPIRY_060_FIXTURE_INCOMPLETE';
  END IF;

  -- DB enforcement must block both entry points before the renter accepts.
  v_status:=api.androiddb_v0_remote_policy_status(
    f.client_token,'remote-play-renter-v2-20261226'
  );
  IF coalesce((v_status->>'accepted')::boolean,true) IS NOT FALSE THEN
    RAISE EXCEPTION 'REMOTE_POLICY_060_INITIAL_STATUS_NOT_PENDING:%',v_status;
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_remote_request_session(
      f.client_token,f.pc_id,'db060-unaccepted-play-request'
    );
    RAISE EXCEPTION 'REMOTE_POLICY_060_PLAY_GATE_DID_NOT_BLOCK';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_error=MESSAGE_TEXT;
    IF v_error<>'REMOTE_RENTER_POLICY_ACK_REQUIRED' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM api.androiddb_v0_remote_wol_power_on(
      f.client_token,f.pc_id,'db060-unaccepted-power-on'
    );
    RAISE EXCEPTION 'REMOTE_POLICY_060_POWER_GATE_DID_NOT_BLOCK';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_error=MESSAGE_TEXT;
    IF v_error<>'REMOTE_RENTER_POLICY_ACK_REQUIRED' THEN RAISE; END IF;
  END;

  -- Acceptance is per rental account/policy version, idempotent and auditable.
  v_ack:=api.androiddb_v0_remote_policy_acknowledge(
    f.client_token,'remote-play-renter-v2-20261226'
  );
  v_ack_repeat:=api.androiddb_v0_remote_policy_acknowledge(
    f.client_token,'remote-play-renter-v2-20261226'
  );
  v_status:=api.androiddb_v0_remote_policy_status(
    f.client_token,'remote-play-renter-v2-20261226'
  );
  IF coalesce((v_ack->>'accepted')::boolean,false) IS NOT TRUE
     OR coalesce((v_ack_repeat->>'already_accepted')::boolean,false) IS NOT TRUE
     OR coalesce((v_status->>'accepted')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'REMOTE_POLICY_060_ACKNOWLEDGEMENT_FAILED:% / % / %',
      v_ack,v_ack_repeat,v_status;
  END IF;

  IF (SELECT count(*) FROM androiddb_v0.audit_events
      WHERE event_name='remote_renter_policy_acknowledged'
        AND target_id=f.account_id::text)<>1 THEN
    RAISE EXCEPTION 'REMOTE_POLICY_060_ACK_AUDIT_NOT_IDEMPOTENT';
  END IF;

  IF position(
       'PERFORM private.androiddb_v0_require_remote_policy_ack(c.rental_account_id);'
       IN pg_get_functiondef('api.androiddb_v0_remote_request_session(text,uuid,text)'::regprocedure)
     )=0
     OR position(
       'PERFORM private.androiddb_v0_require_remote_policy_ack(c.rental_account_id);'
       IN pg_get_functiondef('api.androiddb_v0_remote_wol_power_on(text,uuid,text)'::regprocedure)
     )=0 THEN
    RAISE EXCEPTION 'REMOTE_POLICY_060_SERVER_GUARD_MISSING_FROM_ENTRYPOINTS';
  END IF;

  -- Test real top-up RPC outputs at each edge. Top-up amount is always 100 Coin;
  -- fixture lots provide the starting valid balance so both sides of each threshold are covered.
  FOR v_i IN 1..array_length(v_thresholds,1) LOOP
    v_threshold:=v_thresholds[v_i];
    v_expected:=v_days_expected[v_i];
    v_baseline:=v_threshold-100;

    UPDATE androiddb_v0.coin_lots
    SET remaining_coins=0
    WHERE wallet_id=f.wallet_id;

    UPDATE androiddb_v0.coin_lots
    SET original_coins=greatest(v_baseline,100),
        remaining_coins=v_baseline,
        expires_at=clock_timestamp()+interval '30 days'
    WHERE id=f.lot_id AND wallet_id=f.wallet_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'REMOTE_POLICY_060_FIXTURE_LOT_MISSING';
    END IF;

    UPDATE androiddb_v0.coin_wallets
    SET balance=v_baseline,updated_at=clock_timestamp()
    WHERE id=f.wallet_id;

    v_order:=api.androiddb_v0_remote_coin_create_topup(
      f.client_token,1000,'db060-expiry-edge-'||v_i::text
    );
    v_days:=coalesce((v_order->>'expiry_days')::integer,0);
    IF v_days<>v_expected THEN
      RAISE EXCEPTION 'REMOTE_COIN_EXPIRY_060_EDGE_FAILED: projected %, expected %, received %',
        v_threshold,v_expected,v_days;
    END IF;
  END LOOP;
END;
$remote_policy_and_expiry_060_smoke$;

\\echo 'PASS DB060: policy acknowledgement is server-enforced for PLAY and POWER ON, idempotently audited, and top-up expiry tiers are verified through the live SQL RPC.'
