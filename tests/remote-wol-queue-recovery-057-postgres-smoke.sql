\set ON_ERROR_STOP on

-- This smoke runs after DB052/053 and DB056 on a disposable PostgreSQL DB.
-- It covers real Remote RPCs for two separate accounts/PCs sharing one Relay.
DO $remote_wol_queue_057_smoke$
DECLARE
  f e2e_coin_rp10_fixture%ROWTYPE;
  v_other_account uuid:=gen_random_uuid();
  v_other_pc uuid:=gen_random_uuid();
  v_other_agent uuid:=gen_random_uuid();
  v_other_client uuid:=gen_random_uuid();
  v_other_wallet uuid:=gen_random_uuid();
  v_other_lot uuid:=gen_random_uuid();
  v_new_client uuid:=gen_random_uuid();
  v_new_client_token text:='ci-remote-wol-057-new-session';
  v_other_client_token text:='ci-remote-wol-057-second-account';
  v_other_agent_token text:='ci-remote-wol-057-second-agent';
  v_relay_id uuid:=gen_random_uuid();
  v_relay_token text:='ci-remote-wol-057-shared-relay-token';
  v_first jsonb;
  v_retry jsonb;
  v_after_timeout jsonb;
  v_status jsonb;
  v_second jsonb;
  v_poll_one jsonb;
  v_poll_two jsonb;
  v_ack_one jsonb;
  v_ack_two jsonb;
  v_request_one uuid;
  v_request_two uuid;
  v_command_one uuid;
  v_command_two uuid;
  v_balance_one numeric;
  v_balance_two numeric;
  v_pc_one_name text;
  v_pc_two_name text;
  v_error text;
