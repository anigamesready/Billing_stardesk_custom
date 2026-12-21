-- StarDesk Custom 058: persist DB-owned Agent idle power policy and return it on pulse.
-- Additive only: preserves DB056 metadata, Agent identity, Coin, rental, Relay and RPC signatures.
BEGIN;

DO $agent_idle_power_058_preflight$
DECLARE
  v_meta text;
  v_enqueue text;
  v_heartbeat text;
  v_table_exists boolean;
  v_missing integer;
BEGIN
  SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role
    INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;

  IF v_meta IS DISTINCT FROM
     'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|stardesk_v0_runtime|stardesk_v0_login' THEN
    RAISE EXCEPTION 'AGENT_IDLE_POWER058_BASELINE_MISMATCH: %',coalesce(v_meta,'MISSING');
  END IF;

  IF to_regclass('androiddb_v0.agent_devices') IS NULL
     OR to_regclass('androiddb_v0.agent_commands') IS NULL
     OR to_regclass('androiddb_v0.coin_rental_sessions') IS NULL
     OR to_regclass('androiddb_v0.agent_stop_commands') IS NULL
     OR to_regclass('remote_play.sessions') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_heartbeat(text,text,text,text,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_session_context(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)') IS NULL
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='androiddb_v0'
         AND table_name='agent_devices'
         AND column_name='stardesk_session_state'
     ) THEN
    RAISE EXCEPTION 'AGENT_IDLE_POWER058_REQUIRED_AGENT_BASELINE_MISSING';
  END IF;

  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_enqueue;
  SELECT pg_get_functiondef(
    'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure
  ) INTO v_heartbeat;

  IF position('power_policy' IN v_enqueue)=0
     OR position('hibernate_after_minutes' IN v_enqueue)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_enqueue)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN v_enqueue)=0
     OR position('power_guard' IN v_heartbeat)=0
     OR position('remote_play.sessions' IN v_heartbeat)=0 THEN
    RAISE EXCEPTION 'AGENT_IDLE_POWER058_REQUIRES_DB051_POWER_GUARD';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='androiddb_v0' AND c.relname='agent_power_policies'
  ) INTO v_table_exists;

  IF v_table_exists THEN
    SELECT count(*) INTO v_missing
    FROM (VALUES
      ('org_id'),('agent_device_id'),('sleep_after_minutes'),
      ('hibernate_after_minutes'),('updated_by'),('created_at'),('updated_at')
    ) required(column_name)
    WHERE NOT EXISTS (
      SELECT 1 FROM information_schema.columns c
      WHERE c.table_schema='androiddb_v0'
        AND c.table_name='agent_power_policies'
        AND c.column_name=required.column_name
    );
    IF v_missing<>0 THEN
      RAISE EXCEPTION 'AGENT_IDLE_POWER058_EXISTING_POLICY_TABLE_INCOMPLETE';
    END IF;
  END IF;
END;
$agent_idle_power_058_preflight$;

CREATE TABLE IF NOT EXISTS androiddb_v0.agent_power_policies (
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  agent_device_id uuid PRIMARY KEY REFERENCES androiddb_v0.agent_devices(id) ON DELETE CASCADE,
  sleep_after_minutes integer NOT NULL DEFAULT 0
    CHECK (sleep_after_minutes BETWEEN 0 AND 1440),
  hibernate_after_minutes integer NOT NULL DEFAULT 0
    CHECK (hibernate_after_minutes BETWEEN 0 AND 10080),
  updated_by uuid,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT agent_power_policies_hibernate_requires_sleep
    CHECK (hibernate_after_minutes=0 OR sleep_after_minutes>0)
);

ALTER TABLE androiddb_v0.agent_power_policies ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE androiddb_v0.agent_power_policies FROM PUBLIC,ani_api_runtime,
  stardesk_v0_runtime,stardesk_v0_login;

