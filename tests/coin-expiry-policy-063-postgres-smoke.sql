\set ON_ERROR_STOP on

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
  v_auth_id uuid:=gen_random_uuid();
  v_admin_id uuid;
  v_admin_token text:=encode(extensions.gen_random_bytes(32),'hex');
  v_refresh_token text:=encode(extensions.gen_random_bytes(32),'hex');
  v_custom jsonb;
  v_error text;
  v_refreshed_sessions integer:=0;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.client_token IS NULL OR f.account_id IS NULL OR f.wallet_id IS NULL THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_FIXTURE_INCOMPLETE';
  END IF;

  -- Other integration checks may intentionally age the disposable client session.
  -- Refresh only this CI fixture row so the test exercises DB063 authorization, not an expired fixture.
  INSERT INTO androiddb_v0.client_sessions(id,rental_account_id,token_hash,expires_at)
  VALUES(
    f.client_id,f.account_id,
    encode(extensions.digest(f.client_token,'sha256'),'hex'),
    clock_timestamp()+interval '1 hour'
  )
  ON CONFLICT(id) DO UPDATE SET
    rental_account_id=EXCLUDED.rental_account_id,
    token_hash=EXCLUDED.token_hash,
    expires_at=EXCLUDED.expires_at,
    revoked_at=NULL,
    last_seen_at=clock_timestamp();
  GET DIAGNOSTICS v_refreshed_sessions=ROW_COUNT;
  IF v_refreshed_sessions<>1 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_FIXTURE_SESSION_UPSERT_FAILED:%',v_refreshed_sessions;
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
       OR (v_order->>'amount_rupiah')::bigint<>v_amounts[v_i]
       OR abs((v_order->>'coin_amount')::numeric-(v_amounts[v_i]::numeric/10))>0.00000001
       OR (v_order->>'coin_unit_scale')::integer<>1
       OR (v_order->>'coin_price_rupiah')::integer<>10 THEN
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

  -- Use a disposable Owner identity to exercise the actual Admin setting RPC.
  INSERT INTO auth.users(id,email)
  VALUES(v_auth_id,'coin-expiry-063-'||replace(gen_random_uuid()::text,'-','')||'@ci.invalid');

  INSERT INTO public.admin_accounts(
    auth_user_id,username,role,org_id,status,display_name,must_change_password,password_hash
  ) VALUES(
    v_auth_id,'coin-expiry-063-'||replace(gen_random_uuid()::text,'-',''),
    'SUPER_ADMIN',f.org_id,'active','DB063 CI Owner',false,extensions.crypt('ci-only-password',extensions.gen_salt('bf'))
  ) RETURNING id INTO v_admin_id;

  INSERT INTO public.org_members(org_id,auth_user_id,role)
  VALUES(f.org_id,v_auth_id,'owner');

  INSERT INTO public.admin_local_sessions(
    admin_account_id,token_hash,expires_at,refresh_token_hash,refresh_expires_at
  ) VALUES(
    v_admin_id,encode(extensions.digest(v_admin_token,'sha256'),'hex'),
    clock_timestamp()+interval '1 hour',
    encode(extensions.digest(v_refresh_token,'sha256'),'hex'),
    clock_timestamp()+interval '1 day'
  );

  v_custom:=api.androiddb_v0_admin_coin_expiry_policy_set(
    v_admin_token,3,6,8,16,22,28
  );
  IF coalesce((v_custom->>'ok')::boolean,false) IS NOT TRUE
     OR (v_custom->>'day_10000')::integer<>6
     OR (v_custom->>'day_20000')::integer<>8
     OR (v_custom->>'max_days')::integer<>28 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_ADMIN_SAVE_FAILED:%',v_custom;
  END IF;

  v_policy:=api.androiddb_v0_remote_coin_expiry_policy(f.client_token);
  IF (v_policy->>'day_10000')::integer<>6
     OR (v_policy->>'day_20000')::integer<>8 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_REMOTE_DID_NOT_READ_ADMIN_SETTING:%',v_policy;
  END IF;

  v_key:='coin-expiry-063-custom-6000-'||replace(gen_random_uuid()::text,'-','');
  v_order:=api.androiddb_v0_remote_coin_create_topup(f.client_token,6000,v_key);
  IF (v_order->>'expiry_days')::integer<>6
     OR abs((v_order->>'coin_amount')::numeric-600)>0.00000001 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_CUSTOM_6000_DAYS_FAILED:%',v_order;
  END IF;

  v_key:='coin-expiry-063-custom-15000-'||replace(gen_random_uuid()::text,'-','');
  v_order:=api.androiddb_v0_remote_coin_create_topup(f.client_token,15000,v_key);
  IF (v_order->>'expiry_days')::integer<>8
     OR abs((v_order->>'coin_amount')::numeric-1500)>0.00000001 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_CUSTOM_15000_DAYS_FAILED:%',v_order;
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_admin_coin_expiry_policy_set(
      v_admin_token,3,5,7,15,21,29
    );
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_INVALID_DAY_WAS_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_error=MESSAGE_TEXT;
    IF v_error<>'COIN_EXPIRY_POLICY_INVALID_DAYS: each tier must be 3-28 days and the final tier must remain capped at 28 days' THEN
      RAISE;
    END IF;
  END;

  -- Restore the production defaults after testing the editable Admin setting.
  PERFORM api.androiddb_v0_admin_coin_expiry_policy_set(
    v_admin_token,3,5,7,15,21,28
  );
  v_policy:=api.androiddb_v0_remote_coin_expiry_policy(f.client_token);
  IF (v_policy->>'day_5000')::integer<>3
     OR (v_policy->>'day_10000')::integer<>5
     OR (v_policy->>'day_20000')::integer<>7
     OR (v_policy->>'day_30000')::integer<>15
     OR (v_policy->>'day_40000')::integer<>21
     OR (v_policy->>'day_over_40000')::integer<>28 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_RESTORE_DEFAULT_FAILED:%',v_policy;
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

\echo 'PASS DB063: nominal tiers, server preview, actual top-up expiry_days, idempotency and Owner settings API guards verified.'
