-- StarDesk Custom 048: allow the Windows Agent to enter Sleep from Admin.
-- Additive command capability only. Existing identity, queue data, and other commands remain intact.
BEGIN;

DO $agent_sleep_048_preflight$
DECLARE
  v_constraint text;
  v_schema text;
  v_source text;
  v_meter_definition text;
BEGIN
  SELECT schema_version,source_ref
    INTO v_schema,v_source
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;

  IF v_schema<>'androiddb_v0_044_admin_daily_rental_pc_schedule'
     OR v_source NOT IN (
       'ADMIN_DAILY_RENTAL_PC_SCHEDULE_044',
       'REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'
     ) THEN
    RAISE EXCEPTION
      'AGENT_SLEEP_048_REQUIRES_DB044_045_BASELINE (schema %, source %)',
      v_schema,v_source;
  END IF;

  IF to_regclass('androiddb_v0.agent_commands') IS NULL
     OR to_regclass('androiddb_v0.agent_devices') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)') IS NULL
     OR to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NULL
     OR to_regclass('androiddb_v0.owner_pc_assignments') IS NULL
     OR to_regclass('androiddb_v0.owner_fee_policies') IS NULL
     OR to_regclass('androiddb_v0.owner_pc_revenue_ledger') IS NULL
     OR to_regclass('androiddb_v0.owner_claim_requests') IS NULL
     OR to_regclass('androiddb_v0.owner_audit_events') IS NULL THEN
    RAISE EXCEPTION 'AGENT_SLEEP_048_REQUIRES_OWNER_PRO_DB046_AND_DB047';
  END IF;

  SELECT pg_get_functiondef(
    'private.androiddb_v0_coin_projected_end_at(uuid)'::regprocedure
  ) INTO v_meter_definition;
  IF position('v_cursor:=v_cursor+' IN v_meter_definition)=0
     OR position('RETURN v_cursor+' IN v_meter_definition)>0 THEN
    RAISE EXCEPTION 'AGENT_SLEEP_048_REQUIRES_DB047_MULTI_LOT_METER';
  END IF;

  SELECT conname INTO v_constraint
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND contype='c'
    AND pg_get_constraintdef(oid) ILIKE '%command%'
    AND pg_get_constraintdef(oid) ILIKE '%shutdown%'
    AND pg_get_constraintdef(oid) NOT ILIKE '%sleep%';

  IF v_constraint IS NULL THEN
    IF EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conrelid='androiddb_v0.agent_commands'::regclass
        AND contype='c' AND pg_get_constraintdef(oid) ILIKE '%sleep%'
    ) THEN
      RAISE EXCEPTION 'AGENT_SLEEP_048_ALREADY_APPLIED_OR_PARTIAL; audit before rerun';
    END IF;
    RAISE EXCEPTION 'AGENT_SLEEP_048_ORIGINAL_COMMAND_CONSTRAINT_NOT_FOUND';
  END IF;
END;
$agent_sleep_048_preflight$;

ALTER TABLE androiddb_v0.agent_commands
  DROP CONSTRAINT agent_commands_command_check;

ALTER TABLE androiddb_v0.agent_commands
  ADD CONSTRAINT androiddb_v0_agent_commands_command_check
  CHECK (command IN ('message','logoff','restart','shutdown','sleep'));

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

DO $agent_sleep_048_postflight$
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
    RAISE EXCEPTION 'AGENT_SLEEP_048_COMMAND_CONSTRAINT_POSTFLIGHT_FAILED';
  END IF;

  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_function;

  IF position('sleep' IN v_function)=0
     OR position('interval ''7 days''' IN v_function)=0
     OR position('private.androiddb_v0_require_admin' IN v_function)=0
     OR position('ANDROIDDB_V0_AGENT_OFFLINE' IN v_function)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_function)=0
     OR position('ANDROIDDB_V0_AGENT_NOT_FOUND' IN v_function)=0 THEN
    RAISE EXCEPTION 'AGENT_SLEEP_048_ENQUEUE_FUNCTION_POSTFLIGHT_FAILED';
  END IF;

  IF NOT has_function_privilege(
    'stardesk_v0_runtime',
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)',
    'EXECUTE'
  ) THEN
    RAISE EXCEPTION 'AGENT_SLEEP_048_RUNTIME_GRANT_MISSING';
  END IF;
END;
$agent_sleep_048_postflight$;

COMMIT;
