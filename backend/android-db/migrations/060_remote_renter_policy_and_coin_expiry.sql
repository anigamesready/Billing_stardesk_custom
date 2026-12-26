-- StarDesk Custom DB060: Remote Play renter policy acknowledgement + native Coin expiry tiers.
-- Additive only. Existing Coin lots, approved top-ups, balances and rental sessions are not rewritten.
BEGIN;

DO $db060_preflight$
DECLARE
  v_scale integer;
  v_price integer;
BEGIN
  IF to_regclass('androiddb_v0.rental_accounts') IS NULL
     OR to_regclass('androiddb_v0.client_sessions') IS NULL
     OR to_regclass('androiddb_v0.audit_events') IS NULL
     OR to_regclass('androiddb_v0.coin_unit_config') IS NULL
     OR to_regprocedure('private.androiddb_v0_get_client(text)') IS NULL
     OR to_regprocedure('private.androiddb_v0_expire_wallet(uuid)') IS NULL
     OR to_regprocedure('api.androiddb_v0_remote_coin_create_topup(text,bigint,text)') IS NULL THEN
    RAISE EXCEPTION 'REMOTE_RENTER_POLICY060_REQUIRED_OBJECT_MISSING';
  END IF;

  SELECT coin_scale,coin_price_rupiah INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE;

  IF v_scale IS DISTINCT FROM 1 OR v_price IS DISTINCT FROM 10 THEN
    RAISE EXCEPTION 'REMOTE_RENTER_POLICY060_REQUIRES_NATIVE_COIN_RP10_BASELINE';
  END IF;
END;
$db060_preflight$;

-- Store policy acceptance once per rental account and policy version, not only on one phone.
-- Session/install identifiers are retained as audit metadata; they are intentionally not FKs
-- so normal session revocation/cleanup cannot erase or block the acknowledgement history.
CREATE TABLE IF NOT EXISTS androiddb_v0.remote_policy_acknowledgements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  rental_account_id uuid NOT NULL REFERENCES androiddb_v0.rental_accounts(id) ON DELETE CASCADE,
  client_session_id uuid NOT NULL,
  client_install_id text NOT NULL,
  policy_version text NOT NULL
    CHECK (policy_version='remote-play-renter-v2-20261226'),
  accepted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (rental_account_id,policy_version)
);
CREATE INDEX IF NOT EXISTS androiddb_v0_remote_policy_ack_org_idx
  ON androiddb_v0.remote_policy_acknowledgements(org_id,accepted_at DESC);

