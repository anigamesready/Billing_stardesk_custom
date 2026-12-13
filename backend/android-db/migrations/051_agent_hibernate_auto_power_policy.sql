-- StarDesk Custom 051: add Hibernate, persistent Auto Sleep/Hibernate policy,
-- and a fail-closed Windows power guard without adding or renaming any RPC route.
BEGIN;

DO $agent_power_049_preflight$
DECLARE
  v_constraint text;
  v_enqueue text;
  v_heartbeat text;
BEGIN
  IF to_regclass('androiddb_v0.agent_commands') IS NULL
     OR to_regclass('androiddb_v0.agent_devices') IS NULL
     OR to_regclass('androiddb_v0.coin_rental_sessions') IS NULL
     OR to_regclass('remote_play.sessions') IS NULL THEN
    RAISE EXCEPTION 'AGENT_POWER_049_REQUIRES_EXISTING_WINDOWS_AGENT_AND_REMOTE_DOMAINS';
  END IF;

  IF to_regprocedure('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_heartbeat(text,text,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'AGENT_POWER_049_REQUIRED_RPC_FUNCTION_MISSING';
  END IF;

  SELECT pg_get_constraintdef(oid) INTO v_constraint
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND conname='androiddb_v0_agent_commands_command_check'
    AND contype='c';

  IF v_constraint IS NULL OR v_constraint NOT ILIKE '%sleep%' THEN
    RAISE EXCEPTION 'AGENT_POWER_049_REQUIRES_RECOGNIZED_DB048_COMMAND_CONSTRAINT';
  ELSIF v_constraint ILIKE '%hibernate%' AND v_constraint ILIKE '%power_policy%' THEN
    NULL; -- A fully installed 049 constraint.
  ELSIF v_constraint NOT ILIKE '%hibernate%' AND v_constraint NOT ILIKE '%power_policy%' THEN
    NULL; -- The recognized 048 predecessor.
  ELSE
    RAISE EXCEPTION 'AGENT_POWER_049_MIXED_COMMAND_CONSTRAINT_STATE';
  END IF;

  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_enqueue;
  SELECT pg_get_functiondef(
    'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure
  ) INTO v_heartbeat;

  IF position('hibernate' IN v_enqueue)>0 AND
     position('power_policy' IN v_enqueue)>0 AND
     position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_enqueue)>0 AND
     position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN v_enqueue)>0 AND
     position('sleep_after_minutes' IN v_enqueue)>0 AND
     position('power_guard' IN v_heartbeat)>0 THEN
    NULL; -- A fully installed 049 is safe to run again.
  ELSIF position('sleep' IN v_enqueue)>0 AND
        position('hibernate' IN v_enqueue)=0 AND
        position('power_policy' IN v_enqueue)=0 AND
        position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_enqueue)>0 AND
        position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN v_enqueue)>0 AND
        position('remote_play.sessions' IN v_heartbeat)>0 THEN
    -- Recognized DB050 Sleep implementation. Some deployed DB048 baselines
    -- already expose power_guard from an earlier heartbeat revision; DB051
    -- replaces the heartbeat body below, so requiring power_guard to be absent
    -- incorrectly rejects that safe predecessor. Require the actual Remote
    -- Play guard instead and let postflight verify the final implementation.
  ELSE
    RAISE EXCEPTION 'AGENT_POWER_049_MIXED_OR_UNRECOGNIZED_FUNCTION_STATE';
  END IF;
END;
$agent_power_049_preflight$;

DO $agent_power_049_command_constraint$
DECLARE
  v_constraint text;
BEGIN
  SELECT pg_get_constraintdef(oid) INTO v_constraint
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND conname='androiddb_v0_agent_commands_command_check'
    AND contype='c';

  IF v_constraint ILIKE '%hibernate%' AND v_constraint ILIKE '%power_policy%'
     AND v_constraint ILIKE '%sleep%' THEN
    NULL;
  ELSE
    IF v_constraint IS NULL OR v_constraint NOT ILIKE '%sleep%' THEN
      RAISE EXCEPTION 'AGENT_POWER_049_COMMAND_CONSTRAINT_STATE_INVALID';
    END IF;
    ALTER TABLE androiddb_v0.agent_commands
      DROP CONSTRAINT androiddb_v0_agent_commands_command_check;
    ALTER TABLE androiddb_v0.agent_commands
      ADD CONSTRAINT androiddb_v0_agent_commands_command_check
      CHECK (command IN ('message','logoff','restart','shutdown','sleep','hibernate','power_policy'));
  END IF;
