-- StarDesk Custom 054: durable STOP when renter authorization is revoked mid-session.
-- The Agent must remain authorized long enough to receive STOP and confirm host disconnect.
-- Coin billing remains CONNECTED until Agent-confirmed STOP, preserving the 040/042 invariant.
BEGIN;

DO $agent_auth_stop_054_preflight$
BEGIN
  IF to_regclass('androiddb_v0.rental_accounts') IS NULL
     OR to_regclass('androiddb_v0.client_sessions') IS NULL
     OR to_regclass('androiddb_v0.coin_rental_sessions') IS NULL
     OR to_regclass('androiddb_v0.agent_stop_commands') IS NULL
     OR to_regprocedure('private.androiddb_v0_enqueue_agent_stop(uuid,uuid,text,jsonb)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_pending_stop(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_confirm_stop(text,uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'AGENT_AUTH_STOP_054_REQUIRES_DB040_STOP_DOMAIN';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0'
      AND table_name='coin_rental_sessions'
      AND column_name='termination_status'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0'
      AND table_name='coin_rental_sessions'
      AND column_name='stop_command_id'
  ) THEN
    RAISE EXCEPTION 'AGENT_AUTH_STOP_054_SESSION_TERMINATION_COLUMNS_MISSING';
  END IF;
END;
$agent_auth_stop_054_preflight$;

