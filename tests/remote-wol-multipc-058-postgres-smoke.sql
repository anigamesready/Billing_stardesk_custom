\set ON_ERROR_STOP on

-- DB058 regression: two PCs under one rental account use one shared Relay.
-- The Relay must receive both commands FIFO; neither PC blocks the other.
DO $remote_wol_same_account_058$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_pc_two uuid:=gen_random_uuid();
  v_agent_two uuid:=gen_random_uuid();
  v_relay_id uuid:=gen_random_uuid();
  v_relay_token text:='ci-remote-wol-058-same-account-shared-relay';
  v_first jsonb;
  v_second jsonb;
  v_retry jsonb;
  v_poll_one jsonb;
  v_poll_two jsonb;
  v_ack_one jsonb;
  v_ack_two jsonb;
  v_status_one jsonb;
  v_status_two jsonb;
  v_request_one uuid;
  v_request_two uuid;
  v_command_one uuid;
  v_command_two uuid;
  v_balance_before numeric;
  v_balance_after numeric;
  v_fresh_client uuid:=gen_random_uuid();
  v_fresh_client_token text:='ci-remote-wol-058-fresh-client-session';
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.org_id IS NULL OR f.pc_id IS NULL OR f.account_id IS NULL
     OR f.client_id IS NULL OR f.agent_id IS NULL OR f.wallet_id IS NULL
     OR f.lot_id IS NULL OR f.client_token IS NULL THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_FIXTURE_INCOMPLETE';
  END IF;

  IF (SELECT coin_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)<>1 THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_REQUIRES_COIN_SCALE_1';
  END IF;

  -- DB057 smoke rotates/revokes the baseline fixture token; establish an
  -- independent valid client session for this DB058 same-account multi-PC test.
  INSERT INTO androiddb_v0.client_sessions(id,rental_account_id,token_hash,expires_at)
  VALUES(
    v_fresh_client,f.account_id,
    encode(extensions.digest(convert_to(v_fresh_client_token,'UTF8'),'sha256'),'hex'),
    clock_timestamp()+interval '1 day'
  );
  f.client_id:=v_fresh_client;
  f.client_token:=v_fresh_client_token;

  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='remote_wol_058_test_reset'
  WHERE rental_account_id=f.account_id AND status IN ('requested','connected');

  UPDATE androiddb_v0.agent_devices
  SET status='offline',
      last_heartbeat_at=clock_timestamp()-interval '10 minutes',
      last_ui_monitor_at=clock_timestamp()-interval '10 minutes',
      stardesk_session_active=false,
      stardesk_session_state='idle'
  WHERE rental_pc_id=f.pc_id AND org_id=f.org_id AND revoked_at IS NULL;

  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=0 WHERE wallet_id=f.wallet_id;
  UPDATE androiddb_v0.coin_lots
  SET original_coins=2000,remaining_coins=2000,
      expires_at=clock_timestamp()+interval '7 days'
  WHERE id=f.lot_id AND wallet_id=f.wallet_id;
  UPDATE androiddb_v0.coin_wallets
  SET balance=2000,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;
  SELECT balance INTO v_balance_before
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;

  UPDATE androiddb_v0.stardesk_pairings
  SET status='captured',
      invite_url_ciphertext='ci-058-pc-one-invite',
      invite_url_nonce='1234567890abcdef',
      invite_url_tag='123456789012345678901234'
  WHERE rental_pc_id=f.pc_id AND org_id=f.org_id;

  INSERT INTO androiddb_v0.wol_relays(
    id,org_id,relay_name,installation_id,token_hash,status,last_seen_at,app_version,model
  ) VALUES(
    v_relay_id,f.org_id,'CI Same Account Shared Relay 058',
    'ci-same-account-relay-058',
    encode(extensions.digest(convert_to(v_relay_token,'UTF8'),'sha256'),'hex'),
    'online',clock_timestamp(),'ci-058','postgres-fixture'
  );

  UPDATE androiddb_v0.rental_pcs
  SET enabled=true,
      wol_relay_id=v_relay_id,
      wol_mac_address='AA:BB:CC:DD:58:01',
      wol_broadcast_address='192.168.58.255'::inet,
      wol_udp_port=9,
      wol_network_updated_at=clock_timestamp()
  WHERE id=f.pc_id AND org_id=f.org_id;

  INSERT INTO androiddb_v0.rental_pcs(
    id,org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units,enabled,
    wol_relay_id,wol_mac_address,wol_broadcast_address,wol_udp_port,wol_network_updated_at
  ) VALUES(
    v_pc_two,f.org_id,'CI Same Account PC 2','RTX 3060',7000,700,true,
    v_relay_id,'AA:BB:CC:DD:58:02','192.168.58.255'::inet,9,clock_timestamp()
  );

  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,status,last_heartbeat_at,
    last_ui_monitor_at,stardesk_session_active,stardesk_session_state
  ) VALUES(
    v_agent_two,f.org_id,v_pc_two,
    encode(extensions.digest(convert_to('ci-agent-058-same-account-pc2','UTF8'),'sha256'),'hex'),
    'offline',clock_timestamp()-interval '10 minutes',
    clock_timestamp()-interval '10 minutes',false,'idle'
  );

  INSERT INTO androiddb_v0.stardesk_pairings(
    rental_pc_id,org_id,stardesk_device_id,verification_ciphertext,
    verification_nonce,verification_tag,status,invite_url_ciphertext,
    invite_url_nonce,invite_url_tag,capture_fingerprint
  ) VALUES(
    v_pc_two,f.org_id,'861260058','encrypted-code-058','0123456789abcdef',
    '0123456789abcdefghijklmn','captured','encrypted-invite-058',
    '0123456789abcdef','0123456789abcdefghijklmn',repeat('f',64)
  );

  -- First PC is queued.
  v_first:=api.androiddb_v0_remote_wol_power_on(
    f.client_token,f.pc_id,'remote-wol-058-same-account-pc1'
  );
  IF coalesce((v_first->>'ok')::boolean,false) IS NOT TRUE
     OR v_first->>'status'<>'queued'
     OR (v_first->>'queue_position')::integer<>1
     OR (v_first->>'coin_debited')::numeric<>0 THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_PC1_ENQUEUE_FAILED: %',v_first;
  END IF;
  v_request_one:=(v_first->>'request_id')::uuid;
  v_command_one:=(v_first->>'command_id')::uuid;

  -- Same account, different PC, exact same Relay: must queue independently.
  v_second:=api.androiddb_v0_remote_wol_power_on(
    f.client_token,v_pc_two,'remote-wol-058-same-account-pc2'
  );
  IF coalesce((v_second->>'ok')::boolean,false) IS NOT TRUE
     OR v_second->>'status'<>'queued'
     OR (v_second->>'queue_position')::integer<>2
     OR (v_second->>'estimated_wait_seconds')::integer<>12
     OR (v_second->>'relay_id')::uuid IS DISTINCT FROM v_relay_id
     OR (v_second->>'coin_debited')::numeric<>0 THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_PC2_BLOCKED_OR_WRONG_QUEUE: %',v_second;
  END IF;
  v_request_two:=(v_second->>'request_id')::uuid;
  v_command_two:=(v_second->>'command_id')::uuid;

  -- A retry of PC 1 must reuse PC 1's own active request, not create a duplicate.
  v_retry:=api.androiddb_v0_remote_wol_power_on(
    f.client_token,f.pc_id,'remote-wol-058-same-account-pc1-retry'
  );
  IF (v_retry->>'request_id')::uuid IS DISTINCT FROM v_request_one
     OR coalesce((v_retry->>'reused_pending')::boolean,false) IS NOT TRUE
     OR (SELECT count(*) FROM androiddb_v0.remote_wol_power_requests
         WHERE rental_pc_id=f.pc_id
           AND status IN ('queued','delivered','packet_sent','waiting_for_pc'))<>1 THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_PC1_RETRY_CREATED_DUPLICATE: %',v_retry;
  END IF;

  IF (SELECT count(*) FROM androiddb_v0.remote_wol_power_requests
      WHERE rental_account_id=f.account_id
        AND rental_pc_id IN (f.pc_id,v_pc_two)
        AND status IN ('queued','delivered','packet_sent','waiting_for_pc'))<>2 THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_TWO_INDEPENDENT_REQUESTS_NOT_ACTIVE';
  END IF;

  -- Relay consumes exact target PC MACs in FIFO order.
  v_poll_one:=api.androiddb_v0_wol_relay_poll(v_relay_token);
  IF v_poll_one->'command'->>'id' IS DISTINCT FROM v_command_one::text
     OR v_poll_one->'command'->>'targetMac' IS DISTINCT FROM 'AA:BB:CC:DD:58:01' THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_PC1_FIFO_DELIVERY_FAILED: %',v_poll_one;
  END IF;
  v_ack_one:=api.androiddb_v0_wol_relay_ack(
    v_relay_token,v_command_one,'packet_sent','{"test":"pc1_packet_sent"}'::jsonb
  );
  IF coalesce((v_ack_one->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_PC1_ACK_FAILED: %',v_ack_one;
  END IF;

  v_poll_two:=api.androiddb_v0_wol_relay_poll(v_relay_token);
  IF v_poll_two->'command'->>'id' IS DISTINCT FROM v_command_two::text
     OR v_poll_two->'command'->>'targetMac' IS DISTINCT FROM 'AA:BB:CC:DD:58:02' THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_PC2_FIFO_DELIVERY_FAILED: %',v_poll_two;
  END IF;
  v_ack_two:=api.androiddb_v0_wol_relay_ack(
    v_relay_token,v_command_two,'packet_sent','{"test":"pc2_packet_sent"}'::jsonb
  );
  IF coalesce((v_ack_two->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_PC2_ACK_FAILED: %',v_ack_two;
  END IF;

  -- Both Windows Agents may report ready independently after their own packet.
  UPDATE androiddb_v0.agent_devices
  SET status='online',last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp(),
      stardesk_session_active=false,stardesk_session_state='idle'
  WHERE rental_pc_id IN (f.pc_id,v_pc_two)
    AND org_id=f.org_id AND revoked_at IS NULL;

  v_status_one:=api.androiddb_v0_remote_wol_power_status(f.client_token,v_request_one);
  v_status_two:=api.androiddb_v0_remote_wol_power_status(f.client_token,v_request_two);
  IF v_status_one->>'status'<>'pc_ready' THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_PC1_READY_CONFIRMATION_FAILED: %',v_status_one;
  END IF;
  IF v_status_two->>'status'<>'pc_ready' THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_PC2_READY_CONFIRMATION_FAILED: %',v_status_two;
  END IF;

  IF EXISTS (
    SELECT 1 FROM androiddb_v0.remote_wol_power_requests
    WHERE rental_account_id=f.account_id
      AND rental_pc_id IN (f.pc_id,v_pc_two)
      AND status IN ('queued','delivered','packet_sent','waiting_for_pc')
  ) THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_TERMINAL_REQUEST_STILL_LOCKED';
  END IF;

  SELECT balance INTO v_balance_after
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  IF v_balance_after IS DISTINCT FROM v_balance_before OR v_balance_after<>2000 THEN
    RAISE EXCEPTION 'REMOTE_WOL_MULTI_PC_058_COIN_BALANCE_CHANGED: before %, after %',
      v_balance_before,v_balance_after;
  END IF;
END;
$remote_wol_same_account_058$;

\echo 'PASS: same rental account can queue two PCs on one Relay; FIFO targets both correct MACs; same-PC retries reuse one request; Agent readiness is independent; Coin debit remains zero.'
