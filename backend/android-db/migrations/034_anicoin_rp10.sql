-- StarDesk Custom 034: set AniCoin to Rp10 per Coin while preserving existing Rupiah value.
-- Storage continues to use coin_scale=100 (0.01 Coin units). Legacy 031-033 Coin amounts are converted by 40/3 (or 2/15 from the previous x100
-- test denomination), preserving value at 1 Coin = Rp10. The price marker makes conversion one-time.
BEGIN;

ALTER TABLE androiddb_v0.coin_unit_config
  ADD COLUMN IF NOT EXISTS coin_price_rupiah integer NOT NULL DEFAULT 0;

ALTER TABLE androiddb_v0.coin_unit_config
  DROP CONSTRAINT IF EXISTS coin_unit_config_coin_price_rupiah_check;
ALTER TABLE androiddb_v0.coin_unit_config
  ADD CONSTRAINT coin_unit_config_coin_price_rupiah_check
  CHECK (coin_price_rupiah IN (0,10));

-- Widen numeric columns before conversion. Rupiah fields and expiry timestamps are untouched.
ALTER TABLE androiddb_v0.coin_wallets
  ALTER COLUMN balance TYPE numeric(28,8) USING balance::numeric(28,8);
ALTER TABLE androiddb_v0.coin_topup_orders
  ALTER COLUMN coin_amount TYPE numeric(28,8) USING coin_amount::numeric(28,8);
ALTER TABLE androiddb_v0.coin_lots
  ALTER COLUMN original_coins TYPE numeric(28,8) USING original_coins::numeric(28,8),
  ALTER COLUMN remaining_coins TYPE numeric(28,8) USING remaining_coins::numeric(28,8);
ALTER TABLE androiddb_v0.coin_ledger
  ALTER COLUMN amount_coins TYPE numeric(28,8) USING amount_coins::numeric(28,8),
  ALTER COLUMN balance_after TYPE numeric(28,8) USING balance_after::numeric(28,8);
ALTER TABLE androiddb_v0.pc_coin_rates
  ALTER COLUMN hourly_coins TYPE numeric(28,8) USING hourly_coins::numeric(28,8);
ALTER TABLE androiddb_v0.sessions
  ALTER COLUMN reserved_coins TYPE numeric(28,8) USING reserved_coins::numeric(28,8),
  ALTER COLUMN debited_coins TYPE numeric(28,8) USING debited_coins::numeric(28,8);
ALTER TABLE androiddb_v0.rental_pcs
  DROP CONSTRAINT IF EXISTS rental_pcs_hourly_coin_units_check;
ALTER TABLE androiddb_v0.rental_pcs
  ALTER COLUMN hourly_coin_units TYPE bigint USING hourly_coin_units::bigint;
ALTER TABLE androiddb_v0.rental_pcs
  ADD CONSTRAINT rental_pcs_hourly_coin_units_check
  CHECK (hourly_coin_units BETWEEN 1 AND 100000000000);
ALTER TABLE androiddb_v0.coin_rental_sessions
  DROP CONSTRAINT IF EXISTS coin_rental_sessions_hourly_coin_units_check;
ALTER TABLE androiddb_v0.coin_rental_sessions
  ALTER COLUMN hourly_coin_units TYPE bigint USING hourly_coin_units::bigint,
  ALTER COLUMN debited_coin_units TYPE numeric(28,8) USING debited_coin_units::numeric(28,8);
ALTER TABLE androiddb_v0.coin_rental_sessions
  ADD CONSTRAINT coin_rental_sessions_hourly_coin_units_check
  CHECK (hourly_coin_units BETWEEN 1 AND 100000000000);
ALTER TABLE androiddb_v0.coin_session_billing_events
  ALTER COLUMN charged_coin_units TYPE numeric(28,8) USING charged_coin_units::numeric(28,8);

-- Stop concurrent Coin writes during the one-time denomination conversion.
LOCK TABLE androiddb_v0.coin_unit_config,
  androiddb_v0.coin_wallets,
  androiddb_v0.coin_topup_orders,
  androiddb_v0.coin_lots,
  androiddb_v0.coin_ledger,
  androiddb_v0.pc_coin_rates,
  androiddb_v0.sessions,
  androiddb_v0.rental_pcs,
  androiddb_v0.coin_rental_sessions,
  androiddb_v0.coin_session_billing_events
IN ACCESS EXCLUSIVE MODE;

DO $migration$
DECLARE
  current_scale integer;
  current_price integer;
  previous_multiplier integer:=1;
  conversion_factor numeric(18,12);
BEGIN
  SELECT coin_scale,coin_price_rupiah
  INTO current_scale,current_price
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_UNIT_CONFIG_MISSING';
  END IF;
  IF current_scale<>100 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_SCALE_MUST_REMAIN_100 (found %)',current_scale;
  END IF;

  IF current_price=10 THEN
    RAISE NOTICE 'AniCoin Rp10 denomination already applied; stored values were not converted again.';
    RETURN;
  END IF;
  IF current_price<>0 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_PRICE_UNSUPPORTED (found %)',current_price;
  END IF;

  -- This migration can safely resume from either supported pre-034 state:
  -- 031-033 raw values (multiplier absent/1) need x40/3; an older test 034
  -- x100 denomination (multiplier=100) needs x2/15. Never guess an unknown marker.
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='coin_unit_config'
      AND column_name='coin_value_multiplier'
  ) THEN
    EXECUTE 'SELECT coin_value_multiplier FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE'
      INTO previous_multiplier;
  END IF;
  IF previous_multiplier=100 THEN
    conversion_factor:=2::numeric/15;
  ELSIF previous_multiplier=1 THEN
    conversion_factor:=40::numeric/3;
  ELSE
    RAISE EXCEPTION 'ANDROIDDB_V0_PREVIOUS_COIN_DENOMINATION_UNSUPPORTED (found %)',previous_multiplier;
  END IF;

  UPDATE androiddb_v0.coin_wallets
  SET balance=round(balance*conversion_factor,8),updated_at=clock_timestamp();

  UPDATE androiddb_v0.coin_topup_orders
  SET coin_amount=round(coin_amount*conversion_factor,8)
  WHERE coin_amount<>0;

  UPDATE androiddb_v0.coin_lots
  SET original_coins=round(original_coins*conversion_factor,8),
      remaining_coins=round(remaining_coins*conversion_factor,8)
  WHERE original_coins<>0 OR remaining_coins<>0;

  UPDATE androiddb_v0.coin_ledger
  SET amount_coins=round(amount_coins*conversion_factor,8),
      balance_after=round(balance_after*conversion_factor,8)
  WHERE amount_coins<>0 OR balance_after<>0;

  UPDATE androiddb_v0.pc_coin_rates
  SET hourly_coins=round(hourly_coins*conversion_factor,8),updated_at=clock_timestamp()
  WHERE hourly_coins<>0;

  UPDATE androiddb_v0.sessions
  SET reserved_coins=round(reserved_coins*conversion_factor,8),
      debited_coins=round(debited_coins*conversion_factor,8)
  WHERE reserved_coins<>0 OR debited_coins<>0;

  UPDATE androiddb_v0.rental_pcs
  SET hourly_coin_units=round(hourly_coin_units::numeric*conversion_factor)::bigint
  WHERE hourly_coin_units<>0;

  UPDATE androiddb_v0.coin_rental_sessions
  SET hourly_coin_units=round(hourly_coin_units::numeric*conversion_factor)::bigint,
      debited_coin_units=round(debited_coin_units*conversion_factor,8),
      updated_at=clock_timestamp()
  WHERE hourly_coin_units<>0 OR debited_coin_units<>0;

  UPDATE androiddb_v0.coin_session_billing_events
  SET charged_coin_units=round(charged_coin_units*conversion_factor,8)
  WHERE charged_coin_units<>0;

  UPDATE androiddb_v0.coin_unit_config
  SET coin_price_rupiah=10
  WHERE singleton IS TRUE;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='coin_unit_config'
      AND column_name='coin_value_multiplier'
  ) THEN
    EXECUTE 'UPDATE androiddb_v0.coin_unit_config SET coin_value_multiplier=1 WHERE singleton IS TRUE';
  END IF;
