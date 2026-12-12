-- StarDesk Custom 035: unify Admin Host access control and repair Rp10/Coin tariffs.
-- Additive to the isolated stardesk_custom_v0 database. This does not alter wallets,
-- Coin lots, ledger entries, or historical/active session rate snapshots.
BEGIN;

-- The supported business rule is fixed: 1 Coin = Rp10.
-- rental_pcs.hourly_coin_units stores hundredths of a Coin, hence Rupiah * 10.
DO $repair_tariffs$
DECLARE repaired_rows integer;
BEGIN
  UPDATE androiddb_v0.rental_pcs
  SET hourly_coin_units=(hourly_rupiah::bigint*10),
      updated_at=clock_timestamp()
  WHERE hourly_coin_units::numeric IS DISTINCT FROM hourly_rupiah::numeric*10;

  GET DIAGNOSTICS repaired_rows = ROW_COUNT;
  RAISE NOTICE 'StarDesk Rp10 tariff normalization repaired % rental PC row(s)',repaired_rows;
END;
$repair_tariffs$;

-- Current Agent inventory uses agent_device_id, not the legacy public.devices UUID.
-- Disable is refused while a Remote reservation/session is open, to avoid disrupting
-- an active connection or silently invalidating its billing lifecycle.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_set_enabled(
  p_session_token text,
  p_agent_device_id uuid,
  p_enabled boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF p_agent_device_id IS NULL OR p_enabled IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_ENABLE_INPUT_INVALID';
  END IF;

  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE id=p_agent_device_id
    AND org_id=a.org_id
    AND revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_NOT_FOUND';
  END IF;

  SELECT * INTO pc
  FROM androiddb_v0.rental_pcs
  WHERE id=d.rental_pc_id AND org_id=a.org_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_NOT_FOUND';
  END IF;

  IF NOT p_enabled AND (
    coalesce(d.stardesk_session_active,false)
    OR coalesce(d.stardesk_session_state,'unknown')='active'
    OR EXISTS (
      SELECT 1
      FROM androiddb_v0.coin_rental_sessions s
      WHERE s.rental_pc_id=pc.id
        AND s.status IN ('requested','connected')
    )
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_SESSION_ACTIVE';
  END IF;

  UPDATE androiddb_v0.rental_pcs
  SET enabled=p_enabled,updated_at=clock_timestamp()
  WHERE id=pc.id;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES (
    a.org_id,'admin',a.auth_user_id::text,'agent_pc_remote_access_updated',d.id::text,
    jsonb_build_object('rental_pc_id',pc.id,'enabled',p_enabled)
  );

  RETURN jsonb_build_object(
    'ok',true,
    'agent_device_id',d.id,
    'rental_pc_id',pc.id,
    'enabled',p_enabled,
    'server_time',clock_timestamp()
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_set_enabled(text,uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_agent_set_enabled(text,uuid,boolean) TO stardesk_v0_runtime;

COMMIT;
