-- End-to-end database contract test:
-- separate relays remain isolated, and one selected relay can serve multiple PCs.
DO $$
DECLARE
  enrollment_a jsonb;
  enrollment_b jsonb;
  registered_a jsonb;
  registered_b jsonb;
  relay_token_a text;
  relay_token_b text;
  relay_id_a uuid;
  relay_id_b uuid;
  code_a jsonb;
  code_b jsonb;
  code_a_second jsonb;
  paired_a jsonb;
  paired_b jsonb;
  paired_b_shared jsonb;
  network_a jsonb;
  network_b jsonb;
  admin_relays jsonb;
  paired_pc_count integer;
  queued_a jsonb;
  queued_b jsonb;
  command_a uuid;
  command_b uuid;
  polled_a_first jsonb;
  polled_a_second jsonb;
  polled_b jsonb;
  revoked jsonb;
  status_after_a jsonb;
  status_after_b jsonb;
  rotated_enrollment jsonb;
  rotated_registration jsonb;
  rotated_token text;
  retry_pair_code jsonb;
  paired_again jsonb;
BEGIN
  enrollment_a:=api.androiddb_v0_admin_wol_create_enrollment('test-admin-token');
  enrollment_b:=api.androiddb_v0_admin_wol_create_enrollment('test-admin-token');

  registered_a:=api.androiddb_v0_wol_relay_register(
    enrollment_a->>'code','Relay Lokasi A','installation-relay-a-0001','1.0.0','Android Relay A'
  );
  registered_b:=api.androiddb_v0_wol_relay_register(
    enrollment_b->>'code','Relay Lokasi B','installation-relay-b-0001','1.0.0','Android Relay B'
  );

  relay_token_a:=registered_a->>'relay_token';
  relay_token_b:=registered_b->>'relay_token';
  relay_id_a:=(registered_a->>'relay_id')::uuid;
  relay_id_b:=(registered_b->>'relay_id')::uuid;
  IF relay_token_a IS NULL OR relay_token_b IS NULL OR relay_id_a=relay_id_b THEN
    RAISE EXCEPTION 'WOL_RELAY_ENROLLMENT_FAILED';
  END IF;

  -- PC A selects Relay A; PC B initially selects Relay B.
  code_a:=api.androiddb_v0_wol_relay_create_pairing_code(relay_token_a);
  code_b:=api.androiddb_v0_wol_relay_create_pairing_code(relay_token_b);
  paired_a:=api.androiddb_v0_agent_pair_wol_relay('agent-token-a',code_a->>'code');
  paired_b:=api.androiddb_v0_agent_pair_wol_relay('agent-token-b',code_b->>'code');
  IF paired_a->>'relay_id' IS DISTINCT FROM relay_id_a::text OR paired_b->>'relay_id' IS DISTINCT FROM relay_id_b::text THEN
    RAISE EXCEPTION 'PC_EXPLICIT_RELAY_BINDING_FAILED';
  END IF;

  -- Re-pair PC B to Relay A. This must work while PC A remains bound to Relay A.
  code_a_second:=api.androiddb_v0_wol_relay_create_pairing_code(relay_token_a);
  paired_b_shared:=api.androiddb_v0_agent_pair_wol_relay('agent-token-b',code_a_second->>'code');
  IF paired_b_shared->>'relay_id' IS DISTINCT FROM relay_id_a::text THEN
    RAISE EXCEPTION 'ONE_RELAY_MULTI_PC_PAIRING_FAILED';
  END IF;

  admin_relays:=api.androiddb_v0_admin_wol_relays('test-admin-token');
  SELECT jsonb_array_length(x.item->'paired_pcs')
    INTO paired_pc_count
  FROM jsonb_array_elements(admin_relays->'relays') AS x(item)
  WHERE x.item->>'relay_id'=relay_id_a::text;
  IF coalesce(paired_pc_count,0)<>2 THEN
    RAISE EXCEPTION 'ADMIN_RELAY_PC_LIST_NOT_MULTI_PC: %',paired_pc_count;
  END IF;

  network_a:=api.androiddb_v0_agent_update_wol_network(
    'agent-token-a','AA:BB:CC:DD:EE:01','192.168.1.255'::inet,9
  );
  network_b:=api.androiddb_v0_agent_update_wol_network(
    'agent-token-b','AA:BB:CC:DD:EE:02','192.168.1.255'::inet,9
  );

  -- Two commands for different PCs are queued to the same relay and delivered FIFO.
  queued_a:=api.androiddb_v0_admin_wol_enqueue(
    'test-admin-token','30000000-0000-4000-8000-000000000001'
  );
  queued_b:=api.androiddb_v0_admin_wol_enqueue(
    'test-admin-token','30000000-0000-4000-8000-000000000002'
  );
  command_a:=(queued_a->>'command_id')::uuid;
  command_b:=(queued_b->>'command_id')::uuid;

  polled_a_first:=api.androiddb_v0_wol_relay_poll(relay_token_a);
  polled_a_second:=api.androiddb_v0_wol_relay_poll(relay_token_a);
  IF NOT (
    (polled_a_first->'command'->>'id' IS NOT DISTINCT FROM command_a::text
      AND polled_a_second->'command'->>'id' IS NOT DISTINCT FROM command_b::text)
    OR
    (polled_a_first->'command'->>'id' IS NOT DISTINCT FROM command_b::text
      AND polled_a_second->'command'->>'id' IS NOT DISTINCT FROM command_a::text)
  ) THEN
    RAISE EXCEPTION 'BOTH_PC_COMMANDS_NOT_DELIVERED_TO_SHARED_RELAY';
  END IF;

  polled_b:=api.androiddb_v0_wol_relay_poll(relay_token_b);
  IF polled_b->>'command' IS NOT NULL THEN
    RAISE EXCEPTION 'COMMAND_LEAKED_TO_OTHER_RELAY';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_agent_pair_wol_relay('agent-token-a',code_a->>'code');
    RAISE EXCEPTION 'PAIR_CODE_REPLAY_WAS_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='PAIR_CODE_REPLAY_WAS_ACCEPTED' THEN RAISE; END IF;
  END;

  -- Revoking a shared relay must detach every PC bound to it and expire its queue.
  revoked:=api.androiddb_v0_wol_relay_self_revoke(relay_token_a);
  status_after_a:=api.androiddb_v0_agent_wol_relay_status('agent-token-a');
  status_after_b:=api.androiddb_v0_agent_wol_relay_status('agent-token-b');
  IF coalesce((status_after_a->>'paired')::boolean,true) IS NOT FALSE
     OR coalesce((status_after_b->>'paired')::boolean,true) IS NOT FALSE THEN
    RAISE EXCEPTION 'REVOKE_DID_NOT_CLEAR_ALL_SHARED_RELAY_BINDINGS';
  END IF;
  IF EXISTS (
    SELECT 1 FROM androiddb_v0.wol_relay_commands
    WHERE id IN (command_a,command_b) AND status<>'expired'
  ) THEN
    RAISE EXCEPTION 'REVOKE_DID_NOT_EXPIRE_ALL_SHARED_RELAY_COMMANDS';
  END IF;

  -- Re-enrollment rotates the relay bearer token but preserves relay identity.
  rotated_enrollment:=api.androiddb_v0_admin_wol_create_enrollment('test-admin-token');
  rotated_registration:=api.androiddb_v0_wol_relay_register(
    rotated_enrollment->>'code','Relay Lokasi A','installation-relay-a-0001','1.0.1','Android Relay A'
  );
  rotated_token:=rotated_registration->>'relay_token';
  IF (rotated_registration->>'relay_id')::uuid IS DISTINCT FROM relay_id_a OR rotated_token IS NULL OR rotated_token=relay_token_a THEN
    RAISE EXCEPTION 'REVOKED_RELAY_TOKEN_ROTATION_FAILED';
  END IF;

  retry_pair_code:=api.androiddb_v0_wol_relay_create_pairing_code(rotated_token);
  paired_again:=api.androiddb_v0_agent_pair_wol_relay('agent-token-a',retry_pair_code->>'code');
  IF paired_again->>'relay_id' IS DISTINCT FROM relay_id_a::text THEN
    RAISE EXCEPTION 'REPAIR_TO_NEW_TOKEN_FAILED';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_admin_wol_enqueue(
      'test-admin-token','30000000-0000-4000-8000-000000000003'
    );
    RAISE EXCEPTION 'UNPAIRED_PC_WAS_ROUTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='UNPAIRED_PC_WAS_ROUTED' THEN RAISE; END IF;
  END;
END;
$$;
