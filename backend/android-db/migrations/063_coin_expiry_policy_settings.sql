-- StarDesk Custom DB063: editable top-up expiry policy for Remote Play.
-- One-time additive schema. Future tier/day changes are made through the Owner Admin APK.
-- Existing top-up orders, Coin lots, ledger rows, wallets and sessions are never rewritten.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

DO $coin_expiry_policy_063_preflight$
DECLARE
  v_scale integer;
  v_price integer;
  v_missing text[];
BEGIN
  SELECT array_agg(item.name ORDER BY item.name) INTO v_missing
  FROM (VALUES
    ('androiddb_v0.coin_topup_orders',to_regclass('androiddb_v0.coin_topup_orders') IS NOT NULL),
    ('androiddb_v0.coin_wallets',to_regclass('androiddb_v0.coin_wallets') IS NOT NULL),
    ('androiddb_v0.coin_lots',to_regclass('androiddb_v0.coin_lots') IS NOT NULL),
    ('androiddb_v0.audit_events',to_regclass('androiddb_v0.audit_events') IS NOT NULL),
    ('public.admin_accounts',to_regclass('public.admin_accounts') IS NOT NULL),
    ('public.org_members',to_regclass('public.org_members') IS NOT NULL),
    ('private.androiddb_v0_get_client(text)',to_regprocedure('private.androiddb_v0_get_client(text)') IS NOT NULL),
    ('private.androiddb_v0_expire_wallet(uuid)',to_regprocedure('private.androiddb_v0_expire_wallet(uuid)') IS NOT NULL),
    ('private.androiddb_v0_require_admin(text)',to_regprocedure('private.androiddb_v0_require_admin(text)') IS NOT NULL),
    ('api.androiddb_v0_remote_coin_create_topup(text,bigint,text)',to_regprocedure('api.androiddb_v0_remote_coin_create_topup(text,bigint,text)') IS NOT NULL)
  ) AS item(name,exists_ok)
  WHERE NOT item.exists_ok;

  IF cardinality(coalesce(v_missing,ARRAY[]::text[]))>0 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_REQUIRED_OBJECT_MISSING:%',
      array_to_string(v_missing,',');
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM pg_attribute
       WHERE attrelid='public.admin_accounts'::regclass
         AND attname='role' AND NOT attisdropped
     )
     OR NOT EXISTS (
       SELECT 1 FROM pg_attribute
       WHERE attrelid='public.admin_accounts'::regclass
         AND attname='auth_user_id' AND NOT attisdropped
     )
     OR NOT EXISTS (
       SELECT 1 FROM pg_attribute
       WHERE attrelid='public.admin_accounts'::regclass
         AND attname='org_id' AND NOT attisdropped
     )
     OR NOT EXISTS (
       SELECT 1 FROM pg_attribute
       WHERE attrelid='public.org_members'::regclass
         AND attname='role' AND NOT attisdropped
     ) THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_OWNER_SCHEMA_MISSING';
  END IF;

  SELECT coin_scale,coin_price_rupiah INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE;
  IF v_scale IS DISTINCT FROM 1 OR v_price IS DISTINCT FROM 10 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_REQUIRES_NATIVE_COIN_RP10_BASELINE';
  END IF;
END;
$coin_expiry_policy_063_preflight$;

CREATE TABLE IF NOT EXISTS androiddb_v0.coin_expiry_policy (
  singleton boolean PRIMARY KEY DEFAULT TRUE CHECK(singleton IS TRUE),
  day_5000 smallint NOT NULL DEFAULT 3 CHECK(day_5000 BETWEEN 3 AND 28),
  day_10000 smallint NOT NULL DEFAULT 5 CHECK(day_10000 BETWEEN 3 AND 28),
  day_20000 smallint NOT NULL DEFAULT 7 CHECK(day_20000 BETWEEN 3 AND 28),
  day_30000 smallint NOT NULL DEFAULT 15 CHECK(day_30000 BETWEEN 3 AND 28),
  day_40000 smallint NOT NULL DEFAULT 21 CHECK(day_40000 BETWEEN 3 AND 28),
  day_over_40000 smallint NOT NULL DEFAULT 28 CHECK(day_over_40000 BETWEEN 3 AND 28),
  max_days smallint NOT NULL DEFAULT 28 CHECK(max_days=28),
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT coin_expiry_policy_063_monotonic_ck CHECK(
    day_5000<=day_10000
    AND day_10000<=day_20000
    AND day_20000<=day_30000
    AND day_30000<=day_40000
    AND day_40000<=day_over_40000
  )
);

INSERT INTO androiddb_v0.coin_expiry_policy(singleton)
VALUES(TRUE)
ON CONFLICT(singleton) DO NOTHING;