END;
$migration$;

-- Keep FIFO expiry settlement fully numeric(28,8) after denomination conversion.
CREATE OR REPLACE FUNCTION private.androiddb_v0_expire_wallet(p_wallet_id uuid)
RETURNS numeric
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  lot_row androiddb_v0.coin_lots%ROWTYPE;
  new_balance numeric(28,8);
BEGIN
  FOR lot_row IN
    SELECT * FROM androiddb_v0.coin_lots
    WHERE wallet_id=p_wallet_id AND remaining_coins>0 AND expires_at<=now()
    ORDER BY expires_at,created_at,id FOR UPDATE
  LOOP
    UPDATE androiddb_v0.coin_lots SET remaining_coins=0 WHERE id=lot_row.id;
    SELECT COALESCE(sum(remaining_coins),0) INTO new_balance
    FROM androiddb_v0.coin_lots WHERE wallet_id=p_wallet_id AND expires_at>now();
    INSERT INTO androiddb_v0.coin_ledger(wallet_id,lot_id,event_type,amount_coins,balance_after,
      reference_type,reference_id,idempotency_key)
    VALUES(p_wallet_id,lot_row.id,'lot_expired',lot_row.remaining_coins,new_balance,
      'coin_lot',lot_row.id::text,'androiddb-v0-expire:'||lot_row.id::text)
    ON CONFLICT(idempotency_key) DO NOTHING;
  END LOOP;
  SELECT COALESCE(sum(remaining_coins),0) INTO new_balance
  FROM androiddb_v0.coin_lots WHERE wallet_id=p_wallet_id AND expires_at>now();
  UPDATE androiddb_v0.coin_wallets SET balance=new_balance,updated_at=now() WHERE id=p_wallet_id;
  RETURN new_balance;
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_approve_topup(
  p_session_token text,p_order_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  o androiddb_v0.coin_topup_orders%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  new_balance numeric(28,8);
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO o FROM androiddb_v0.coin_topup_orders WHERE id=p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_ORDER_NOT_FOUND'; END IF;
  SELECT * INTO r FROM androiddb_v0.rental_accounts WHERE id=o.rental_account_id AND org_id=a.org_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ORG_ACCESS_DENIED'; END IF;
  IF o.status='approved' THEN
    RETURN jsonb_build_object('ok',true,'idempotent',true,'order_id',o.id,'status',o.status);
  END IF;
  IF o.status<>'pending' THEN RAISE EXCEPTION 'ANDROIDDB_V0_ORDER_NOT_PENDING'; END IF;
  IF o.expires_at<=now() THEN
    UPDATE androiddb_v0.coin_topup_orders
    SET status='expired',reviewed_by=a.auth_user_id,reviewed_at=now()
    WHERE id=o.id;
    RETURN jsonb_build_object('ok',false,'order_id',o.id,'status','expired');
  END IF;
  INSERT INTO androiddb_v0.coin_wallets(rental_account_id) VALUES(r.id) ON CONFLICT DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets WHERE rental_account_id=r.id FOR UPDATE;
  PERFORM private.androiddb_v0_expire_wallet(w.id);
  UPDATE androiddb_v0.coin_topup_orders
  SET status='approved',approved_by=a.auth_user_id,approved_at=now(),
      reviewed_by=a.auth_user_id,reviewed_at=now()
  WHERE id=o.id;
  INSERT INTO androiddb_v0.coin_lots(wallet_id,source_order_id,original_coins,remaining_coins,expires_at)
  VALUES(w.id,o.id,o.coin_amount,o.coin_amount,now()+make_interval(days=>o.expiry_days));
  SELECT COALESCE(sum(remaining_coins),0) INTO new_balance
  FROM androiddb_v0.coin_lots WHERE wallet_id=w.id AND expires_at>now();
  UPDATE androiddb_v0.coin_wallets SET balance=new_balance,updated_at=now() WHERE id=w.id;
  INSERT INTO androiddb_v0.coin_ledger(wallet_id,event_type,amount_coins,balance_after,
    reference_type,reference_id,idempotency_key)
  VALUES(w.id,'topup_credit',o.coin_amount,new_balance,'topup_order',o.id::text,
    'androiddb-v0-topup:'||o.id::text)
  ON CONFLICT(idempotency_key) DO NOTHING;
  INSERT INTO androiddb_v0.audit_events(org_id,actor_family,actor_id,event_name,target_id,payload)
  VALUES(a.org_id,'admin',a.auth_user_id::text,'topup_approved',o.id::text,
    jsonb_build_object('rental_account_id',r.id,'coins',o.coin_amount));
  RETURN jsonb_build_object('ok',true,'order_id',o.id,'status','approved',
    'balance',new_balance,'coin_amount',o.coin_amount);
END;
$function$;

-- The rate RPC returns raw storage units. Frontends divide by coin_scale=100 to render
-- 600 / 700 / 800 visible AniCoin per hour.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_set_device_rate(
  p_session_token text,p_device_id uuid,p_gpu_class text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  device_row public.devices%ROWTYPE;
  rupiah integer;
  coins numeric(28,8);
  unit_scale integer;
  coin_price_rupiah integer;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT coin_scale,coin_price_rupiah
  INTO unit_scale,coin_price_rupiah
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF unit_scale<>100 OR coin_price_rupiah<>10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_DENOMINATION_NOT_READY';
  END IF;
  SELECT * INTO device_row FROM public.devices WHERE id=p_device_id AND org_id=a.org_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEVICE_NOT_FOUND'; END IF;
  CASE p_gpu_class
    WHEN 'GTX 1050' THEN rupiah:=6000; coins:=600*unit_scale;
    WHEN 'GTX 1660' THEN rupiah:=6000; coins:=600*unit_scale;
    WHEN 'RTX 3060' THEN rupiah:=7000; coins:=700*unit_scale;
    WHEN 'RTX 5060' THEN rupiah:=8000; coins:=800*unit_scale;
    ELSE RAISE EXCEPTION 'ANDROIDDB_V0_GPU_CLASS_INVALID';
  END CASE;
  INSERT INTO androiddb_v0.pc_coin_rates(device_id,org_id,gpu_class,hourly_rupiah,hourly_coins,
    enabled,updated_by,updated_at)
  VALUES(p_device_id,a.org_id,p_gpu_class,rupiah,coins,true,a.auth_user_id,now())
  ON CONFLICT(device_id) DO UPDATE SET
    gpu_class=EXCLUDED.gpu_class,hourly_rupiah=EXCLUDED.hourly_rupiah,
    hourly_coins=EXCLUDED.hourly_coins,enabled=true,
    updated_by=a.auth_user_id,updated_at=now();
  RETURN jsonb_build_object('ok',true,'device_id',p_device_id,'gpu_class',p_gpu_class,
    'hourly_rupiah',rupiah,'hourly_coin_units',coins,
    'hourly_coins',coins/unit_scale);
END;
$function$;

-- Top-up formula and expiry tiers use the fixed Rp10-per-Coin denomination.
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
  current_balance numeric(28,8);
  coins numeric(28,8);
  projected numeric(28,8);
  days integer;
  unit_scale integer;
  coin_price_rupiah integer;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT coin_scale,coin_price_rupiah INTO unit_scale,coin_price_rupiah
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF unit_scale<>100 OR coin_price_rupiah<>10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_DENOMINATION_NOT_READY';
  END IF;
  SELECT * INTO r FROM androiddb_v0.rental_accounts WHERE id=c.rental_account_id;
  IF p_amount_rupiah<1000 OR p_amount_rupiah>10000000 OR p_amount_rupiah%1000<>0
    OR length(coalesce(p_idempotency_key,'')) NOT BETWEEN 8 AND 128 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_TOPUP_INVALID';
  END IF;
  INSERT INTO androiddb_v0.coin_wallets(rental_account_id) VALUES(r.id) ON CONFLICT DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets WHERE rental_account_id=r.id FOR UPDATE;
  current_balance:=private.androiddb_v0_expire_wallet(w.id);
  coins:=round(p_amount_rupiah::numeric*unit_scale/10,8);
  projected:=current_balance+coins;
  days:=CASE
    WHEN projected<4000*unit_scale THEN 3
    WHEN projected<8000*unit_scale THEN 7
    WHEN projected<12000*unit_scale THEN 10
    WHEN projected<16000*unit_scale THEN 14
    WHEN projected<20000*unit_scale THEN 17
    WHEN projected<24000*unit_scale THEN 21
    WHEN projected<28000*unit_scale THEN 24
    WHEN projected<32000*unit_scale THEN 28
    ELSE 30 END;
  INSERT INTO androiddb_v0.coin_topup_orders(
    rental_account_id,amount_rupiah,coin_amount,expiry_days,idempotency_key
  ) VALUES(r.id,p_amount_rupiah,coins,days,p_idempotency_key)
  ON CONFLICT(rental_account_id,idempotency_key) DO NOTHING
  RETURNING * INTO o;
  IF NOT FOUND THEN
    SELECT * INTO o FROM androiddb_v0.coin_topup_orders
    WHERE rental_account_id=r.id AND idempotency_key=p_idempotency_key;
    IF o.id IS NULL OR o.amount_rupiah<>p_amount_rupiah THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_IDEMPOTENCY_CONFLICT';
    END IF;
  END IF;
  RETURN jsonb_build_object('ok',true,'order_id',o.id,'amount_rupiah',o.amount_rupiah,
    'coin_amount',o.coin_amount,'expiry_days',o.expiry_days,'status',o.status,
    'expires_at',o.expires_at,'payment_method',o.payment_method,
    'wallet_balance',current_balance,'coin_unit_scale',unit_scale,
    'coin_price_rupiah',coin_price_rupiah);
END;
$function$;

-- Preserve the original charge algorithm, but keep all money arithmetic at numeric(28,8).
CREATE OR REPLACE FUNCTION private.androiddb_v0_coin_rental_charge(
  p_session_id uuid,p_event_id uuid,p_until timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','extensions','pg_catalog'
AS $function$
DECLARE
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  lot_row androiddb_v0.coin_lots%ROWTYPE;
  existing_event androiddb_v0.coin_session_billing_events%ROWTYPE;
  v_now timestamptz:=least(coalesce(p_until,clock_timestamp()),clock_timestamp());
  v_elapsed numeric(20,8);
  v_due numeric(28,8);
  v_available numeric(28,8);
  v_charge numeric(28,8);
  v_left numeric(28,8);
  v_taken numeric(28,8);
  v_balance_after numeric(28,8);
  v_effective_until timestamptz;
  v_exhausted boolean:=false;
BEGIN
  IF p_event_id IS NULL THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_EVENT_ID_REQUIRED'; END IF;
  SELECT * INTO s FROM androiddb_v0.coin_rental_sessions WHERE id=p_session_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_SESSION_NOT_FOUND'; END IF;

  SELECT * INTO existing_event FROM androiddb_v0.coin_session_billing_events
  WHERE session_id=s.id AND event_id=p_event_id;
  IF FOUND THEN
    RETURN jsonb_build_object('ok',true,'idempotent',true,'session_id',s.id,
      'status',s.status,'charged_coin_units',existing_event.charged_coin_units,
      'balance',coalesce((SELECT balance FROM androiddb_v0.coin_wallets
        WHERE rental_account_id=s.rental_account_id),0)/100);
  END IF;

  IF s.status<>'connected' OR s.last_billed_at IS NULL THEN
    RETURN jsonb_build_object('ok',true,'idempotent',true,'session_id',s.id,
      'status',s.status,'charged_coin_units',0,'balance',0);
  END IF;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
    VALUES(s.rental_account_id) ON CONFLICT(rental_account_id) DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets
    WHERE rental_account_id=s.rental_account_id FOR UPDATE;
  v_available:=private.androiddb_v0_expire_wallet(w.id);
  SELECT * INTO w FROM androiddb_v0.coin_wallets WHERE id=w.id FOR UPDATE;
  v_available:=w.balance;

  v_elapsed:=greatest(0,extract(epoch FROM (v_now-s.last_billed_at)))::numeric;
  v_due:=round(s.hourly_coin_units::numeric*v_elapsed/3600,8);
  v_charge:=least(v_due,v_available);
  v_exhausted:=v_due>v_available;
  IF v_exhausted AND s.hourly_coin_units>0 THEN
    v_effective_until:=s.last_billed_at+
      make_interval(secs=>(v_charge*3600/s.hourly_coin_units)::double precision);
  ELSE
    v_effective_until:=v_now;
  END IF;

  v_left:=v_charge;
  v_balance_after:=v_available;
  FOR lot_row IN
    SELECT * FROM androiddb_v0.coin_lots
    WHERE wallet_id=w.id AND remaining_coins>0 AND expires_at>v_now
    ORDER BY expires_at,created_at,id FOR UPDATE
  LOOP
    EXIT WHEN v_left<=0;
    v_taken:=least(lot_row.remaining_coins,v_left);
    UPDATE androiddb_v0.coin_lots SET remaining_coins=remaining_coins-v_taken WHERE id=lot_row.id;
    v_left:=v_left-v_taken;
    v_balance_after:=greatest(0,v_balance_after-v_taken);
    IF v_taken>0 THEN
      INSERT INTO androiddb_v0.coin_ledger(
        wallet_id,lot_id,event_type,amount_coins,balance_after,
        reference_type,reference_id,idempotency_key
      ) VALUES(
        w.id,lot_row.id,'session_debit',v_taken,v_balance_after,
        'coin_rental_session',s.id::text,
        'coin-session:'||s.id::text||':'||p_event_id::text||':'||lot_row.id::text
      ) ON CONFLICT(idempotency_key) DO NOTHING;
    END IF;
  END LOOP;

  IF v_left>0.00000001 THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_LOT_BALANCE_MISMATCH'; END IF;
  UPDATE androiddb_v0.coin_wallets SET balance=v_balance_after,updated_at=clock_timestamp() WHERE id=w.id;
  INSERT INTO androiddb_v0.coin_session_billing_events(session_id,event_id,charged_coin_units,billed_until)
  VALUES(s.id,p_event_id,v_charge,v_effective_until);

  UPDATE androiddb_v0.coin_rental_sessions SET
    debited_coin_units=debited_coin_units+v_charge,
    last_billed_at=v_effective_until,
    status=CASE WHEN v_exhausted THEN 'ended' ELSE status END,
    ended_at=CASE WHEN v_exhausted THEN v_effective_until ELSE ended_at END,
    end_reason=CASE WHEN v_exhausted THEN 'coin_exhausted' ELSE end_reason END,
    updated_at=clock_timestamp()
  WHERE id=s.id;

  RETURN jsonb_build_object(
    'ok',true,'idempotent',false,'session_id',s.id,
    'status',CASE WHEN v_exhausted THEN 'ended' ELSE 'connected' END,
    'end_reason',CASE WHEN v_exhausted THEN 'coin_exhausted' ELSE NULL END,
    'charged_coin_units',v_charge,'charged_coins',v_charge/100,
    'balance_units',v_balance_after,'balance',v_balance_after/100,
    'billed_until',v_effective_until,'coin_exhausted',v_exhausted
  );
END;
$function$;

-- Retain the 031/032 state machine, only widening its local Coin arithmetic and
-- keeping the account/host/session locks unchanged.
CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_session_status(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  bal numeric(28,8);
  projected numeric(28,8);
  host_state text;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  INSERT INTO androiddb_v0.coin_wallets(rental_account_id) VALUES(c.rental_account_id)
    ON CONFLICT(rental_account_id) DO NOTHING;
  SELECT balance INTO bal FROM androiddb_v0.coin_wallets
  WHERE rental_account_id=c.rental_account_id;
  SELECT * INTO s FROM androiddb_v0.coin_rental_sessions
  WHERE rental_account_id=c.rental_account_id AND status IN ('requested','connected')
  ORDER BY requested_at DESC LIMIT 1;

  SELECT coalesce(stardesk_session_state,'unknown') INTO host_state
  FROM androiddb_v0.agent_devices WHERE id=s.agent_device_id;
  host_state:=coalesce(host_state,'unknown');

  projected:=coalesce(s.debited_coin_units,0);
  IF s.status='connected' AND s.last_billed_at IS NOT NULL THEN
    projected:=projected+round(s.hourly_coin_units::numeric*
      greatest(0,extract(epoch FROM (clock_timestamp()-s.last_billed_at)))/3600,8);
  END IF;
  RETURN jsonb_build_object('ok',true,'session',CASE WHEN s.id IS NULL THEN NULL ELSE
    jsonb_build_object('id',s.id,'rental_pc_id',s.rental_pc_id,
      'status',CASE WHEN s.status='connected' AND host_state<>'active' THEN 'unconfirmed' ELSE s.status END,
      'host_state',host_state,
      'requested_at',s.requested_at,'connected_at',s.connected_at,
      'hourly_coin_units',s.hourly_coin_units,
      'hourly_coins',s.hourly_coin_units::numeric/100,
      'debited_coin_units',s.debited_coin_units,
      'estimated_debited_coin_units',projected,
      'estimated_debited_coins',projected/100,
      'end_reason',s.end_reason) END,
    'wallet_balance',bal,
    'estimated_wallet_balance',greatest(0,bal-(projected-coalesce(s.debited_coin_units,0))),
    'wallet_balance_coins',bal/100,
    'estimated_wallet_balance_coins',greatest(0,bal-(projected-coalesce(s.debited_coin_units,0)))/100,
    'coin_unit_scale',100,'server_time',clock_timestamp());
END;
$function$;

-- Keep the tri-state host state and requested-vs-connected semantics from 032.
CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_dashboard(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  bal numeric(28,8);
  hosts jsonb;
  active_row androiddb_v0.coin_rental_sessions%ROWTYPE;
  active_host_state text;
  unit_scale integer;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT * INTO r FROM androiddb_v0.rental_accounts WHERE id=c.rental_account_id;
  SELECT coin_scale INTO unit_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  INSERT INTO androiddb_v0.coin_wallets(rental_account_id) VALUES(r.id)
    ON CONFLICT(rental_account_id) DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets WHERE rental_account_id=r.id FOR UPDATE;
  bal:=private.androiddb_v0_expire_wallet(w.id);

  UPDATE androiddb_v0.coin_rental_sessions SET status='failed',
    ended_at=request_expires_at,end_reason='request_timeout',updated_at=clock_timestamp()
  WHERE org_id=r.org_id AND status='requested' AND request_expires_at<=clock_timestamp();

  SELECT * INTO active_row FROM androiddb_v0.coin_rental_sessions
  WHERE rental_account_id=r.id AND status IN ('requested','connected')
  ORDER BY requested_at DESC LIMIT 1;
  SELECT coalesce(stardesk_session_state,'unknown') INTO active_host_state
  FROM androiddb_v0.agent_devices WHERE id=active_row.agent_device_id;
  active_host_state:=coalesce(active_host_state,'unknown');

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'device_id',pc.id,'client_id',d.id,'device_name',pc.display_name,
    'online',coalesce(d.status='online' AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds',false),
    'host_agent_online',coalesce(d.status='online' AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds',false),
    'host_agent_ready',coalesce(d.status='online' AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds'
      AND d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds',false)
      AND coalesce(sp.status='captured' AND sp.invite_url_ciphertext IS NOT NULL,false),
    'session_state',coalesce(d.stardesk_session_state,'unknown'),
    'available',r.status='active' AND bal>0 AND active_row.id IS NULL AND pc.enabled
      AND d.revoked_at IS NULL
      AND coalesce(d.stardesk_session_state,'unknown')='idle'
      AND NOT coalesce(d.stardesk_session_active,false)
      AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds'
      AND d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds'
      AND sp.status='captured' AND sp.invite_url_ciphertext IS NOT NULL
      AND NOT EXISTS(SELECT 1 FROM androiddb_v0.coin_rental_sessions rs
        WHERE rs.rental_pc_id=pc.id AND rs.status IN ('requested','connected')),
    'remote_play_enabled',pc.enabled,'gpu_class',pc.gpu_class,
    'hourly_rupiah',pc.hourly_rupiah,
    'hourly_coin_units',pc.hourly_coin_units,
    'hourly_coins',pc.hourly_coin_units::numeric/100,
    'rate_configured',pc.hourly_coin_units>0,
    'stardesk_device_id',sp.stardesk_device_id,
    'stardesk_linked',coalesce(sp.status='captured' AND sp.invite_url_ciphertext IS NOT NULL,false),
    'active_session',coalesce(d.stardesk_session_state,'unknown')='active'
  ) ORDER BY pc.display_name),'[]'::jsonb) INTO hosts
  FROM androiddb_v0.rental_pcs pc
  LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id
  LEFT JOIN androiddb_v0.stardesk_pairings sp ON sp.rental_pc_id=pc.id AND sp.org_id=pc.org_id
  WHERE pc.org_id=r.org_id;

  RETURN jsonb_build_object(
    'ok',true,'rental_account',jsonb_build_object('id',r.id,'code',r.code,
      'client_label',r.client_label,'status',r.status),
    'wallet',jsonb_build_object('balance',bal),
    'can_start',r.status='active' AND bal>0 AND active_row.id IS NULL,
    'active_session',CASE WHEN active_row.id IS NULL THEN NULL ELSE
      jsonb_build_object('id',active_row.id,'rental_pc_id',active_row.rental_pc_id,
        'status',CASE WHEN active_row.status='connected' AND active_host_state<>'active'
          THEN 'unconfirmed' ELSE active_row.status END,
        'host_state',active_host_state,'connected_at',active_row.connected_at,
        'hourly_coins',active_row.hourly_coin_units::numeric/100,
        'debited_coins',active_row.debited_coin_units/100) END,
    'hosts',hosts,'coin_unit_scale',unit_scale,'server_time',clock_timestamp()
  );
END;
$function$;

-- The latest 032 reserve function remains the authorization boundary; this clone only
-- widens its local balance precision and exposes the denomination metadata.
CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_request_session(
  p_session_token text,p_rental_pc_id uuid,p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
  sp androiddb_v0.stardesk_pairings%ROWTYPE;
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  bal numeric(28,8);
  unit_scale integer;
  coin_price_rupiah integer;
BEGIN
  IF length(coalesce(p_idempotency_key,'')) NOT BETWEEN 8 AND 128 OR p_rental_pc_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_SESSION_REQUEST_INVALID';
  END IF;
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT * INTO r FROM androiddb_v0.rental_accounts WHERE id=c.rental_account_id FOR UPDATE;
  IF NOT FOUND OR r.status<>'active' THEN RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_ACTIVE'; END IF;
  SELECT coin_scale,coin_price_rupiah INTO unit_scale,coin_price_rupiah
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF unit_scale<>100 OR coin_price_rupiah<>10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_DENOMINATION_NOT_READY';
  END IF;

  SELECT * INTO s FROM androiddb_v0.coin_rental_sessions
  WHERE client_session_id=c.id AND idempotency_key=p_idempotency_key;
  IF FOUND THEN
    IF s.rental_pc_id<>p_rental_pc_id THEN RAISE EXCEPTION 'ANDROIDDB_V0_IDEMPOTENCY_CONFLICT'; END IF;
    IF s.status<>'requested' OR s.request_expires_at<=clock_timestamp() THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_COIN_SESSION_NO_LONGER_REQUESTABLE';
    END IF;
    SELECT * INTO sp FROM androiddb_v0.stardesk_pairings WHERE rental_pc_id=s.rental_pc_id;
    RETURN jsonb_build_object('ok',true,'idempotent',true,'session_id',s.id,
      'status',s.status,'rental_pc_id',s.rental_pc_id,'hourly_coin_units',s.hourly_coin_units,
      'stardesk_device_id',sp.stardesk_device_id,
      'verification_ciphertext',sp.verification_ciphertext,
      'verification_nonce',sp.verification_nonce,
      'verification_tag',sp.verification_tag,
      'invite_url_ciphertext',sp.invite_url_ciphertext,'invite_url_nonce',sp.invite_url_nonce,
      'invite_url_tag',sp.invite_url_tag,'coin_unit_scale',unit_scale,
      'coin_price_rupiah',coin_price_rupiah,'server_time',clock_timestamp());
  END IF;

  UPDATE androiddb_v0.coin_rental_sessions SET status='failed',ended_at=clock_timestamp(),
    end_reason='request_timeout',updated_at=clock_timestamp()
  WHERE org_id=r.org_id AND status='requested' AND request_expires_at<=clock_timestamp();

  SELECT * INTO pc FROM androiddb_v0.rental_pcs
  WHERE id=p_rental_pc_id AND org_id=r.org_id AND enabled FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_PC_UNAVAILABLE'; END IF;

  SELECT * INTO d FROM androiddb_v0.agent_devices
  WHERE rental_pc_id=pc.id AND org_id=pc.org_id AND revoked_at IS NULL
    AND last_heartbeat_at>clock_timestamp()-interval '60 seconds'
    AND last_ui_monitor_at>clock_timestamp()-interval '45 seconds'
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_AGENT_OFFLINE'; END IF;
  IF d.stardesk_session_state='active' OR d.stardesk_session_active THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_ALREADY_ACTIVE';
  END IF;
  IF coalesce(d.stardesk_session_state,'unknown')<>'idle' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_SESSION_STATE_UNKNOWN';
  END IF;

  SELECT * INTO sp FROM androiddb_v0.stardesk_pairings
  WHERE rental_pc_id=pc.id AND org_id=pc.org_id AND status='captured'
    AND invite_url_ciphertext IS NOT NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_STARDESK_INVITE_NOT_READY'; END IF;
  IF pc.hourly_coin_units<=0 THEN RAISE EXCEPTION 'ANDROIDDB_V0_PC_COIN_RATE_INVALID'; END IF;

  INSERT INTO androiddb_v0.coin_wallets(rental_account_id) VALUES(r.id) ON CONFLICT DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets WHERE rental_account_id=r.id FOR UPDATE;
  bal:=private.androiddb_v0_expire_wallet(w.id);
  IF bal<=0 THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_BALANCE_EMPTY'; END IF;

  INSERT INTO androiddb_v0.coin_rental_sessions(
    org_id,rental_account_id,rental_pc_id,agent_device_id,client_session_id,
    idempotency_key,hourly_coin_units,status
  ) VALUES(r.org_id,r.id,pc.id,d.id,c.id,p_idempotency_key,pc.hourly_coin_units,'requested')
  RETURNING * INTO s;

  RETURN jsonb_build_object('ok',true,'idempotent',false,'session_id',s.id,
    'status',s.status,'rental_pc_id',pc.id,'device_name',pc.display_name,
    'hourly_coin_units',pc.hourly_coin_units,'hourly_coins',pc.hourly_coin_units::numeric/unit_scale,
    'stardesk_device_id',sp.stardesk_device_id,
    'verification_ciphertext',sp.verification_ciphertext,
    'verification_nonce',sp.verification_nonce,'verification_tag',sp.verification_tag,
    'invite_url_ciphertext',sp.invite_url_ciphertext,'invite_url_nonce',sp.invite_url_nonce,
    'invite_url_tag',sp.invite_url_tag,'coin_unit_scale',unit_scale,
    'coin_price_rupiah',coin_price_rupiah,'server_time',clock_timestamp());
END;
$function$;

-- Decorate all Coin API responses with the same verified denomination config.
CREATE OR REPLACE FUNCTION api.androiddb_v0_coin_response_metadata(p_result jsonb)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
  SELECT CASE WHEN p_result IS NULL THEN NULL ELSE
    p_result || jsonb_build_object(
      'coin_unit_scale',c.coin_scale,
      'coin_price_rupiah',c.coin_price_rupiah
    ) END
  FROM androiddb_v0.coin_unit_config c
  WHERE c.singleton IS TRUE
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_coin_response_metadata(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_coin_response_metadata(jsonb) TO stardesk_v0_runtime;

-- Rename old manual tariff functions once; wrappers reject rates inconsistent with Rp10/Coin.
DO $rename$
BEGIN
  -- If the previous x100 test migration was installed, its *_x100_legacy
  -- functions are the original rate setters; the current public functions are
  -- x100 range-check wrappers. Keep the original setters under the Rp10 name.
  IF to_regprocedure('api.androiddb_v0_admin_set_device_custom_rate_x100_legacy(text,uuid,text,integer,integer)') IS NOT NULL THEN
    IF to_regprocedure('api.androiddb_v0_admin_set_device_custom_rate_x100_wrapper_legacy(text,uuid,text,integer,integer)') IS NULL THEN
      ALTER FUNCTION api.androiddb_v0_admin_set_device_custom_rate(text,uuid,text,integer,integer)
        RENAME TO androiddb_v0_admin_set_device_custom_rate_x100_wrapper_legacy;
    END IF;
    IF to_regprocedure('api.androiddb_v0_admin_set_device_custom_rate_rp10_legacy(text,uuid,text,integer,integer)') IS NULL THEN
      ALTER FUNCTION api.androiddb_v0_admin_set_device_custom_rate_x100_legacy(text,uuid,text,integer,integer)
        RENAME TO androiddb_v0_admin_set_device_custom_rate_rp10_legacy;
    END IF;
  ELSIF to_regprocedure('api.androiddb_v0_admin_set_device_custom_rate_rp10_legacy(text,uuid,text,integer,integer)') IS NULL THEN
    ALTER FUNCTION api.androiddb_v0_admin_set_device_custom_rate(text,uuid,text,integer,integer)
      RENAME TO androiddb_v0_admin_set_device_custom_rate_rp10_legacy;
  END IF;

  IF to_regprocedure('api.androiddb_v0_admin_agent_pair_manual_x100_legacy(text,text,text,text,integer,integer)') IS NOT NULL THEN
    IF to_regprocedure('api.androiddb_v0_admin_agent_pair_manual_x100_wrapper_legacy(text,text,text,text,integer,integer)') IS NULL THEN
      ALTER FUNCTION api.androiddb_v0_admin_agent_pair_manual(text,text,text,text,integer,integer)
        RENAME TO androiddb_v0_admin_agent_pair_manual_x100_wrapper_legacy;
    END IF;
    IF to_regprocedure('api.androiddb_v0_admin_agent_pair_manual_rp10_legacy(text,text,text,text,integer,integer)') IS NULL THEN
      ALTER FUNCTION api.androiddb_v0_admin_agent_pair_manual_x100_legacy(text,text,text,text,integer,integer)
        RENAME TO androiddb_v0_admin_agent_pair_manual_rp10_legacy;
    END IF;
  ELSIF to_regprocedure('api.androiddb_v0_admin_agent_pair_manual_rp10_legacy(text,text,text,text,integer,integer)') IS NULL THEN
    ALTER FUNCTION api.androiddb_v0_admin_agent_pair_manual(text,text,text,text,integer,integer)
      RENAME TO androiddb_v0_admin_agent_pair_manual_rp10_legacy;
  END IF;

  IF to_regprocedure('api.androiddb_v0_admin_agent_update_pc_manual_x100_legacy(text,uuid,text,text,integer,integer)') IS NOT NULL THEN
    IF to_regprocedure('api.androiddb_v0_admin_agent_update_pc_manual_x100_wrapper_legacy(text,uuid,text,text,integer,integer)') IS NULL THEN
      ALTER FUNCTION api.androiddb_v0_admin_agent_update_pc_manual(text,uuid,text,text,integer,integer)
        RENAME TO androiddb_v0_admin_agent_update_pc_manual_x100_wrapper_legacy;
    END IF;
    IF to_regprocedure('api.androiddb_v0_admin_agent_update_pc_manual_rp10_legacy(text,uuid,text,text,integer,integer)') IS NULL THEN
      ALTER FUNCTION api.androiddb_v0_admin_agent_update_pc_manual_x100_legacy(text,uuid,text,text,integer,integer)
        RENAME TO androiddb_v0_admin_agent_update_pc_manual_rp10_legacy;
    END IF;
  ELSIF to_regprocedure('api.androiddb_v0_admin_agent_update_pc_manual_rp10_legacy(text,uuid,text,text,integer,integer)') IS NULL THEN
    ALTER FUNCTION api.androiddb_v0_admin_agent_update_pc_manual(text,uuid,text,text,integer,integer)
      RENAME TO androiddb_v0_admin_agent_update_pc_manual_rp10_legacy;
  END IF;
END;
$rename$;_pc_manual_rp10_legacy;
  END IF;
END;
$rename$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_set_device_custom_rate_rp10_legacy(text,uuid,text,integer,integer)
  FROM PUBLIC,stardesk_v0_runtime;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_pair_manual_rp10_legacy(text,text,text,text,integer,integer)
  FROM PUBLIC,stardesk_v0_runtime;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_update_pc_manual_rp10_legacy(text,uuid,text,text,integer,integer)
  FROM PUBLIC,stardesk_v0_runtime;

DO $revoke_old_x100_wrappers$
BEGIN
  IF to_regprocedure('api.androiddb_v0_admin_set_device_custom_rate_x100_wrapper_legacy(text,uuid,text,integer,integer)') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL ON FUNCTION api.androiddb_v0_admin_set_device_custom_rate_x100_wrapper_legacy(text,uuid,text,integer,integer) FROM PUBLIC,stardesk_v0_runtime';
  END IF;
  IF to_regprocedure('api.androiddb_v0_admin_agent_pair_manual_x100_wrapper_legacy(text,text,text,text,integer,integer)') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_pair_manual_x100_wrapper_legacy(text,text,text,text,integer,integer) FROM PUBLIC,stardesk_v0_runtime';
  END IF;
  IF to_regprocedure('api.androiddb_v0_admin_agent_update_pc_manual_x100_wrapper_legacy(text,uuid,text,text,integer,integer)') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_update_pc_manual_x100_wrapper_legacy(text,uuid,text,text,integer,integer) FROM PUBLIC,stardesk_v0_runtime';
  END IF;
END;
$revoke_old_x100_wrappers$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_set_device_custom_rate(
  p_session_token text,p_device_id uuid,p_gpu_class text,p_hourly_rupiah integer,p_hourly_coin_units integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'api','pg_catalog'
AS $function$
BEGIN
  IF p_hourly_rupiah IS NULL OR p_hourly_rupiah<10 OR p_hourly_rupiah>100000000
      OR p_hourly_coin_units IS NULL
      OR p_hourly_coin_units::bigint<>p_hourly_rupiah::bigint*10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_RATE_MUST_MATCH_RP10';
  END IF;
  RETURN api.androiddb_v0_admin_set_device_custom_rate_rp10_legacy(
    p_session_token,p_device_id,p_gpu_class,p_hourly_rupiah,p_hourly_coin_units);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_pair_manual(
  p_session_token text,p_pair_code text,p_display_name text,p_gpu_class text,
  p_hourly_rupiah integer,p_hourly_coin_units integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'api','pg_catalog'
AS $function$
BEGIN
  IF p_hourly_rupiah IS NULL OR p_hourly_rupiah<10 OR p_hourly_rupiah>100000000
      OR p_hourly_coin_units IS NULL
      OR p_hourly_coin_units::bigint<>p_hourly_rupiah::bigint*10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_RATE_MUST_MATCH_RP10';
  END IF;
  RETURN api.androiddb_v0_admin_agent_pair_manual_rp10_legacy(
    p_session_token,p_pair_code,p_display_name,p_gpu_class,p_hourly_rupiah,p_hourly_coin_units);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_update_pc_manual(
  p_session_token text,p_agent_device_id uuid,p_display_name text,p_gpu_class text,
  p_hourly_rupiah integer,p_hourly_coin_units integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'api','pg_catalog'
AS $function$
BEGIN
  IF p_hourly_rupiah IS NULL OR p_hourly_rupiah<10 OR p_hourly_rupiah>100000000
      OR p_hourly_coin_units IS NULL
      OR p_hourly_coin_units::bigint<>p_hourly_rupiah::bigint*10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_RATE_MUST_MATCH_RP10';
  END IF;
  RETURN api.androiddb_v0_admin_agent_update_pc_manual_rp10_legacy(
    p_session_token,p_agent_device_id,p_display_name,p_gpu_class,p_hourly_rupiah,p_hourly_coin_units);
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_set_device_custom_rate(text,uuid,text,integer,integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_pair_manual(text,text,text,text,integer,integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_update_pc_manual(text,uuid,text,text,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_set_device_custom_rate(text,uuid,text,integer,integer) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_agent_pair_manual(text,text,text,text,integer,integer) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_agent_update_pc_manual(text,uuid,text,text,integer,integer) TO stardesk_v0_runtime;

-- Route legacy non-manual Agent buttons through the Rp10-per-Coin defaults as well.
DO $rename_defaults$
BEGIN
  IF to_regprocedure('api.androiddb_v0_admin_agent_pair_rp10_legacy(text,text,text,text)') IS NULL THEN
    ALTER FUNCTION api.androiddb_v0_admin_agent_pair(text,text,text,text)
      RENAME TO androiddb_v0_admin_agent_pair_rp10_legacy;
  END IF;
  IF to_regprocedure('api.androiddb_v0_admin_agent_update_pc_rp10_legacy(text,uuid,text,text)') IS NULL THEN
    ALTER FUNCTION api.androiddb_v0_admin_agent_update_pc(text,uuid,text,text)
      RENAME TO androiddb_v0_admin_agent_update_pc_rp10_legacy;
  END IF;
END;
$rename_defaults$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_pair_rp10_legacy(text,text,text,text)
  FROM PUBLIC,stardesk_v0_runtime;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_update_pc_rp10_legacy(text,uuid,text,text)
  FROM PUBLIC,stardesk_v0_runtime;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_pair(
  p_session_token text,p_pair_code text,p_display_name text,p_gpu_class text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'api','pg_catalog'
AS $function$
DECLARE rupiah integer; coin_units integer;
BEGIN
  CASE btrim(coalesce(p_gpu_class,''))
    WHEN 'GTX 1050' THEN rupiah:=6000; coin_units:=60000;
    WHEN 'GTX 1660' THEN rupiah:=6000; coin_units:=60000;
    WHEN 'RTX 3060' THEN rupiah:=7000; coin_units:=70000;
    WHEN 'RTX 5060' THEN rupiah:=8000; coin_units:=80000;
    ELSE RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_GPU_INVALID';
  END CASE;
  RETURN api.androiddb_v0_admin_agent_pair_manual(
    p_session_token,p_pair_code,p_display_name,p_gpu_class,rupiah,coin_units);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_update_pc(
  p_session_token text,p_agent_device_id uuid,p_display_name text,p_gpu_class text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'api','pg_catalog'
AS $function$
DECLARE rupiah integer; coin_units integer;
BEGIN
  CASE btrim(coalesce(p_gpu_class,''))
    WHEN 'GTX 1050' THEN rupiah:=6000; coin_units:=60000;
    WHEN 'GTX 1660' THEN rupiah:=6000; coin_units:=60000;
    WHEN 'RTX 3060' THEN rupiah:=7000; coin_units:=70000;
    WHEN 'RTX 5060' THEN rupiah:=8000; coin_units:=80000;
    ELSE RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_GPU_INVALID';
  END CASE;
  RETURN api.androiddb_v0_admin_agent_update_pc_manual(
    p_session_token,p_agent_device_id,p_display_name,p_gpu_class,rupiah,coin_units);
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_pair(text,text,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_update_pc(text,uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_agent_pair(text,text,text,text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_agent_update_pc(text,uuid,text,text) TO stardesk_v0_runtime;


-- Keep wallet reads and Admin wallet detail widened after the new denomination.
CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_coin_wallet(p_session_token text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  bal numeric(28,8);
  lots jsonb;
  unit_scale integer;
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT coin_scale INTO unit_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
  VALUES(c.rental_account_id) ON CONFLICT DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets
  WHERE rental_account_id=c.rental_account_id FOR UPDATE;
  bal:=private.androiddb_v0_expire_wallet(w.id);
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id',id,'original_coins',original_coins,'remaining_coins',remaining_coins,
    'expires_at',expires_at,'created_at',created_at
  ) ORDER BY expires_at,created_at),'[]'::jsonb) INTO lots
  FROM androiddb_v0.coin_lots
  WHERE wallet_id=w.id AND remaining_coins>0 AND expires_at>now();
  RETURN jsonb_build_object('ok',true,'balance',bal,'lots',lots,'coin_unit_scale',unit_scale,
    'server_time',now());
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_coin_history(
  p_session_token text,p_limit integer DEFAULT 50
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  led jsonb;
  ord jsonb;
  bal numeric(28,8);
  unit_scale integer;
  lim integer:=greatest(1,least(100,coalesce(p_limit,50)));
BEGIN
  c:=private.androiddb_v0_get_client(p_session_token);
  SELECT coin_scale INTO unit_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
  VALUES(c.rental_account_id) ON CONFLICT DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets
  WHERE rental_account_id=c.rental_account_id FOR UPDATE;
  bal:=private.androiddb_v0_expire_wallet(w.id);
  SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO led
  FROM (
    SELECT event_type,amount_coins,balance_after,reference_type,reference_id,created_at
    FROM androiddb_v0.coin_ledger
    WHERE wallet_id=w.id ORDER BY created_at DESC LIMIT lim
  ) x;
  SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO ord
  FROM (
    SELECT id,amount_rupiah,coin_amount,expiry_days,status,created_at,approved_at,expires_at
    FROM androiddb_v0.coin_topup_orders
    WHERE rental_account_id=c.rental_account_id ORDER BY created_at DESC LIMIT lim
  ) x;
  RETURN jsonb_build_object('ok',true,'balance',bal,'ledger',led,'orders',ord,
    'coin_unit_scale',unit_scale);
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_wallet(
  p_session_token text,p_rental_account_id uuid,p_history_limit integer DEFAULT 50
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  r androiddb_v0.rental_accounts%ROWTYPE;
  w androiddb_v0.coin_wallets%ROWTYPE;
  lim integer:=greatest(1,least(100,coalesce(p_history_limit,50)));
  v_balance numeric(28,8);
  v_lots jsonb;
  v_ledger jsonb;
  v_orders jsonb;
  unit_scale integer;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT coin_scale INTO unit_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  SELECT * INTO r FROM androiddb_v0.rental_accounts
  WHERE id=p_rental_account_id AND org_id=a.org_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_FOUND'; END IF;
  INSERT INTO androiddb_v0.coin_wallets(rental_account_id)
  VALUES(r.id) ON CONFLICT DO NOTHING;
  SELECT * INTO w FROM androiddb_v0.coin_wallets
  WHERE rental_account_id=r.id FOR UPDATE;
  v_balance:=private.androiddb_v0_expire_wallet(w.id);
  SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.expires_at,x.created_at),'[]'::jsonb) INTO v_lots
  FROM (
    SELECT id,original_coins,remaining_coins,expires_at,created_at
    FROM androiddb_v0.coin_lots WHERE wallet_id=w.id
    ORDER BY expires_at,created_at LIMIT lim
  ) x;
  SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO v_ledger
  FROM (
    SELECT event_type,amount_coins,balance_after,reference_type,reference_id,created_at
    FROM androiddb_v0.coin_ledger WHERE wallet_id=w.id
    ORDER BY created_at DESC LIMIT lim
  ) x;
  SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb) INTO v_orders
  FROM (
    SELECT id,amount_rupiah,coin_amount,expiry_days,status,created_at,expires_at,
      approved_at,rejection_reason
    FROM androiddb_v0.coin_topup_orders WHERE rental_account_id=r.id
    ORDER BY created_at DESC LIMIT lim
  ) x;
  RETURN jsonb_build_object(
    'ok',true,
    'rental_account',jsonb_build_object('id',r.id,'code',r.code,'client_label',r.client_label,'status',r.status),
    'wallet',jsonb_build_object('id',w.id,'balance',v_balance),
    'lots',v_lots,'ledger',v_ledger,'orders',v_orders,
    'coin_unit_scale',unit_scale,'server_time',now()
  );
END;
$function$;

COMMIT;