-- Keep the authorization-revoked session CONNECTED while a durable Stop is
-- pending. This deliberately does not settle or end a live session early.
CREATE OR REPLACE FUNCTION private.androiddb_v0_request_authorization_stop(
  p_session_id uuid,
  p_policy_reason text,
  p_details jsonb DEFAULT '{}'::jsonb
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  s androiddb_v0.coin_rental_sessions%ROWTYPE;
  v_command_id uuid;
BEGIN
  SELECT * INTO s
  FROM androiddb_v0.coin_rental_sessions
  WHERE id=p_session_id AND status='connected'
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  -- Never coalesce an existing STOP row that is sessionless or belongs to a
  -- different rental. Preserve that durable command and fail closed for review.
  IF EXISTS (
    SELECT 1
    FROM androiddb_v0.agent_stop_commands c
    WHERE c.agent_device_id=s.agent_device_id
      AND c.status='pending'
      AND c.session_id IS DISTINCT FROM s.id
  ) THEN
    RAISE EXCEPTION 'AGENT_AUTH_STOP_054_PENDING_COMMAND_SESSION_CONFLICT';
  END IF;

  -- Reuse only a pending STOP already bound to this exact Coin session.
  -- The reason is the established safe command class; policy_reason is recorded in details.
  -- established safe command class; policy_reason is recorded in details.
  v_command_id:=private.androiddb_v0_enqueue_agent_stop(
    s.agent_device_id,
    s.id,
    'unreserved_connection',
    jsonb_build_object(
      'authorization_revoked',true,
      'policy_reason',left(coalesce(nullif(btrim(p_policy_reason),''),'authorization_revoked'),80),
      'session_id',s.id,
      'rental_account_id',s.rental_account_id,
      'client_session_id',s.client_session_id
    )||coalesce(p_details,'{}'::jsonb)
  );

  UPDATE androiddb_v0.coin_rental_sessions
  SET termination_status='pending',
      termination_requested_at=coalesce(termination_requested_at,clock_timestamp()),
      stop_command_id=v_command_id,
      updated_at=clock_timestamp()
  WHERE id=s.id AND status='connected';

  RETURN v_command_id;
END;
$function$;

REVOKE ALL ON FUNCTION private.androiddb_v0_request_authorization_stop(uuid,text,jsonb)
  FROM PUBLIC,stardesk_v0_runtime;

CREATE OR REPLACE FUNCTION private.androiddb_v0_authorization_revocation_stop_trigger()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  v_session_id uuid;
  v_policy_reason text;
BEGIN
  IF TG_TABLE_NAME='rental_accounts' THEN
    v_policy_reason:='rental_account_disabled';

    -- A reservation that has not connected is invalidated, not remotely stopped.
    UPDATE androiddb_v0.coin_rental_sessions
    SET status='failed',
        ended_at=coalesce(ended_at,clock_timestamp()),
        end_reason='rental_disabled_before_connect',
        updated_at=clock_timestamp()
    WHERE rental_account_id=NEW.id
      AND status='requested';

    FOR v_session_id IN
      SELECT id
      FROM androiddb_v0.coin_rental_sessions
      WHERE rental_account_id=NEW.id AND status='connected'
      ORDER BY connected_at,id
    LOOP
      PERFORM private.androiddb_v0_request_authorization_stop(
        v_session_id,v_policy_reason,
        jsonb_build_object('rental_status',NEW.status)
      );
    END LOOP;

  ELSIF TG_TABLE_NAME='client_sessions' THEN
    v_policy_reason:='client_session_revoked';

    UPDATE androiddb_v0.coin_rental_sessions
    SET status='failed',
        ended_at=coalesce(ended_at,clock_timestamp()),
        end_reason='client_session_revoked_before_connect',
        updated_at=clock_timestamp()
    WHERE client_session_id=NEW.id
      AND status='requested';

    FOR v_session_id IN
      SELECT id
      FROM androiddb_v0.coin_rental_sessions
      WHERE client_session_id=NEW.id AND status='connected'
      ORDER BY connected_at,id
    LOOP
      PERFORM private.androiddb_v0_request_authorization_stop(
        v_session_id,v_policy_reason,
        jsonb_build_object('client_session_revoked_at',NEW.revoked_at)
      );
    END LOOP;
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION private.androiddb_v0_authorization_revocation_stop_trigger()
  FROM PUBLIC,stardesk_v0_runtime;

DROP TRIGGER IF EXISTS androiddb_v0_rental_disable_session_stop
  ON androiddb_v0.rental_accounts;
CREATE TRIGGER androiddb_v0_rental_disable_session_stop
AFTER UPDATE OF status ON androiddb_v0.rental_accounts
FOR EACH ROW
WHEN (OLD.status='active' AND NEW.status<>'active')
EXECUTE FUNCTION private.androiddb_v0_authorization_revocation_stop_trigger();

DROP TRIGGER IF EXISTS androiddb_v0_client_session_revoke_session_stop
  ON androiddb_v0.client_sessions;
CREATE TRIGGER androiddb_v0_client_session_revoke_session_stop
AFTER UPDATE OF revoked_at ON androiddb_v0.client_sessions
FOR EACH ROW
WHEN (OLD.revoked_at IS NULL AND NEW.revoked_at IS NOT NULL)
EXECUTE FUNCTION private.androiddb_v0_authorization_revocation_stop_trigger();

-- Backfill any connected sessions whose account or client token was already
-- disabled/revoked before DB054 was installed. This is idempotent by design.
DO $agent_auth_stop_054_backfill$
DECLARE
  v_session_id uuid;
BEGIN
  FOR v_session_id IN
    SELECT s.id
    FROM androiddb_v0.coin_rental_sessions s
    JOIN androiddb_v0.rental_accounts r ON r.id=s.rental_account_id
    JOIN androiddb_v0.client_sessions c ON c.id=s.client_session_id
    WHERE s.status='connected'
      AND (r.status<>'active' OR c.revoked_at IS NOT NULL)
    ORDER BY s.connected_at,s.id
  LOOP
    PERFORM private.androiddb_v0_request_authorization_stop(
      v_session_id,'authorization_revoked_backfill',
      jsonb_build_object('db054_backfill',true)
    );
  END LOOP;
END;
$agent_auth_stop_054_backfill$;

DO $agent_auth_stop_054_postflight$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgrelid='androiddb_v0.rental_accounts'::regclass
      AND tgname='androiddb_v0_rental_disable_session_stop'
      AND NOT tgisinternal
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgrelid='androiddb_v0.client_sessions'::regclass
      AND tgname='androiddb_v0_client_session_revoke_session_stop'
      AND NOT tgisinternal
  ) THEN
    RAISE EXCEPTION 'AGENT_AUTH_STOP_054_TRIGGER_POSTCHECK_FAILED';
  END IF;

  IF to_regprocedure('private.androiddb_v0_request_authorization_stop(uuid,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'AGENT_AUTH_STOP_054_HELPER_POSTCHECK_FAILED';
  END IF;
END;
$agent_auth_stop_054_postflight$;

COMMIT;