END;
$agent_power_049_command_constraint$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_enqueue_command(
  p_session_token text,p_agent_device_id uuid,p_command text,p_payload jsonb DEFAULT '{}'::jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
  cmd text:=lower(btrim(coalesce(p_command,'')));
  body jsonb:=coalesce(p_payload,'{}'::jsonb);
  command_id uuid;
  msg text;
  sleep_minutes integer;
  hibernate_minutes integer;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF cmd NOT IN ('message','logoff','restart','shutdown','sleep','hibernate','power_policy') THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_COMMAND_INVALID';
  END IF;

  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE id=p_agent_device_id AND org_id=a.org_id AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_NOT_FOUND'; END IF;

  IF d.last_heartbeat_at IS NULL OR d.last_heartbeat_at<=now()-interval '60 seconds' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_OFFLINE';
  END IF;

  -- Both immediate power actions fail closed while any Coin or Remote Play
  -- session in the organization is active. Remote Play has no safe per-PC link.
  IF cmd IN ('sleep','hibernate') AND EXISTS (
    SELECT 1
    FROM androiddb_v0.coin_rental_sessions s
    WHERE s.agent_device_id=d.id
      AND s.status IN ('requested','connected')
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION';
  END IF;

  IF cmd IN ('sleep','hibernate') AND EXISTS (
    SELECT 1
    FROM remote_play.sessions s
    WHERE s.org_id=d.org_id
      AND s.status IN ('starting','active')
      AND s.settled_at IS NULL
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION';
  END IF;

  IF cmd='message' THEN
    msg:=btrim(coalesce(body->>'message',''));
    IF length(msg) NOT BETWEEN 1 AND 240 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_MESSAGE_INVALID';
    END IF;
    body:=jsonb_build_object('message',msg);
  ELSIF cmd='power_policy' THEN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR coalesce(body->>'sleep_after_minutes','') !~ '^(0|[1-9][0-9]{0,3})$'
       OR coalesce(body->>'hibernate_after_minutes','') !~ '^(0|[1-9][0-9]{0,4})$' THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_POWER_POLICY_INVALID';
    END IF;
    sleep_minutes:=(body->>'sleep_after_minutes')::integer;
    hibernate_minutes:=(body->>'hibernate_after_minutes')::integer;
    IF sleep_minutes NOT BETWEEN 0 AND 1440
       OR hibernate_minutes NOT BETWEEN 0 AND 10080
       OR (hibernate_minutes>0 AND sleep_minutes=0) THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_POWER_POLICY_OUT_OF_RANGE';
    END IF;
    body:=jsonb_build_object(
      'sleep_after_minutes',sleep_minutes,
      'hibernate_after_minutes',hibernate_minutes
    );
  ELSE
    body:='{}'::jsonb;
  END IF;

  INSERT INTO androiddb_v0.agent_commands(
    org_id,agent_device_id,command,payload,created_by,expires_at
  )
  VALUES(a.org_id,p_agent_device_id,cmd,body,a.auth_user_id,
    now()+CASE WHEN cmd IN ('sleep','hibernate') THEN interval '7 days' ELSE interval '3 minutes' END)
  RETURNING id INTO command_id;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  )
  VALUES(a.org_id,'admin',a.auth_user_id::text,'agent_command_queued',command_id::text,
    jsonb_build_object('agent_device_id',p_agent_device_id,'command',cmd,'payload',body));

  RETURN jsonb_build_object(
    'ok',true,'command_id',command_id,'status','queued','command',cmd,'payload',body
  );
END;
$function$;

-- Heartbeat response tells the Windows Agent whether it must hold Windows
-- awake. Coin is per-agent; Remote Play is conservatively checked organization-wide.
CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_heartbeat(
  p_agent_token text,p_agent_version text,p_computer_name text,p_windows_version text,p_gpu_name text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  cmds jsonb;
  v_power_guard boolean:=true;
BEGIN
  SELECT * INTO d FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED'; END IF;

  UPDATE androiddb_v0.agent_devices
  SET status='online',last_heartbeat_at=now(),updated_at=now(),
    agent_version=left(coalesce(nullif(p_agent_version,''),agent_version),80),
    computer_name=left(coalesce(nullif(p_computer_name,''),computer_name),120),
    windows_version=left(coalesce(nullif(p_windows_version,''),windows_version),160),
    gpu_name=left(coalesce(nullif(p_gpu_name,''),gpu_name),160)
  WHERE id=d.id;

  UPDATE androiddb_v0.agent_commands
  SET status='expired',completed_at=now()
  WHERE agent_device_id=d.id
    AND status IN ('queued','delivered','started')
    AND expires_at<=now();

  WITH picked AS (
    SELECT id FROM androiddb_v0.agent_commands
    WHERE agent_device_id=d.id AND status='queued' AND expires_at>now()
    ORDER BY created_at,id LIMIT 10 FOR UPDATE SKIP LOCKED
  ), changed AS (
    UPDATE androiddb_v0.agent_commands c
    SET status='delivered',delivered_at=now()
    FROM picked p WHERE c.id=p.id
    RETURNING c.id,c.command,c.payload,c.expires_at
  )
  SELECT coalesce(
    jsonb_agg(jsonb_build_object('id',id,'command',command,'payload',payload,'expires_at',expires_at)),
    '[]'::jsonb
  )
  INTO cmds FROM changed;

  SELECT (
    EXISTS (
      SELECT 1 FROM androiddb_v0.coin_rental_sessions s
      WHERE s.agent_device_id=d.id AND s.status IN ('requested','connected')
    )
    OR EXISTS (
      SELECT 1 FROM remote_play.sessions s
      WHERE s.org_id=d.org_id
        AND s.status IN ('starting','active')
        AND s.settled_at IS NULL
    )
  ) INTO v_power_guard;

  RETURN jsonb_build_object(
    'ok',true,'paired',true,'status','online','agent_device_id',d.id,
    'commands',cmds,'power_guard',v_power_guard,'server_time',now()
  );
END;
$function$;

DO $agent_power_049_postflight$
DECLARE
  v_constraint text;
  v_enqueue text;
  v_heartbeat text;
BEGIN
  SELECT pg_get_constraintdef(oid) INTO v_constraint
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND conname='androiddb_v0_agent_commands_command_check'
    AND contype='c';
  IF v_constraint IS NULL
     OR v_constraint NOT ILIKE '%sleep%'
     OR v_constraint NOT ILIKE '%hibernate%'
     OR v_constraint NOT ILIKE '%power_policy%' THEN
    RAISE EXCEPTION 'AGENT_POWER_049_COMMAND_CONSTRAINT_POSTFLIGHT_FAILED';
  END IF;

  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_enqueue;
  SELECT pg_get_functiondef(
    'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure
  ) INTO v_heartbeat;

  IF position('hibernate' IN v_enqueue)=0
     OR position('power_policy' IN v_enqueue)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_enqueue)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN v_enqueue)=0
     OR position('sleep_after_minutes' IN v_enqueue)=0
     OR position('hibernate_after_minutes' IN v_enqueue)=0
     OR position('power_guard' IN v_heartbeat)=0
     OR position('remote_play.sessions' IN v_heartbeat)=0 THEN
    RAISE EXCEPTION 'AGENT_POWER_049_FUNCTION_POSTFLIGHT_FAILED';
  END IF;

  IF NOT has_function_privilege('stardesk_v0_runtime',
       'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login',
       'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_runtime',
       'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login',
       'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'AGENT_POWER_049_EXISTING_RPC_EXECUTE_GRANTS_MISSING';
  END IF;
END;
$agent_power_049_postflight$;

COMMIT;