BEGIN
  SELECT * INTO f FROM e2e_coin_rp10_fixture;
  IF f.org_id IS NULL OR f.pc_id IS NULL OR f.account_id IS NULL
     OR f.client_id IS NULL OR f.agent_id IS NULL OR f.wallet_id IS NULL
     OR f.lot_id IS NULL THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_FIXTURE_INCOMPLETE';
  END IF;

  IF (SELECT coin_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)<>1 THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_REQUIRES_NATIVE_COIN_SCALE_1';
  END IF;

  -- Ensure the first fixture PC is offline, idle, has a captured StarDesk
  -- identity, and has enough Coin. Power On is eligibility-gated but free.
  UPDATE androiddb_v0.coin_rental_sessions
  SET status='ended',ended_at=clock_timestamp(),end_reason='remote_wol_057_test_reset'
  WHERE rental_account_id=f.account_id AND status IN ('requested','connected');

  UPDATE androiddb_v0.agent_devices
  SET status='offline',
      last_heartbeat_at=clock_timestamp()-interval '10 minutes',
      last_ui_monitor_at=clock_timestamp()-interval '10 minutes',
      stardesk_session_active=false,
      stardesk_session_state='idle'
  WHERE rental_pc_id=f.pc_id AND org_id=f.org_id AND revoked_at IS NULL;

  UPDATE androiddb_v0.coin_lots
  SET remaining_coins=0
  WHERE wallet_id=f.wallet_id;
  UPDATE androiddb_v0.coin_lots
  SET original_coins=2000,remaining_coins=2000,
      expires_at=clock_timestamp()+interval '7 days'
  WHERE id=f.lot_id AND wallet_id=f.wallet_id;
  UPDATE androiddb_v0.coin_wallets
  SET balance=2000,updated_at=clock_timestamp()
  WHERE id=f.wallet_id;

  UPDATE androiddb_v0.stardesk_pairings
  SET status='captured',
      invite_url_ciphertext='ci-057-first-pc-invite',
      invite_url_nonce='1234567890abcdef',
      invite_url_tag='123456789012345678901234'
  WHERE rental_pc_id=f.pc_id AND org_id=f.org_id;

  -- Register one shared Relay for both PCs.
  INSERT INTO androiddb_v0.wol_relays(
    id,org_id,relay_name,installation_id,token_hash,status,last_seen_at,app_version,model
  ) VALUES(
    v_relay_id,f.org_id,'CI Shared Relay 057','ci-shared-relay-installation-057',
    encode(extensions.digest(convert_to(v_relay_token,'UTF8'),'sha256'),'hex'),
    'online',clock_timestamp(),'ci-057','postgres-fixture'
  );

  UPDATE androiddb_v0.rental_pcs
  SET enabled=true,
      wol_relay_id=v_relay_id,
      wol_mac_address='AA:BB:CC:DD:EE:57',
      wol_broadcast_address='192.168.1.255'::inet,
      wol_udp_port=9,
      wol_network_updated_at=clock_timestamp()
  WHERE id=f.pc_id AND org_id=f.org_id;

  -- Create a second independent rental account, PC, Agent, wallet and session.
  INSERT INTO androiddb_v0.rental_accounts(id,org_id,code,status)
  VALUES(v_other_account,f.org_id,'TEST-WOL-QUEUE-057-SECOND','active');

  INSERT INTO androiddb_v0.rental_pcs(
    id,org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units,enabled,
    wol_relay_id,wol_mac_address,wol_broadcast_address,wol_udp_port,wol_network_updated_at
  ) VALUES(
    v_other_pc,f.org_id,'CI Remote WoL PC 2','RTX 3060',7000,700,true,
    v_relay_id,'AA:BB:CC:DD:EE:58','192.168.1.255'::inet,9,clock_timestamp()
  );

  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,status,last_heartbeat_at,
    last_ui_monitor_at,stardesk_session_active,stardesk_session_state
  ) VALUES(
    v_other_agent,f.org_id,v_other_pc,
    encode(extensions.digest(convert_to(v_other_agent_token,'UTF8'),'sha256'),'hex'),
    'offline',clock_timestamp()-interval '10 minutes',
    clock_timestamp()-interval '10 minutes',false,'idle'
  );

  INSERT INTO androiddb_v0.stardesk_pairings(
    rental_pc_id,org_id,stardesk_device_id,verification_ciphertext,
    verification_nonce,verification_tag,status,invite_url_ciphertext,
    invite_url_nonce,invite_url_tag,capture_fingerprint
  ) VALUES(
    v_other_pc,f.org_id,'861260158','encrypted-code-057','0123456789abcdef',
    '0123456789abcdefghijklmn','captured','encrypted-invite-057',
    '0123456789abcdef','0123456789abcdefghijklmn',repeat('e',64)
  );

  INSERT INTO androiddb_v0.client_sessions(id,rental_account_id,token_hash,expires_at)
  VALUES(
    v_other_client,v_other_account,
    encode(extensions.digest(convert_to(v_other_client_token,'UTF8'),'sha256'),'hex'),
    clock_timestamp()+interval '1 day'
  );

  INSERT INTO androiddb_v0.coin_wallets(id,rental_account_id,balance)
  VALUES(v_other_wallet,v_other_account,2000);

  INSERT INTO androiddb_v0.coin_lots(
    id,wallet_id,original_coins,remaining_coins,expires_at
  ) VALUES(
    v_other_lot,v_other_wallet,2000,2000,clock_timestamp()+interval '7 days'
  );

  -- Request #1: the first tap creates exactly one durable queue item.
  SELECT balance INTO v_balance_one
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;

  v_first:=api.androiddb_v0_remote_wol_power_on(
    f.client_token,f.pc_id,'remote-wol-057-initial-request'
  );

  IF coalesce((v_first->>'ok')::boolean,false) IS NOT TRUE
     OR v_first->>'status'<>'queued'
     OR (v_first->>'coin_debited')::numeric<>0
     OR (v_first->>'queue_position')::integer<>1
     OR (v_first->>'queue_limit')::integer<>32 THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_FIRST_REQUEST_FAILED: %',v_first;
  END IF;

  v_request_one:=(v_first->>'request_id')::uuid;
  v_command_one:=(v_first->>'command_id')::uuid;

  IF (v_first->>'expires_at')::timestamptz < clock_timestamp()+interval '29 minutes' THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_COMMAND_TTL_TOO_SHORT: %',v_first;
  END IF;

  -- Repeated tap with a NEW idempotency key must reuse the same active request;
  -- it must not hit the unique partial index and turn into DUPLICATE_VALUE.
  UPDATE androiddb_v0.remote_wol_power_requests
  SET created_at=clock_timestamp()-interval '3 minutes'
  WHERE id=v_request_one;

  v_retry:=api.androiddb_v0_remote_wol_power_on(
    f.client_token,f.pc_id,'remote-wol-057-retry-new-key'
  );

  IF (v_retry->>'request_id')::uuid IS DISTINCT FROM v_request_one
     OR coalesce((v_retry->>'reused_pending')::boolean,false) IS NOT TRUE
     OR (SELECT count(*) FROM androiddb_v0.remote_wol_power_requests
         WHERE rental_pc_id=f.pc_id
           AND status IN ('queued','delivered','packet_sent','waiting_for_pc'))<>1 THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_NEW_KEY_DID_NOT_REUSE_PENDING: %',v_retry;
  END IF;

  -- Simulate a WebView restart/new client session for the same rental account.
  -- A new login revokes the old client token before creating its replacement.
  UPDATE androiddb_v0.client_sessions
  SET revoked_at=clock_timestamp()
  WHERE id=f.client_id;

  INSERT INTO androiddb_v0.client_sessions(id,rental_account_id,token_hash,expires_at)
  VALUES(
    v_new_client,f.account_id,
    encode(extensions.digest(convert_to(v_new_client_token,'UTF8'),'sha256'),'hex'),
    clock_timestamp()+interval '1 day'
  );

  -- Same Android-Keystore idempotency key must recover the original request
  -- even though the old client session has been revoked and rotated.
  v_after_timeout:=api.androiddb_v0_remote_wol_power_on(
    v_new_client_token,f.pc_id,'remote-wol-057-initial-request'
  );

  IF (v_after_timeout->>'request_id')::uuid IS DISTINCT FROM v_request_one
     OR coalesce((v_after_timeout->>'reused_pending')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_KEY_NOT_RECOVERABLE_AFTER_SESSION_ROTATION: %',v_after_timeout;
  END IF;

  -- A different key also reuses the existing active request for the same PC.
  v_retry:=api.androiddb_v0_remote_wol_power_on(
    v_new_client_token,f.pc_id,'remote-wol-057-new-session-key'
  );

  IF (v_retry->>'request_id')::uuid IS DISTINCT FROM v_request_one
     OR coalesce((v_retry->>'reused_pending')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_NEW_KEY_AFTER_SESSION_ROTATION_CREATED_DUPLICATE: %',v_retry;
  END IF;

  v_status:=api.androiddb_v0_remote_wol_power_status(v_new_client_token,v_request_one);
  IF v_status->>'status'<>'queued' THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_STATUS_NOT_RECOVERABLE_BY_NEW_SESSION: %',v_status;
  END IF;

  -- Request #2: another rental account targets another PC on the exact same
  -- Relay. It must join the same FIFO queue with its own PC MAC.
  SELECT balance INTO v_balance_two
  FROM androiddb_v0.coin_wallets WHERE id=v_other_wallet;

  v_second:=api.androiddb_v0_remote_wol_power_on(
    v_other_client_token,v_other_pc,'remote-wol-057-second-account'
  );

  IF coalesce((v_second->>'ok')::boolean,false) IS NOT TRUE
     OR v_second->>'status'<>'queued'
     OR (v_second->>'queue_position')::integer<>2
     OR (v_second->>'estimated_wait_seconds')::integer<>12
     OR (v_second->>'relay_id')::uuid IS DISTINCT FROM v_relay_id THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_SECOND_PC_NOT_QUEUED_ON_SHARED_RELAY: %',v_second;
  END IF;

  v_request_two:=(v_second->>'request_id')::uuid;
  v_command_two:=(v_second->>'command_id')::uuid;

  -- Both RPCs run inside this same DO transaction, so DEFAULT now() would
  -- give both rows the same transaction timestamp. DB057 must stamp actual
  -- enqueue time after acquiring the Relay lock.
  IF NOT (
    SELECT first_command.created_at < second_command.created_at
    FROM androiddb_v0.wol_relay_commands first_command
    CROSS JOIN androiddb_v0.wol_relay_commands second_command
    WHERE first_command.id=v_command_one
      AND second_command.id=v_command_two
  ) THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_ENQUEUE_TIMESTAMP_NOT_STRICTLY_FIFO';
  END IF;

  -- One poll delivers PC 1 first. ACK releases the worker to the next command.
  v_poll_one:=api.androiddb_v0_wol_relay_poll(v_relay_token);
  IF v_poll_one->'command'->>'id' IS DISTINCT FROM v_command_one::text
     OR v_poll_one->'command'->>'targetMac' IS DISTINCT FROM 'AA:BB:CC:DD:EE:57' THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_FIRST_FIFO_COMMAND_WRONG_PC: %',v_poll_one;
  END IF;

  v_ack_one:=api.androiddb_v0_wol_relay_ack(
    v_relay_token,v_command_one,'packet_sent','{"test":"pc1_sent"}'::jsonb
  );
  IF coalesce((v_ack_one->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_FIRST_ACK_FAILED: %',v_ack_one;
  END IF;

  -- Duplicate ACK after a lost HTTP response is idempotent and cannot downgrade state.
  v_ack_one:=api.androiddb_v0_wol_relay_ack(
    v_relay_token,v_command_one,'packet_sent','{"test":"pc1_ack_retry"}'::jsonb
  );
  IF coalesce((v_ack_one->>'idempotent')::boolean,false) IS NOT TRUE
     OR (SELECT status FROM androiddb_v0.wol_relay_commands WHERE id=v_command_one)<>'packet_sent' THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_ACK_RETRY_NOT_IDEMPOTENT: %',v_ack_one;
  END IF;

  v_poll_two:=api.androiddb_v0_wol_relay_poll(v_relay_token);
  IF v_poll_two->'command'->>'id' IS DISTINCT FROM v_command_two::text
     OR v_poll_two->'command'->>'targetMac' IS DISTINCT FROM 'AA:BB:CC:DD:EE:58' THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_SECOND_FIFO_COMMAND_WRONG_PC: %',v_poll_two;
  END IF;

  v_ack_two:=api.androiddb_v0_wol_relay_ack(
    v_relay_token,v_command_two,'packet_sent','{"test":"pc2_sent"}'::jsonb
  );
  IF coalesce((v_ack_two->>'ok')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_SECOND_ACK_FAILED: %',v_ack_two;
  END IF;

  -- A new Agent heartbeat, fresh UI monitor and a captured StarDesk identity
  -- are all required; packet_sent alone must never unlock PLAY.
  UPDATE androiddb_v0.agent_devices
  SET status='online',last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp(),
      stardesk_session_active=false,stardesk_session_state='idle'
  WHERE rental_pc_id=f.pc_id AND org_id=f.org_id AND revoked_at IS NULL;

  UPDATE androiddb_v0.agent_devices
  SET status='online',last_heartbeat_at=clock_timestamp(),
      last_ui_monitor_at=clock_timestamp(),
      stardesk_session_active=false,stardesk_session_state='idle'
  WHERE rental_pc_id=v_other_pc AND org_id=f.org_id AND revoked_at IS NULL;

  v_status:=api.androiddb_v0_remote_wol_power_status(v_new_client_token,v_request_one);
  IF v_status->>'status'<>'pc_ready' THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_PC1_READY_CONFIRMATION_FAILED: %',v_status;
  END IF;

  v_status:=api.androiddb_v0_remote_wol_power_status(v_other_client_token,v_request_two);
  IF v_status->>'status'<>'pc_ready' THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_PC2_READY_CONFIRMATION_FAILED: %',v_status;
  END IF;

  IF EXISTS (
    SELECT 1 FROM androiddb_v0.remote_wol_power_requests
    WHERE rental_account_id IN (f.account_id,v_other_account)
      AND status IN ('queued','delivered','packet_sent','waiting_for_pc')
  ) THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_TERMINAL_REQUEST_STILL_ACTIVE';
  END IF;

  SELECT balance INTO v_balance_one
  FROM androiddb_v0.coin_wallets WHERE id=f.wallet_id;
  SELECT balance INTO v_balance_two
  FROM androiddb_v0.coin_wallets WHERE id=v_other_wallet;

  IF v_balance_one<>2000 OR v_balance_two<>2000 THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_COIN_WAS_DEBITED: account1 %, account2 %',
      v_balance_one,v_balance_two;
  END IF;

  -- Simulate full capacity without waiting for real Relay time. A 33rd
  -- request must receive an explicit queue-full result, never a raw 23505.
  UPDATE androiddb_v0.agent_devices
  SET status='offline',
      last_heartbeat_at=clock_timestamp()-interval '10 minutes',
      last_ui_monitor_at=clock_timestamp()-interval '10 minutes'
  WHERE id=v_other_agent;

  INSERT INTO androiddb_v0.wol_relay_commands(
    org_id,relay_id,rental_pc_id,target_mac,broadcast_address,udp_port,
    target_device_name,status,expires_at,created_by
  )
  SELECT f.org_id,v_relay_id,f.pc_id,
         'AA:BB:CC:DD:EE:'||lpad(n::text,2,'0'),
         '192.168.1.255'::inet,9,'CI queue capacity '||n,
         'queued',clock_timestamp()+interval '30 minutes',NULL
  FROM generate_series(1,32) AS n;

  BEGIN
    PERFORM api.androiddb_v0_remote_wol_power_on(
      v_other_client_token,v_other_pc,'remote-wol-057-capacity-check'
    );
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_ACCEPTED_REQUEST_OVER_QUEUE_LIMIT';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_error=MESSAGE_TEXT;
    IF v_error<>'ANDROIDDB_V0_REMOTE_WOL_RELAY_QUEUE_FULL' THEN
      RAISE;
    END IF;
  END;

  IF (SELECT count(*) FROM androiddb_v0.remote_wol_power_requests
      WHERE rental_account_id IN (f.account_id,v_other_account)
        AND status IN ('queued','delivered','packet_sent','waiting_for_pc'))<>0 THEN
    RAISE EXCEPTION 'REMOTE_WOL_QUEUE_057_TERMINAL_REQUESTS_REMAIN_ACTIVE';
  END IF;

  -- Remove only the synthetic capacity-fill commands created by this smoke.
  -- Without this cleanup, the next DB058 test correctly sees PC1's queue occupied.
  DELETE FROM androiddb_v0.wol_relay_commands
  WHERE relay_id=v_relay_id
    AND target_device_name LIKE 'CI queue capacity %';
END;
$remote_wol_queue_057_smoke$;

\echo 'PASS: DB057 retries reuse the same PC request; the same Keystore key recovers across new client sessions; two accounts and PCs share one FIFO Relay; ACK retries are idempotent; PC-ready proof is required; Coin is not debited; queue capacity is explicit.';
