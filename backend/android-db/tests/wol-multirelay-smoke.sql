-- End-to-end database contract test: PC explicitly chooses Relay A or B.
DO $$
DECLARE
  enrollment_a jsonb; enrollment_b jsonb;
  registered_a jsonb; registered_b jsonb;
  relay_token_a text; relay_token_b text;
  relay_id_a uuid; relay_id_b uuid;
  code_a jsonb; code_b jsonb; paired_a jsonb; paired_b jsonb;
  network_a jsonb; network_b jsonb;
  queued_a jsonb; command_a uuid;
  polled_a jsonb; polled_b jsonb;
  revoked jsonb; status_after jsonb;
  rotated_enrollment jsonb; rotated_registration jsonb; rotated_token text;
  retry_pair_code jsonb; paired_again jsonb;
BEGIN
  enrollment_a:=api.androiddb_v0_admin_wol_create_enrollment('test-admin-token');
  enrollment_b:=api.androiddb_v0_admin_wol_create_enrollment('test-admin-token');
  registered_a:=api.androiddb_v0_wol_relay_register(enrollment_a->>'code','Relay Cabang A',
    'installation-relay-a-0001','1.0.0','Android Relay A');
  registered_b:=api.androiddb_v0_wol_relay_register(enrollment_b->>'code','Relay Cabang B',
    'installation-relay-b-0001','1.0.0','Android Relay B');
  relay_token_a:=registered_a->>'relay_token';
  relay_token_b:=registered_b->>'relay_token';
  relay_id_a:=(registered_a->>'relay_id')::uuid;
  relay_id_b:=(registered_b->>'relay_id')::uuid;
  IF relay_token_a IS NULL OR relay_token_b IS NULL OR relay_id_a=relay_id_b THEN
    RAISE EXCEPTION 'WOL_RELAY_ENROLLMENT_FAILED';
  END IF;

  -- Pair sequentially: each relay issues one active, one-time code at a time.
  code_a:=api.androiddb_v0_wol_relay_create_pairing_code(relay_token_a);
  paired_a:=api.androiddb_v0_agent_pair_wol_relay('agent-token-a',code_a->>'code');
  -- Generate the next code from the same relay and attach the second PC.
  code_b:=api.androiddb_v0_wol_relay_create_pairing_code(relay_token_a);
  paired_b:=api.androiddb_v0_agent_pair_wol_relay('agent-token-b',code_b->>'code');
  IF paired_a->>'relay_id'<>relay_id_a::text OR paired_b->>'relay_id'<>relay_id_a::text THEN
    RAISE EXCEPTION 'MULTI_PC_SAME_RELAY_BINDING_FAILED';
  END IF;
  IF (SELECT count(*) FROM androiddb_v0.rental_pcs WHERE wol_relay_id=relay_id_a)<>2 THEN
    RAISE EXCEPTION 'RELAY_DID_NOT_RETAIN_BOTH_PC_BINDINGS';
  END IF;
  IF (SELECT count(*) FROM androiddb_v0.rental_pcs
      WHERE id IN ('30000000-0000-4000-8000-000000000001'::uuid,
                   '30000000-0000-4000-8000-000000000002'::uuid)
        AND wol_relay_id IS NOT NULL)<>2 THEN
    RAISE EXCEPTION 'PC_SINGLE_RELAY_BINDING_MISSING';
  END IF;

  network_a:=api.androiddb_v0_agent_update_wol_network(
    'agent-token-a','AA:BB:CC:DD:EE:01','192.168.1.255'::inet,9);
  network_b:=api.androiddb_v0_agent_update_wol_network(
    'agent-token-b','AA:BB:CC:DD:EE:02','10.0.0.255'::inet,9);

  queued_a:=api.androiddb_v0_admin_wol_enqueue(
    'test-admin-token','30000000-0000-4000-8000-000000000001');
  command_a:=(queued_a->>'command_id')::uuid;
  polled_a:=api.androiddb_v0_wol_relay_poll(relay_token_a);
  polled_b:=api.androiddb_v0_wol_relay_poll(relay_token_b);
  IF polled_a->'command'->>'id'<>command_a::text THEN
    RAISE EXCEPTION 'COMMAND_NOT_DELIVERED_TO_ASSIGNED_RELAY';
  END IF;
  IF polled_b->>'command' IS NOT NULL THEN
    RAISE EXCEPTION 'COMMAND_LEAKED_TO_OTHER_RELAY';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_agent_pair_wol_relay('agent-token-a',code_a->>'code');
    RAISE EXCEPTION 'PAIR_CODE_REPLAY_WAS_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='PAIR_CODE_REPLAY_WAS_ACCEPTED' THEN RAISE; END IF;
  END;

  revoked:=api.androiddb_v0_wol_relay_self_revoke(relay_token_a);
  SELECT api.androiddb_v0_agent_wol_relay_status('agent-token-a') INTO status_after;
  IF coalesce((status_after->>'paired')::boolean,true) IS NOT FALSE THEN
    RAISE EXCEPTION 'REVOKE_DID_NOT_CLEAR_PC_BINDING';
  END IF;
  IF EXISTS(SELECT 1 FROM androiddb_v0.rental_pcs WHERE wol_relay_id=relay_id_a) THEN
    RAISE EXCEPTION 'RELAY_REVOKE_DID_NOT_CLEAR_ALL_BOUND_PCS';
  END IF;
  IF EXISTS(SELECT 1 FROM androiddb_v0.wol_relay_commands
    WHERE id=command_a AND status<>'expired') THEN
    RAISE EXCEPTION 'REVOKE_DID_NOT_EXPIRE_COMMANDS';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_wol_relay_poll(relay_token_a);
    RAISE EXCEPTION 'REVOKED_TOKEN_WAS_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='REVOKED_TOKEN_WAS_ACCEPTED' THEN RAISE; END IF;
  END;

  rotated_enrollment:=api.androiddb_v0_admin_wol_create_enrollment('test-admin-token');
  rotated_registration:=api.androiddb_v0_wol_relay_register(rotated_enrollment->>'code','Relay Cabang A',
    'installation-relay-a-0001','1.0.1','Android Relay A');
  rotated_token:=rotated_registration->>'relay_token';
  IF (rotated_registration->>'relay_id')::uuid<>relay_id_a OR rotated_token=relay_token_a THEN
    RAISE EXCEPTION 'REVOKED_RELAY_TOKEN_ROTATION_FAILED';
  END IF;
  retry_pair_code:=api.androiddb_v0_wol_relay_create_pairing_code(rotated_token);
  paired_again:=api.androiddb_v0_agent_pair_wol_relay('agent-token-a',retry_pair_code->>'code');
  IF paired_again->>'relay_id'<>relay_id_a::text THEN
    RAISE EXCEPTION 'REPAIR_TO_NEW_TOKEN_FAILED';
  END IF;

  BEGIN
    PERFORM api.androiddb_v0_admin_wol_enqueue(
      'test-admin-token','30000000-0000-4000-8000-000000000003');
    RAISE EXCEPTION 'UNPAIRED_PC_WAS_ROUTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='UNPAIRED_PC_WAS_ROUTED' THEN RAISE; END IF;
  END;
END;
$$;