ALTER TABLE androiddb_v0.coin_expiry_policy ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE androiddb_v0.coin_expiry_policy FROM PUBLIC;
REVOKE ALL ON TABLE androiddb_v0.coin_expiry_policy
  FROM stardesk_v0_runtime,stardesk_v0_login;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_coin_expiry_policy_get(
  p_session_token text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  p androiddb_v0.coin_expiry_policy%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF lower(coalesce(a.role,'')) NOT IN ('super_admin','owner') THEN
    RAISE EXCEPTION 'OWNER_ONLY';
  END IF;

  SELECT * INTO p FROM androiddb_v0.coin_expiry_policy WHERE singleton IS TRUE;
  IF NOT FOUND THEN RAISE EXCEPTION 'COIN_EXPIRY_POLICY_NOT_CONFIGURED'; END IF;

  RETURN jsonb_build_object(
    'ok',true,
    'policy_version','coin-expiry-policy-063',
    'tiers',jsonb_build_array(
      jsonb_build_object('max_amount_rupiah',5000,'expiry_days',p.day_5000),
      jsonb_build_object('max_amount_rupiah',10000,'expiry_days',p.day_10000),
      jsonb_build_object('max_amount_rupiah',20000,'expiry_days',p.day_20000),
      jsonb_build_object('max_amount_rupiah',30000,'expiry_days',p.day_30000),
      jsonb_build_object('max_amount_rupiah',40000,'expiry_days',p.day_40000),
      jsonb_build_object('max_amount_rupiah',NULL,'expiry_days',p.day_over_40000)
    ),
    'day_5000',p.day_5000,
    'day_10000',p.day_10000,
    'day_20000',p.day_20000,
    'day_30000',p.day_30000,
    'day_40000',p.day_40000,
    'day_over_40000',p.day_over_40000,
    'max_days',p.max_days,
    'updated_at',p.updated_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_coin_expiry_policy_set(
  p_session_token text,
  p_day_5000 integer,
  p_day_10000 integer,
  p_day_20000 integer,
  p_day_30000 integer,
  p_day_40000 integer,
  p_day_over_40000 integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  old_policy androiddb_v0.coin_expiry_policy%ROWTYPE;
  new_policy androiddb_v0.coin_expiry_policy%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF lower(coalesce(a.role,'')) NOT IN ('super_admin','owner') THEN
    RAISE EXCEPTION 'OWNER_ONLY';
  END IF;

  IF p_day_5000 NOT BETWEEN 3 AND 28
     OR p_day_10000 NOT BETWEEN 3 AND 28
     OR p_day_20000 NOT BETWEEN 3 AND 28
     OR p_day_30000 NOT BETWEEN 3 AND 28
     OR p_day_40000 NOT BETWEEN 3 AND 28
     OR p_day_over_40000 IS DISTINCT FROM 28 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_INVALID_DAYS: each tier must be 3-28 days and the final tier must remain capped at 28 days';
  END IF;
  IF p_day_5000>p_day_10000 OR p_day_10000>p_day_20000
     OR p_day_20000>p_day_30000 OR p_day_30000>p_day_40000
     OR p_day_40000>p_day_over_40000 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_INVALID_ORDER: expiry days must not decrease at higher top-up tiers';
  END IF;

  SELECT * INTO old_policy
  FROM androiddb_v0.coin_expiry_policy
  WHERE singleton IS TRUE
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'COIN_EXPIRY_POLICY_NOT_CONFIGURED'; END IF;

  UPDATE androiddb_v0.coin_expiry_policy
  SET day_5000=p_day_5000,
      day_10000=p_day_10000,
      day_20000=p_day_20000,
      day_30000=p_day_30000,
      day_40000=p_day_40000,
      day_over_40000=p_day_over_40000,
      max_days=28,
      updated_by=a.auth_user_id,
      updated_at=clock_timestamp()
  WHERE singleton IS TRUE
  RETURNING * INTO new_policy;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES(
    a.org_id,'admin',a.auth_user_id::text,'coin_expiry_policy_updated','singleton',
    jsonb_build_object(
      'policy_version','coin-expiry-policy-063',
      'old',jsonb_build_object(
        'day_5000',old_policy.day_5000,
        'day_10000',old_policy.day_10000,
        'day_20000',old_policy.day_20000,
        'day_30000',old_policy.day_30000,
        'day_40000',old_policy.day_40000,
        'day_over_40000',old_policy.day_over_40000
      ),
      'new',jsonb_build_object(
        'day_5000',new_policy.day_5000,
        'day_10000',new_policy.day_10000,
        'day_20000',new_policy.day_20000,
        'day_30000',new_policy.day_30000,
        'day_40000',new_policy.day_40000,
        'day_over_40000',new_policy.day_over_40000
      ),
      'max_days',28,
      'effective_for_new_topups_only',true,
      'existing_orders_and_lots_unchanged',true
    )
  );

  RETURN jsonb_build_object(
    'ok',true,
    'policy_version','coin-expiry-policy-063',
    'day_5000',new_policy.day_5000,
    'day_10000',new_policy.day_10000,
    'day_20000',new_policy.day_20000,
    'day_30000',new_policy.day_30000,
    'day_40000',new_policy.day_40000,
    'day_over_40000',new_policy.day_over_40000,
    'max_days',new_policy.max_days,
    'updated_at',new_policy.updated_at,
    'effective_for_new_topups_only',true
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_coin_expiry_policy(
  p_session_token text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  p androiddb_v0.coin_expiry_policy%ROWTYPE;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT * INTO p FROM androiddb_v0.coin_expiry_policy WHERE singleton IS TRUE;
  IF NOT FOUND THEN RAISE EXCEPTION 'COIN_EXPIRY_POLICY_NOT_CONFIGURED'; END IF;

  RETURN jsonb_build_object(
    'ok',true,
    'policy_version','coin-expiry-policy-063',
    'tiers',jsonb_build_array(
      jsonb_build_object('max_amount_rupiah',5000,'expiry_days',p.day_5000),
      jsonb_build_object('max_amount_rupiah',10000,'expiry_days',p.day_10000),
      jsonb_build_object('max_amount_rupiah',20000,'expiry_days',p.day_20000),
      jsonb_build_object('max_amount_rupiah',30000,'expiry_days',p.day_30000),
      jsonb_build_object('max_amount_rupiah',40000,'expiry_days',p.day_40000),
      jsonb_build_object('max_amount_rupiah',NULL,'expiry_days',p.day_over_40000)
    ),
    'day_5000',p.day_5000,
    'day_10000',p.day_10000,
    'day_20000',p.day_20000,
    'day_30000',p.day_30000,
    'day_40000',p.day_40000,
    'day_over_40000',p.day_over_40000,
    'max_days',p.max_days,
    'server_time',clock_timestamp()
  );
END;
$function$;

-- Replace only the top-up creation RPC's expiry decision. Coin conversion,
-- wallet expiry, locking, idempotency, order creation and returned fields remain.
CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_coin_create_topup(
  p_session_token text,p_amount_rupiah bigint,p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  o androiddb_v0.coin_topup_orders%ROWTYPE;
  p androiddb_v0.coin_expiry_policy%ROWTYPE;
  current_balance numeric(18,8);
  coins numeric(18,8);
  days integer;
  unit_scale integer;
  v_coin_price_rupiah integer;
  v_order_inserted boolean:=false;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT cfg.coin_scale,cfg.coin_price_rupiah INTO unit_scale,v_coin_price_rupiah
  FROM androiddb_v0.coin_unit_config AS cfg WHERE cfg.singleton IS TRUE;
  IF unit_scale IS DISTINCT FROM 1 OR v_coin_price_rupiah IS DISTINCT FROM 10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_DENOMINATION_NOT_READY';
  END IF;

  SELECT * INTO r FROM androiddb_v0.rental_accounts WHERE id=c.rental_account_id;
  IF p_amount_rupiah<1000 OR p_amount_rupiah>10000000 OR p_amount_rupiah%1000<>0
     OR length(coalesce(p_idempotency_key,'')) NOT BETWEEN 8 AND 128 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_TOPUP_INVALID';
  END IF;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
  VALUES(r.id) ON CONFLICT DO NOTHING;
  SELECT * INTO w
  FROM androiddb_v0.coin_wallets
  WHERE rental_account_id=r.id
  FOR UPDATE;
  current_balance:=private.androiddb_v0_expire_wallet(w.id);

  SELECT * INTO p
  FROM androiddb_v0.coin_expiry_policy
  WHERE singleton IS TRUE;
  IF NOT FOUND THEN RAISE EXCEPTION 'COIN_EXPIRY_POLICY_NOT_CONFIGURED'; END IF;

  -- Expiry is based on this top-up's rupiah amount, never on the combined
  -- wallet balance. Each approved top-up remains its own independently expiring lot.
  days:=CASE
    WHEN p_amount_rupiah<=5000 THEN p.day_5000
    WHEN p_amount_rupiah<=10000 THEN p.day_10000
    WHEN p_amount_rupiah<=20000 THEN p.day_20000
    WHEN p_amount_rupiah<=30000 THEN p.day_30000
    WHEN p_amount_rupiah<=40000 THEN p.day_40000
    ELSE p.day_over_40000
  END;
  IF days<3 OR days>28 THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_INVALID_ACTIVE_VALUE';
  END IF;

  -- Preserve the installed native-Coin conversion exactly as it was before DB063.
  -- DB036 native Coin contract: Rp10 = 1 Coin (scale=1); do not reuse the DB026 x100 conversion.
  coins:=round(p_amount_rupiah::numeric*unit_scale/v_coin_price_rupiah,8);

  INSERT INTO androiddb_v0.coin_topup_orders(
    rental_account_id,amount_rupiah,coin_amount,expiry_days,idempotency_key
  ) VALUES(r.id,p_amount_rupiah,coins,days,p_idempotency_key)
  ON CONFLICT(rental_account_id,idempotency_key) DO NOTHING
  RETURNING * INTO o;
  v_order_inserted:=FOUND;
  IF NOT v_order_inserted THEN
    SELECT * INTO o FROM androiddb_v0.coin_topup_orders
    WHERE rental_account_id=r.id AND idempotency_key=p_idempotency_key;
    IF o.id IS NULL OR o.amount_rupiah<>p_amount_rupiah THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_IDEMPOTENCY_CONFLICT';
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'ok',true,
    'order_id',o.id,
    'amount_rupiah',o.amount_rupiah,
    'coin_amount',o.coin_amount,
    'expiry_days',o.expiry_days,
    'expiry_policy_version','coin-expiry-policy-063',
    'idempotent',NOT v_order_inserted,
    'policy_applied_to_order',v_order_inserted,
    'status',o.status,
    'expires_at',o.expires_at,
    'payment_method',o.payment_method,
    'wallet_balance',current_balance,
    'coin_unit_scale',unit_scale,
    'coin_price_rupiah',v_coin_price_rupiah
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_coin_expiry_policy_get(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_remote_coin_expiry_policy(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_coin_expiry_policy_get(text)
  TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)
  TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_coin_expiry_policy(text)
  TO stardesk_v0_runtime,stardesk_v0_login;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_coin_create_topup(text,bigint,text)
  TO stardesk_v0_runtime;

COMMENT ON FUNCTION api.androiddb_v0_admin_coin_expiry_policy_get(text)
  IS 'STAR_DESK_COIN_EXPIRY_POLICY_ADMIN_GET_063';
COMMENT ON FUNCTION api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)
  IS 'STAR_DESK_COIN_EXPIRY_POLICY_ADMIN_SET_063';
COMMENT ON FUNCTION api.androiddb_v0_remote_coin_expiry_policy(text)
  IS 'STAR_DESK_COIN_EXPIRY_POLICY_REMOTE_READ_063';
COMMENT ON FUNCTION api.androiddb_v0_remote_coin_create_topup(text,bigint,text)
  IS 'STAR_DESK_COIN_EXPIRY_POLICY_TOPUP_063';

DO $coin_expiry_policy_063_postflight$
BEGIN
  IF NOT EXISTS(SELECT 1 FROM androiddb_v0.coin_expiry_policy WHERE singleton IS TRUE
      AND day_5000=3 AND day_10000=5 AND day_20000=7
      AND day_30000=15 AND day_40000=21 AND day_over_40000=28 AND max_days=28)
     OR obj_description('api.androiddb_v0_admin_coin_expiry_policy_get(text)'::regprocedure,'pg_proc')
       IS DISTINCT FROM 'STAR_DESK_COIN_EXPIRY_POLICY_ADMIN_GET_063'
     OR obj_description('api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)'::regprocedure,'pg_proc')
       IS DISTINCT FROM 'STAR_DESK_COIN_EXPIRY_POLICY_ADMIN_SET_063'
     OR obj_description('api.androiddb_v0_remote_coin_expiry_policy(text)'::regprocedure,'pg_proc')
       IS DISTINCT FROM 'STAR_DESK_COIN_EXPIRY_POLICY_REMOTE_READ_063'
     OR obj_description('api.androiddb_v0_remote_coin_create_topup(text,bigint,text)'::regprocedure,'pg_proc')
       IS DISTINCT FROM 'STAR_DESK_COIN_EXPIRY_POLICY_TOPUP_063'
     OR NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_coin_expiry_policy_get(text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_remote_coin_expiry_policy(text)','EXECUTE')
     OR has_table_privilege('stardesk_v0_runtime','androiddb_v0.coin_expiry_policy','SELECT') THEN
    RAISE EXCEPTION 'COIN_EXPIRY_POLICY_063_POSTFLIGHT_FAILED';
  END IF;
END;
$coin_expiry_policy_063_postflight$;

COMMIT;