-- Recover the latest valid policy previously submitted through Admin's existing
-- power_policy command so upgrading does not reset a configured timer.
WITH latest AS (
  SELECT DISTINCT ON (c.agent_device_id)
    c.org_id,c.agent_device_id,
    CASE WHEN coalesce(c.payload->>'sleep_after_minutes','') ~ '^(0|[1-9][0-9]{0,3})$'
      THEN (c.payload->>'sleep_after_minutes')::integer ELSE 0 END AS sleep_minutes,
    CASE WHEN coalesce(c.payload->>'hibernate_after_minutes','') ~ '^(0|[1-9][0-9]{0,4})$'
      THEN (c.payload->>'hibernate_after_minutes')::integer ELSE 0 END AS hibernate_minutes,
    c.created_by,c.created_at
  FROM androiddb_v0.agent_commands c
  WHERE c.command='power_policy'
    AND c.status IN ('queued','delivered','started','completed')
  ORDER BY c.agent_device_id,c.created_at DESC,c.id DESC
)
INSERT INTO androiddb_v0.agent_power_policies(
  org_id,agent_device_id,sleep_after_minutes,hibernate_after_minutes,updated_by,created_at,updated_at
)
SELECT org_id,agent_device_id,sleep_minutes,hibernate_minutes,created_by,created_at,clock_timestamp()
FROM latest
WHERE sleep_minutes BETWEEN 0 AND 1440
  AND hibernate_minutes BETWEEN 0 AND 10080
  AND (hibernate_minutes=0 OR sleep_minutes>0)
