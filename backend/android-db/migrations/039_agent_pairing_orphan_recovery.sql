-- StarDesk Custom 039: recover a Windows Agent whose DB device row was removed.
-- Scope: the isolated stardesk_custom_v0 database only.
-- A missing paired device row may return to pending Owner approval; revoked Agents never do.
BEGIN;

CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_enroll_request(
  p_agent_device_id uuid,p_agent_token_hash text,p_pair_code_hash text,
  p_computer_name text,p_windows_version text,p_gpu_name text,p_agent_version text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
DECLARE
  existing androiddb_v0.agent_devices%ROWTYPE;
  e androiddb_v0.agent_enrollments%ROWTYPE;
BEGIN
  IF p_agent_device_id IS NULL
     OR coalesce(p_agent_token_hash,'') !~ '^[0-9a-f]{64}$'
     OR coalesce(p_pair_code_hash,'') !~ '^[0-9a-f]{64}$'
     OR length(coalesce(p_computer_name,''))>120
     OR length(coalesce(p_windows_version,''))>160
     OR length(coalesce(p_gpu_name,''))>160
     OR length(coalesce(p_agent_version,''))>80 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_ENROLL_INVALID';
  END IF;

  -- A real device row remains authoritative. Never let re-enrollment bypass revocation.
  SELECT * INTO existing
  FROM androiddb_v0.agent_devices
  WHERE id=p_agent_device_id;
  IF FOUND THEN
    IF existing.agent_token_hash<>p_agent_token_hash OR existing.revoked_at IS NOT NULL THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_IDENTITY_REJECTED';
    END IF;
    RETURN jsonb_build_object('ok',true,'paired',true,'agent_device_id',p_agent_device_id);
  END IF;

  INSERT INTO androiddb_v0.agent_enrollments AS current_enrollment(
    agent_device_id,agent_token_hash,pair_code_hash,computer_name,windows_version,
    gpu_name,agent_version,status,expires_at,last_request_at
  ) VALUES (
    p_agent_device_id,p_agent_token_hash,p_pair_code_hash,
    left(coalesce(p_computer_name,''),120),
    left(coalesce(p_windows_version,''),160),
    left(coalesce(p_gpu_name,''),160),
    left(coalesce(p_agent_version,''),80),
    'pending',now()+interval '15 minutes',now()
  )
  ON CONFLICT(agent_device_id) DO UPDATE SET
    agent_token_hash=EXCLUDED.agent_token_hash,
    pair_code_hash=EXCLUDED.pair_code_hash,
    computer_name=EXCLUDED.computer_name,
    windows_version=EXCLUDED.windows_version,
    gpu_name=EXCLUDED.gpu_name,
    agent_version=EXCLUDED.agent_version,
    status='pending',
    expires_at=now()+interval '15 minutes',
    approved_by=NULL,
    approved_at=NULL,
    last_request_at=now()
  WHERE current_enrollment.agent_token_hash=EXCLUDED.agent_token_hash
    AND (
      current_enrollment.status IN ('pending','expired')
      OR (
        current_enrollment.status='paired'
        AND NOT EXISTS (
          SELECT 1 FROM androiddb_v0.agent_devices d
          WHERE d.id=current_enrollment.agent_device_id
        )
      )
    );

  SELECT * INTO e
  FROM androiddb_v0.agent_enrollments
  WHERE agent_device_id=p_agent_device_id;

  IF NOT FOUND OR e.agent_token_hash<>p_agent_token_hash THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_ENROLL_CONFLICT';
  END IF;
  IF e.status='revoked' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED';
  END IF;

  RETURN jsonb_build_object(
    'ok',true,
    'paired',e.status='paired',
    'status',e.status,
    'agent_device_id',p_agent_device_id,
    'expires_at',e.expires_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_pair_manual(
  p_session_token text,
  p_pair_code text,
  p_display_name text,
  p_gpu_class text,
  p_hourly_rupiah integer,
  p_hourly_coin_units integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','extensions','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  e androiddb_v0.agent_enrollments%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
  gpu text:=btrim(coalesce(p_gpu_class,''));
  label text:=btrim(coalesce(p_display_name,''));
  pc_reused boolean:=false;
  matching_pc_count integer:=0;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);

  IF length(btrim(coalesce(p_pair_code,'')))<>8
     OR p_pair_code !~ '^[0-9]{8}$'
     OR length(label) NOT BETWEEN 1 AND 120
     OR length(gpu) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PAIR_INPUT_INVALID';
  END IF;
  IF p_hourly_rupiah IS NULL OR p_hourly_rupiah NOT BETWEEN 1 AND 100000000 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_HOURLY_RUPIAH_INVALID';
  END IF;
  IF p_hourly_coin_units IS NULL OR p_hourly_coin_units NOT BETWEEN 1 AND 100000000 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_HOURLY_COIN_INVALID';
  END IF;
  IF p_hourly_rupiah::bigint%10<>0
     OR p_hourly_coin_units::bigint<>p_hourly_rupiah::bigint/10 THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_COIN_RATE_MUST_MATCH_RP10';
  END IF;

  SELECT * INTO e
  FROM androiddb_v0.agent_enrollments
  WHERE pair_code_hash=encode(extensions.digest(p_pair_code,'sha256'),'hex')
    AND status='pending'
    AND expires_at>now()
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PAIR_CODE_INVALID_OR_EXPIRED';
  END IF;
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.agent_devices
    WHERE id=e.agent_device_id
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_ALREADY_PAIRED';
  END IF;

  -- Reuse the original rental PC when its Agent row was the only deleted record.
  -- This avoids creating a duplicate PC and preserves links to existing rental data.
  IF e.rental_pc_id IS NOT NULL THEN
    UPDATE androiddb_v0.rental_pcs
    SET display_name=label,
        gpu_class=gpu,
        hourly_rupiah=p_hourly_rupiah,
        hourly_coin_units=p_hourly_coin_units,
        updated_at=now()
    WHERE id=e.rental_pc_id
      AND org_id=a.org_id
    RETURNING * INTO pc;
    pc_reused:=FOUND;
  END IF;

  -- If the enrollment itself was deleted, reuse an exact unique orphaned PC
  -- match (same organization, name, GPU and both tariff values). Never guess on
  -- a partial or ambiguous match.
  IF NOT pc_reused THEN
    SELECT count(*) INTO matching_pc_count
    FROM androiddb_v0.rental_pcs
    WHERE org_id=a.org_id
      AND display_name=label
      AND gpu_class=gpu
      AND hourly_rupiah=p_hourly_rupiah
      AND hourly_coin_units=p_hourly_coin_units;

    IF matching_pc_count>1 THEN
      RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_MATCH_AMBIGUOUS';
    ELSIF matching_pc_count=1 THEN
      SELECT * INTO pc
      FROM androiddb_v0.rental_pcs
      WHERE org_id=a.org_id
        AND display_name=label
        AND gpu_class=gpu
        AND hourly_rupiah=p_hourly_rupiah
        AND hourly_coin_units=p_hourly_coin_units
      FOR UPDATE;
      pc_reused:=FOUND;
    END IF;
  END IF;

  IF NOT pc_reused THEN
    INSERT INTO androiddb_v0.rental_pcs(
      id,org_id,display_name,gpu_class,hourly_rupiah,hourly_coin_units
    ) VALUES (
      gen_random_uuid(),a.org_id,label,gpu,p_hourly_rupiah,p_hourly_coin_units
    ) RETURNING * INTO pc;
  END IF;

  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,computer_name,windows_version,
    gpu_name,agent_version,status,last_heartbeat_at
  ) VALUES (
    e.agent_device_id,a.org_id,pc.id,e.agent_token_hash,e.computer_name,
    e.windows_version,e.gpu_name,e.agent_version,'offline',NULL
  );

  UPDATE androiddb_v0.agent_enrollments
  SET status='paired',
      approved_by=a.auth_user_id,
      approved_at=now(),
      rental_pc_id=pc.id
  WHERE id=e.id;

  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES (
    a.org_id,'admin',a.auth_user_id::text,'agent_repaired_manual_rate',
    e.agent_device_id::text,
    jsonb_build_object(
      'rental_pc_id',pc.id,
      'display_name',label,
      'gpu_class',gpu,
      'hourly_rupiah',p_hourly_rupiah,
      'hourly_coin_units',p_hourly_coin_units,
      'reused_rental_pc',pc_reused
    )
  );

  RETURN jsonb_build_object(
    'ok',true,
    'paired',true,
    'agent_device_id',e.agent_device_id,
    'rental_pc_id',pc.id,
    'display_name',label,
    'gpu_class',gpu,
    'hourly_rupiah',p_hourly_rupiah,
    'hourly_coin_units',p_hourly_coin_units,
    'hourly_coins',p_hourly_coin_units,
    'reused_rental_pc',pc_reused
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_agent_enroll_request(uuid,text,text,text,text,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_agent_pair_manual(text,text,text,text,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_enroll_request(uuid,text,text,text,text,text,text) TO ani_api_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_agent_pair_manual(text,text,text,text,integer,integer) TO ani_api_runtime;

COMMENT ON FUNCTION api.androiddb_v0_agent_enroll_request(uuid,text,text,text,text,text,text)
IS 'Agent recovery: reopen a paired enrollment only when its agent_devices row is missing; revoked identities remain blocked.';
COMMENT ON FUNCTION api.androiddb_v0_admin_agent_pair_manual(text,text,text,text,integer,integer)
IS 'Owner pairing with native Coin Rp10 rates; reuses an orphaned rental PC instead of duplicating it.';

COMMIT;
