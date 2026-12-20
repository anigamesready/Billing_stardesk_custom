-- StarDesk Custom 050: allow the Windows Agent to enter Sleep from Admin.
-- Additive command capability only. Existing identity, queue data, and other commands remain intact.
BEGIN;

DO $agent_sleep_050_preflight$
DECLARE
  v_old_constraint text;
  v_new_constraint text;
  v_schema text;
  v_source text;
  v_function text;
BEGIN
  SELECT schema_version,source_ref
    INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_schema NOT IN (
       'androiddb_v0_044_admin_daily_rental_pc_schedule',
       'androiddb_v0_048_agent_pulse_request_batch'
     ) OR v_source NOT IN (
       'ADMIN_DAILY_RENTAL_PC_SCHEDULE_044',
       'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045',
       'AGENT_PULSE_REQUEST_BATCH_048',
       'WOL_MULTI_PC_056'
     ) THEN
    RAISE EXCEPTION
      'AGENT_SLEEP_050_REQUIRES_DB044_045_BASELINE (schema %, source %)',
      v_schema,v_source;
  END IF;

  IF to_regclass('androiddb_v0.agent_commands') IS NULL
     OR to_regclass('androiddb_v0.agent_devices') IS NULL
     OR to_regclass('androiddb_v0.coin_rental_sessions') IS NULL
     OR to_regclass('remote_play.sessions') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'AGENT_SLEEP_050_REQUIRES_EXISTING_WINDOWS_AGENT_DOMAIN';
  END IF;

  SELECT conname INTO v_old_constraint
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND conname='agent_commands_command_check'
    AND contype='c'
    AND pg_get_constraintdef(oid) ILIKE '%message%'
    AND pg_get_constraintdef(oid) ILIKE '%shutdown%'
    AND pg_get_constraintdef(oid) NOT ILIKE '%sleep%';

  SELECT conname INTO v_new_constraint
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND conname='androiddb_v0_agent_commands_command_check'
    AND contype='c'
    AND pg_get_constraintdef(oid) ILIKE '%sleep%';

  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_function;

  IF v_old_constraint IS NOT NULL AND v_new_constraint IS NULL THEN
    -- Fresh DB027 baseline: command allowlist has not yet been extended.
    IF position('sleep' IN v_function)>0
       OR position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_function)>0 THEN
      RAISE EXCEPTION 'AGENT_SLEEP_050_PARTIAL_FUNCTION_WITH_OLD_CONSTRAINT';
    END IF;
  ELSIF v_old_constraint IS NULL AND v_new_constraint IS NOT NULL THEN
    -- Earlier DB050 version may already have added Sleep with Coin-only guard.
    -- Allow only that known-safe predecessor so this migration can upgrade the
    -- function body without dropping or rewriting any queued command rows.
    IF position('sleep' IN v_function)=0
       OR position('interval ''7 days''' IN v_function)=0
       OR position('private.androiddb_v0_require_admin' IN v_function)=0
       OR position('ANDROIDDB_V0_AGENT_OFFLINE' IN v_function)=0
       OR position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_function)=0
       OR position('ANDROIDDB_V0_AGENT_NOT_FOUND' IN v_function)=0 THEN
      RAISE EXCEPTION 'AGENT_SLEEP_050_EXISTING_CONSTRAINT_WITH_UNRECOGNIZED_FUNCTION';
    END IF;
  ELSE
    RAISE EXCEPTION 'AGENT_SLEEP_050_MIXED_OR_UNRECOGNIZED_CONSTRAINT_STATE';
  END IF;
END;
$agent_sleep_050_preflight$;

DO $agent_sleep_050_command_constraint$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='androiddb_v0.agent_commands'::regclass
      AND conname='agent_commands_command_check'
      AND contype='c'
  ) THEN
    ALTER TABLE androiddb_v0.agent_commands
      DROP CONSTRAINT agent_commands_command_check;

    ALTER TABLE androiddb_v0.agent_commands
      ADD CONSTRAINT androiddb_v0_agent_commands_command_check
      CHECK (command IN ('message','logoff','restart','shutdown','sleep'));
  ELSIF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='androiddb_v0.agent_commands'::regclass
      AND conname='androiddb_v0_agent_commands_command_check'
      AND contype='c'
      AND pg_get_constraintdef(oid) ILIKE '%sleep%'
  ) THEN
    RAISE EXCEPTION 'AGENT_SLEEP_050_COMMAND_CONSTRAINT_UPGRADE_STATE_INVALID';
  END IF;
END;
$agent_sleep_050_command_constraint$;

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
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF cmd NOT IN ('message','logoff','restart','shutdown','sleep') THEN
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

  -- Sleep is allowed only while the PC has no requested or connected Coin rental.
  -- This avoids cutting off an active remote session or interrupting its meter.
  IF cmd='sleep' AND EXISTS (
    SELECT 1
    FROM androiddb_v0.coin_rental_sessions s
    WHERE s.agent_device_id=d.id
      AND s.status IN ('requested','connected')
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION';
  END IF;

  -- Remote Play's legacy host model has no stable rental_pc_id link to the
  -- Agent table. Fail closed at organization scope rather than risk sleeping
  -- a PC while a stream in this organization is starting or active.
  IF cmd='sleep' AND EXISTS (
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
  ELSE
    body:='{}'::jsonb;
  END IF;

  INSERT INTO androiddb_v0.agent_commands(
    org_id,agent_device_id,command,payload,created_by,expires_at
  )
  VALUES(a.org_id,p_agent_device_id,cmd,body,a.auth_user_id,
    now()+CASE WHEN cmd='sleep' THEN interval '7 days' ELSE interval '3 minutes' END)
  RETURNING id INTO command_id;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  )
  VALUES(a.org_id,'admin',a.auth_user_id::text,'agent_command_queued',command_id::text,
    jsonb_build_object('agent_device_id',p_agent_device_id,'command',cmd));

  RETURN jsonb_build_object(
    'ok',true,'command_id',command_id,'status','queued','command',cmd
  );
END;
$function$;

DO $agent_sleep_050_postflight$
DECLARE
  v_constraint text;
  v_function text;
BEGIN
  SELECT pg_get_constraintdef(oid) INTO v_constraint
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND conname='androiddb_v0_agent_commands_command_check'
    AND contype='c';

  IF v_constraint IS NULL OR v_constraint NOT ILIKE '%sleep%' THEN
    RAISE EXCEPTION 'AGENT_SLEEP_050_COMMAND_CONSTRAINT_POSTFLIGHT_FAILED';
  END IF;

  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_function;

  IF position('sleep' IN v_function)=0
     OR position('interval ''7 days''' IN v_function)=0
     OR position('private.androiddb_v0_require_admin' IN v_function)=0
     OR position('ANDROIDDB_V0_AGENT_OFFLINE' IN v_function)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_function)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN v_function)=0
     OR position('ANDROIDDB_V0_AGENT_NOT_FOUND' IN v_function)=0 THEN
    RAISE EXCEPTION 'AGENT_SLEEP_050_ENQUEUE_FUNCTION_POSTFLIGHT_FAILED';
  END IF;

  -- The unified Termux updater performs the complete 205-function ACL repair after DB migrations.
END;
$agent_sleep_050_postflight$;

COMMIT;
