\\set ON_ERROR_STOP on

DO $coin_expiry_policy_063_smoke$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_policy jsonb;
  v_order jsonb;
  v_repeat jsonb;
  v_amounts bigint[]:=ARRAY[1000,5000,6000,10000,11000,20000,21000,30000,31000,40000,41000,50000,10000000];
  v_expected integer[]:=ARRAY[3,3,5,5,7,7,15,15,21,21,28,28,28];
  v_i integer;
  v_lots_before bigint;
  v_lots_after bigint;
  v_key text;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.client_token IS NULL OR f.account_id IS NULL OR f.wallet_id IS NULL THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_FIXTURE_INCOMPLETE';
  END IF;

  v_policy:=api.androiddb_v0_remote_coin_expiry_policy(f.client_token);
  IF coalesce((v_policy->>'ok')::boolean,false) IS NOT TRUE
     OR v_policy->>'policy_version'<>'coin-expiry-policy-063'
     OR (v_policy->>'day_5000')::integer<>3
     OR (v_policy->>'day_10000')::integer<>5
     OR (v_policy->>'day_20000')::integer<>7
     OR (v_policy->>'day_30000')::integer<>15
     OR (v_policy->>'day_40000')::integer<>21
     OR (v_policy->>'day_over_40000')::integer<>28
     OR (v_policy->>'max_days')::integer<>28 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_DEFAULT_READ_FAILED:%',v_policy;
  END IF;

  SELECT count(*) INTO v_lots_before
  FROM androiddb_v0.coin_lots l
  JOIN androiddb_v0.coin_wallets w ON w.id=l.wallet_id
  WHERE w.rental_account_id=f.account_id;

  FOR v_i IN 1..array_length(v_amounts,1) LOOP
    v_key:='coin-expiry-063-'||v_i::text||'-'||replace(gen_random_uuid()::text,'-','');
    v_order:=api.androiddb_v0_remote_coin_create_topup(
      f.client_token,v_amounts[v_i],v_key
    );
    IF (v_order->>'expiry_days')::integer<>v_expected[v_i]
       OR v_order->>'expiry_policy_version'<>'coin-expiry-policy-063'
       OR (v_order->>'amount_rupiah')::bigint<>v_amounts[v_i] THEN
      RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_TIER_FAILED: amount %, expected %, order %',
        v_amounts[v_i],v_expected[v_i],v_order;
    END IF;

    -- A replay of the same idempotency key returns the original order and expiry,
    -- even if the editable policy is changed later.
    v_repeat:=api.androiddb_v0_remote_coin_create_topup(
      f.client_token,v_amounts[v_i],v_key
    );
    IF v_repeat->>'order_id' IS DISTINCT FROM v_order->>'order_id'
       OR (v_repeat->>'expiry_days')::integer<>v_expected[v_i] THEN
      RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_IDEMPOTENCY_FAILED:%',v_amounts[v_i];
    END IF;
  END LOOP;

  SELECT count(*) INTO v_lots_after
  FROM androiddb_v0.coin_lots l
  JOIN androiddb_v0.coin_wallets w ON w.id=l.wallet_id
  WHERE w.rental_account_id=f.account_id;

  IF v_lots_after<>v_lots_before THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_PENDING_ORDERS_MUST_NOT_CREATE_OR_REWRITE_LOTS';
  END IF;

  IF to_regprocedure('api.androiddb_v0_admin_coin_expiry_policy_get(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)') IS NULL
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_admin_coin_expiry_policy_get(text)','EXECUTE'
     )
     OR NOT has_function_privilege(
       'stardesk_v0_runtime',
       'api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)','EXECUTE'
     )
     OR has_table_privilege('stardesk_v0_runtime','androiddb_v0.coin_expiry_policy','SELECT') THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_ADMIN_RPC_SECURITY_FAILED';
  END IF;

  IF position('COIN_EXPIRY_POLICY_INVALID_DAYS' IN pg_get_functiondef(
       'api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)'::regprocedure
     ))=0
     OR position('COIN_EXPIRY_POLICY_INVALID_ORDER' IN pg_get_functiondef(
       'api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)'::regprocedure
     ))=0 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_ADMIN_VALIDATION_MISSING';
  END IF;
END;
$coin_expiry_policy_063_smoke$;

\\echo 'PASS DB063: nominal tiers, server preview, actual top-up expiry_days, idempotency and Owner settings API guards verified.'