ON CONFLICT (agent_device_id) DO NOTHING;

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

  -- Persist the policy atomically with the existing command queue operation.
  -- The heartbeat returns this DB-owned value after Service/Agent restarts.
  IF cmd='power_policy' THEN
    INSERT INTO androiddb_v0.agent_power_policies(
      org_id,agent_device_id,sleep_after_minutes,hibernate_after_minutes,updated_by,updated_at
    ) VALUES (
      a.org_id,p_agent_device_id,sleep_minutes,hibernate_minutes,a.auth_user_id,clock_timestamp()
    )
    ON CONFLICT (agent_device_id) DO UPDATE SET
      org_id=EXCLUDED.org_id,
      sleep_after_minutes=EXCLUDED.sleep_after_minutes,
      hibernate_after_minutes=EXCLUDED.hibernate_after_minutes,
      updated_by=EXCLUDED.updated_by,
      updated_at=clock_timestamp();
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
  v_power_policy jsonb;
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
    OR EXISTS (
      SELECT 1 FROM androiddb_v0.agent_stop_commands sc
      WHERE sc.agent_device_id=d.id AND sc.status='pending'
    )
    OR coalesce(d.stardesk_session_state,'unknown')<>'idle'
  ) INTO v_power_guard;

  SELECT jsonb_build_object(
    'sleep_after_minutes',p.sleep_after_minutes,
    'hibernate_after_minutes',p.hibernate_after_minutes,
    'enabled',p.sleep_after_minutes>0,
    'updated_at',p.updated_at
  ) INTO v_power_policy
  FROM androiddb_v0.agent_power_policies p
  WHERE p.agent_device_id=d.id AND p.org_id=d.org_id;

  IF v_power_policy IS NULL THEN
    v_power_policy:=jsonb_build_object(
      'sleep_after_minutes',0,'hibernate_after_minutes',0,
      'enabled',false,'updated_at',NULL
    );
  END IF;

  RETURN jsonb_build_object(
    'ok',true,'paired',true,'status','online','agent_device_id',d.id,
    'commands',cmds,'power_guard',v_power_guard,
    'power_policy',v_power_policy,'server_time',now()
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_power_context(
  p_agent_token text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','api','pg_catalog'
AS $function$
DECLARE
  d androiddb_v0.agent_devices%ROWTYPE;
  v_session_context jsonb;
  v_active_coin boolean:=false;
  v_stop_pending boolean:=false;
  v_host_state text:='unknown';
  v_remote_active boolean:=false;
  v_power_guard boolean:=true;
  v_power_policy jsonb;
BEGIN
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE agent_token_hash=encode(extensions.digest(p_agent_token,'sha256'),'hex')
    AND revoked_at IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED';
  END IF;

  -- Reuse the DB's existing pointer/session reconciliation. Never authorize Sleep
  -- from a local Tray flag or a cached session pointer alone.
  v_session_context:=api.androiddb_v0_agent_session_context(p_agent_token);
  v_active_coin:=nullif(v_session_context->>'active_coin_session_id','') IS NOT NULL;
  v_stop_pending:=coalesce((v_session_context->>'stop_session_required')::boolean,false);
  v_host_state:=coalesce(v_session_context->>'host_state','unknown');

  SELECT EXISTS (
    SELECT 1 FROM remote_play.sessions s
    WHERE s.org_id=d.org_id
      AND s.status IN ('starting','active')
      AND s.settled_at IS NULL
  ) INTO v_remote_active;

  SELECT jsonb_build_object(
    'sleep_after_minutes',p.sleep_after_minutes,
    'hibernate_after_minutes',p.hibernate_after_minutes,
    'enabled',p.sleep_after_minutes>0,
    'updated_at',p.updated_at
  ) INTO v_power_policy
  FROM androiddb_v0.agent_power_policies p
  WHERE p.agent_device_id=d.id AND p.org_id=d.org_id;

  IF v_power_policy IS NULL THEN
    v_power_policy:=jsonb_build_object(
      'sleep_after_minutes',0,'hibernate_after_minutes',0,
      'enabled',false,'updated_at',NULL
    );
  END IF;

  v_power_guard:=v_active_coin OR v_stop_pending OR v_remote_active OR v_host_state<>'idle';
  RETURN jsonb_build_object(
    'ok',true,'agent_device_id',d.id,
    'active_coin_session',v_active_coin,
    'stop_session_required',v_stop_pending,
    'host_state',v_host_state,
    'remote_play_active',v_remote_active,
    'power_guard',v_power_guard,
    'power_policy',v_power_policy,
    'server_time',clock_timestamp()
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_agent_power_context(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_power_context(text)
  TO stardesk_v0_runtime,stardesk_v0_login;


DO $agent_idle_power_058_postflight$
DECLARE
  v_meta text;
  v_enqueue text;
  v_heartbeat text;
BEGIN
  SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role
    INTO v_meta
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_enqueue;
  SELECT pg_get_functiondef(
    'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure
  ) INTO v_heartbeat;

  IF v_meta IS DISTINCT FROM
     'androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|stardesk_v0_runtime|stardesk_v0_login'
     OR to_regclass('androiddb_v0.agent_power_policies') IS NULL
     OR position('agent_power_policies' IN v_enqueue)=0
     OR position('sleep_after_minutes' IN v_heartbeat)=0
     OR position('hibernate_after_minutes' IN v_heartbeat)=0
     OR position('power_policy' IN v_heartbeat)=0
     OR position('power_guard' IN v_heartbeat)=0
     OR to_regprocedure('api.androiddb_v0_agent_power_context(text)') IS NULL THEN
    RAISE EXCEPTION 'AGENT_IDLE_POWER058_POSTFLIGHT_FAILED';
  END IF;

  IF NOT has_function_privilege('stardesk_v0_runtime',
       'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login',
       'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_runtime',
       'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login',
       'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_runtime',
       'api.androiddb_v0_agent_power_context(text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login',
       'api.androiddb_v0_agent_power_context(text)','EXECUTE') THEN
    RAISE EXCEPTION 'AGENT_IDLE_POWER058_EXISTING_RPC_GRANTS_MISSING';
  END IF;
END;
$agent_idle_power_058_postflight$;

COMMIT;