ALTER TABLE androiddb_v0.remote_policy_acknowledgements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE androiddb_v0.remote_policy_acknowledgements FROM PUBLIC;
REVOKE ALL ON TABLE androiddb_v0.remote_policy_acknowledgements
  FROM stardesk_v0_runtime,stardesk_v0_login;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_policy_status(
  p_session_token text,
  p_policy_version text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  v_accepted_at timestamptz;
BEGIN
  IF p_policy_version IS DISTINCT FROM 'remote-play-renter-v2-20261226' THEN
    RAISE EXCEPTION 'REMOTE_POLICY_VERSION_UNSUPPORTED';
  END IF;

  c:=private.androiddb_v0_get_client(p_session_token);

  SELECT a.accepted_at INTO v_accepted_at
  FROM androiddb_v0.remote_policy_acknowledgements a
  WHERE a.rental_account_id=c.rental_account_id
    AND a.policy_version=p_policy_version;

  RETURN jsonb_build_object(
    'ok',true,
    'accepted',v_accepted_at IS NOT NULL,
    'policy_version',p_policy_version,
    'accepted_at',v_accepted_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_policy_acknowledge(
  p_session_token text,
  p_policy_version text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  c androiddb_v0.client_sessions%ROWTYPE;
  v_org_id uuid;
  v_accepted_at timestamptz;
  v_inserted integer:=0;
BEGIN
  IF p_policy_version IS DISTINCT FROM 'remote-play-renter-v2-20261226' THEN
    RAISE EXCEPTION 'REMOTE_POLICY_VERSION_UNSUPPORTED';
  END IF;

  c:=private.androiddb_v0_get_client(p_session_token);

  SELECT r.org_id INTO v_org_id
  FROM androiddb_v0.rental_accounts r
  WHERE r.id=c.rental_account_id
    AND r.status='active';

  IF v_org_id IS NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_ACCOUNT_DISABLED';
  END IF;

  INSERT INTO androiddb_v0.remote_policy_acknowledgements(
    org_id,rental_account_id,client_session_id,client_install_id,policy_version
  ) VALUES(
    v_org_id,c.rental_account_id,c.id,c.client_install_id,p_policy_version
  )
  ON CONFLICT (rental_account_id,policy_version) DO NOTHING;

  GET DIAGNOSTICS v_inserted = ROW_COUNT;

  SELECT a.accepted_at INTO v_accepted_at
  FROM androiddb_v0.remote_policy_acknowledgements a
  WHERE a.rental_account_id=c.rental_account_id
    AND a.policy_version=p_policy_version;

  IF v_accepted_at IS NULL THEN
    RAISE EXCEPTION 'REMOTE_POLICY_ACKNOWLEDGEMENT_NOT_PERSISTED';
  END IF;

  IF v_inserted=1 THEN
    INSERT INTO androiddb_v0.audit_events(
      org_id,actor_family,actor_id,event_name,target_id,payload
    ) VALUES(
      v_org_id,'client',c.id::text,'remote_renter_policy_acknowledged',
      c.rental_account_id::text,
      jsonb_build_object(
        'policy_version',p_policy_version,
        'client_install_id',c.client_install_id,
        'accepted_at',v_accepted_at
      )
    );
  END IF;

  RETURN jsonb_build_object(
    'ok',true,
    'accepted',true,
    'already_accepted',v_inserted=0,
    'policy_version',p_policy_version,
    'accepted_at',v_accepted_at
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_remote_policy_status(text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_remote_policy_acknowledge(text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_policy_status(text,text)
  TO stardesk_v0_runtime,stardesk_v0_login;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_remote_policy_acknowledge(text,text)
  TO stardesk_v0_runtime,stardesk_v0_login;

COMMENT ON FUNCTION api.androiddb_v0_remote_policy_status(text,text)
  IS 'STAR_DESK_REMOTE_RENTER_POLICY_STATUS_060';
COMMENT ON FUNCTION api.androiddb_v0_remote_policy_acknowledge(text,text)
  IS 'STAR_DESK_REMOTE_RENTER_POLICY_ACK_060';

CREATE OR REPLACE FUNCTION private.androiddb_v0_require_remote_policy_ack(
  p_rental_account_id uuid
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','pg_catalog'
AS $function$
BEGIN
  IF p_rental_account_id IS NULL OR NOT EXISTS (
    SELECT 1
    FROM androiddb_v0.remote_policy_acknowledgements a
    WHERE a.rental_account_id=p_rental_account_id
      AND a.policy_version='remote-play-renter-v2-20261226'
  ) THEN
    RAISE EXCEPTION 'REMOTE_RENTER_POLICY_ACK_REQUIRED';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION private.androiddb_v0_require_remote_policy_ack(uuid) FROM PUBLIC;

-- Enforce acceptance at the DB boundary, not only in the APK/Web popup.
-- Both POWER ON and PLAY reservation must refuse accounts that have not accepted.
DO $enforce_policy060$
DECLARE
  v_sig text;
  v_oid oid;
  v_def text;
  v_call text:='c:=private.androiddb_v0_get_client(p_session_token);';
  v_guard text:=E'c:=private.androiddb_v0_get_client(p_session_token);\n  PERFORM private.androiddb_v0_require_remote_policy_ack(c.rental_account_id);';
BEGIN
  FOREACH v_sig IN ARRAY ARRAY[
    'api.androiddb_v0_remote_request_session(text,uuid,text)',
    'api.androiddb_v0_remote_wol_power_on(text,uuid,text)'
  ] LOOP
    v_oid:=to_regprocedure(v_sig);
    IF v_oid IS NULL THEN
      RAISE EXCEPTION 'REMOTE_RENTER_POLICY060_REQUIRED_RPC_MISSING:%',v_sig;
    END IF;

    v_def:=pg_get_functiondef(v_oid);
    IF position('PERFORM private.androiddb_v0_require_remote_policy_ack(c.rental_account_id);' IN v_def)=0 THEN
      IF position(v_call IN v_def)=0 THEN
        RAISE EXCEPTION 'REMOTE_RENTER_POLICY060_CLIENT_AUTH_ANCHOR_MISSING:%',v_sig;
      END IF;
      v_def:=replace(v_def,v_call,v_guard);
      EXECUTE v_def;
    END IF;

    v_def:=pg_get_functiondef(v_oid);
    IF position('PERFORM private.androiddb_v0_require_remote_policy_ack(c.rental_account_id);' IN v_def)=0 THEN
      RAISE EXCEPTION 'REMOTE_RENTER_POLICY060_ENFORCEMENT_POSTCHECK_FAILED:%',v_sig;
    END IF;
  END LOOP;
END;
$enforce_policy060$;

-- Apply the new lot lifetime at the authoritative top-up creation boundary.
-- Thresholds are projected wallet Coin after expired lots are settled and the new top-up is added.
-- Each approved top-up still receives its own lot; already-created lots are never extended.
DO $expiry_policy060$
DECLARE
  v_definition text;
  v_updated text;
  v_oid oid:=to_regprocedure('api.androiddb_v0_remote_coin_create_topup(text,bigint,text)');
  v_old text[]:=ARRAY[
    'WHEN projected<4000*unit_scale THEN 3',
    'WHEN projected<8000*unit_scale THEN 7',
    'WHEN projected<12000*unit_scale THEN 10',
    'WHEN projected<16000*unit_scale THEN 14',
    'WHEN projected<20000*unit_scale THEN 17',
    'WHEN projected<24000*unit_scale THEN 21',
    'WHEN projected<28000*unit_scale THEN 24',
    'WHEN projected<32000*unit_scale THEN 28'
  ];
  v_new text[]:=ARRAY[
    'WHEN projected<=1000*unit_scale THEN 3',
    'WHEN projected<=2000*unit_scale THEN 5',
    'WHEN projected<=3000*unit_scale THEN 7',
    'WHEN projected<=4000*unit_scale THEN 15',
    'WHEN projected<=5000*unit_scale THEN 19',
    'WHEN projected<=6000*unit_scale THEN 23',
    'WHEN projected<=7000*unit_scale THEN 27'
  ];
  i integer;
BEGIN
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'REMOTE_COIN_TOPUP_RPC_MISSING_FOR_EXPIRY_POLICY060';
  END IF;

  v_definition:=pg_get_functiondef(v_oid);
  IF position('projected:=current_balance+coins' IN v_definition)=0
     OR position('private.androiddb_v0_expire_wallet' IN v_definition)=0 THEN
    RAISE EXCEPTION 'REMOTE_COIN_TOPUP_RPC060_EXPECTED_NATIVE_WALLET_FLOW';
  END IF;

  -- Idempotent rerun: accept the exact new tier set, otherwise require the full old tier set.
  IF position(v_new[1] IN v_definition)>0
     AND position(v_new[2] IN v_definition)>0
     AND position(v_new[3] IN v_definition)>0
     AND position(v_new[4] IN v_definition)>0
     AND position(v_new[5] IN v_definition)>0
     AND position(v_new[6] IN v_definition)>0
     AND position(v_new[7] IN v_definition)>0
     AND position(v_old[8] IN v_definition)=0 THEN
    NULL;
  ELSE
    FOREACH i IN ARRAY ARRAY[1,2,3,4,5,6,7,8] LOOP
      IF position(v_old[i] IN v_definition)=0 THEN
        RAISE EXCEPTION 'REMOTE_COIN_EXPIRY_POLICY060_OLD_TIER_NOT_FOUND:%',v_old[i];
      END IF;
    END LOOP;

    v_updated:=v_definition;
    FOR i IN 1..7 LOOP
      v_updated:=replace(v_updated,v_old[i],v_new[i]);
    END LOOP;
    -- The final old 28-day tier is removed: the existing ELSE branch is the 30-day cap.
    v_updated:=replace(v_updated,v_old[8],'');

    IF v_updated=v_definition
       OR position(v_new[1] IN v_updated)=0
       OR position(v_new[7] IN v_updated)=0
       OR position(v_old[8] IN v_updated)>0 THEN
      RAISE EXCEPTION 'REMOTE_COIN_EXPIRY_POLICY060_REWRITE_FAILED';
    END IF;

    EXECUTE v_updated;
    v_definition:=pg_get_functiondef(v_oid);
  END IF;

  IF position(v_new[1] IN v_definition)=0
     OR position(v_new[2] IN v_definition)=0
     OR position(v_new[3] IN v_definition)=0
     OR position(v_new[4] IN v_definition)=0
     OR position(v_new[5] IN v_definition)=0
     OR position(v_new[6] IN v_definition)=0
     OR position(v_new[7] IN v_definition)=0
     OR position('projected<4000*unit_scale' IN v_definition)>0
     OR position('projected<8000*unit_scale' IN v_definition)>0
     OR position('projected<32000*unit_scale' IN v_definition)>0 THEN
    RAISE EXCEPTION 'REMOTE_COIN_EXPIRY_POLICY060_POSTCHECK_FAILED';
  END IF;
END;
$expiry_policy060$;

COMMENT ON FUNCTION api.androiddb_v0_remote_coin_create_topup(text,bigint,text)
  IS 'STAR_DESK_REMOTE_COIN_EXPIRY_POLICY_060';

DO $db060_postflight$
BEGIN
  IF obj_description(
       'api.androiddb_v0_remote_policy_status(text,text)'::regprocedure,'pg_proc'
     ) IS DISTINCT FROM 'STAR_DESK_REMOTE_RENTER_POLICY_STATUS_060'
     OR obj_description(
       'api.androiddb_v0_remote_policy_acknowledge(text,text)'::regprocedure,'pg_proc'
     ) IS DISTINCT FROM 'STAR_DESK_REMOTE_RENTER_POLICY_ACK_060'
     OR obj_description(
       'api.androiddb_v0_remote_coin_create_topup(text,bigint,text)'::regprocedure,'pg_proc'
     ) IS DISTINCT FROM 'STAR_DESK_REMOTE_COIN_EXPIRY_POLICY_060'
     OR NOT has_function_privilege(
       'stardesk_v0_runtime','api.androiddb_v0_remote_policy_status(text,text)','EXECUTE'
     )
     OR NOT has_function_privilege(
       'stardesk_v0_runtime','api.androiddb_v0_remote_policy_acknowledge(text,text)','EXECUTE'
     )
     OR has_table_privilege(
       'stardesk_v0_runtime','androiddb_v0.remote_policy_acknowledgements','SELECT'
     )
     OR has_table_privilege(
       'stardesk_v0_runtime','androiddb_v0.remote_policy_acknowledgements','INSERT'
     ) THEN
    RAISE EXCEPTION 'REMOTE_RENTER_POLICY060_POSTFLIGHT_FAILED';
  END IF;
END;
$db060_postflight$;

COMMIT;
