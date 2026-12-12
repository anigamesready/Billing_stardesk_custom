\set ON_ERROR_STOP on

-- Disposable PostgreSQL smoke test for migration 035 only.
-- The reduced schema models the exact tables and admin helper this migration touches.
CREATE ROLE stardesk_v0_runtime NOLOGIN;
CREATE SCHEMA androiddb_v0;
CREATE SCHEMA private;
CREATE SCHEMA api;

CREATE TABLE public.organizations(id uuid PRIMARY KEY);
CREATE TABLE public.admin_accounts(
  auth_user_id uuid NOT NULL,
  org_id uuid NOT NULL REFERENCES public.organizations(id)
);

CREATE TABLE androiddb_v0.rental_pcs(
  id uuid PRIMARY KEY,
  org_id uuid NOT NULL REFERENCES public.organizations(id),
  display_name text NOT NULL,
  hourly_rupiah integer NOT NULL,
  hourly_coin_units bigint NOT NULL,
  enabled boolean NOT NULL DEFAULT true,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE androiddb_v0.agent_devices(
  id uuid PRIMARY KEY,
  org_id uuid NOT NULL REFERENCES public.organizations(id),
  rental_pc_id uuid NOT NULL REFERENCES androiddb_v0.rental_pcs(id),
  revoked_at timestamptz,
  stardesk_session_active boolean NOT NULL DEFAULT false,
  stardesk_session_state text NOT NULL DEFAULT 'unknown'
);
CREATE TABLE androiddb_v0.coin_rental_sessions(
  id uuid PRIMARY KEY,
  rental_pc_id uuid NOT NULL REFERENCES androiddb_v0.rental_pcs(id),
  status text NOT NULL
);
CREATE TABLE androiddb_v0.audit_events(
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  org_id uuid NOT NULL,
  actor_family text NOT NULL,
  actor_id text NOT NULL,
  event_name text NOT NULL,
  target_id text NOT NULL,
  payload jsonb NOT NULL
);

CREATE OR REPLACE FUNCTION private.androiddb_v0_require_admin(p_session_token text)
RETURNS public.admin_accounts
LANGUAGE plpgsql
AS $$
DECLARE a public.admin_accounts%ROWTYPE;
BEGIN
  IF p_session_token<>'owner-test-token' THEN
    RAISE EXCEPTION 'AUTH_REQUIRED';
  END IF;
  SELECT * INTO a FROM public.admin_accounts LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'ADMIN_FIXTURE_MISSING'; END IF;
  RETURN a;
END;
$$;

INSERT INTO public.organizations(id)
VALUES('10000000-0000-0000-0000-000000000001');
INSERT INTO public.admin_accounts(auth_user_id,org_id)
VALUES('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001');

INSERT INTO androiddb_v0.rental_pcs(id,org_id,display_name,hourly_rupiah,hourly_coin_units)
VALUES
 ('30000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','Galtys',6000,8000000),
 ('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','RTX 3060',7000,700),
 ('30000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','RTX 5060',8000,80000);

INSERT INTO androiddb_v0.agent_devices(id,org_id,rental_pc_id)
VALUES('40000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',
       '30000000-0000-0000-0000-000000000001');

\echo 'Apply migration 035: repair rental PC rate units and add Agent PC access RPC'
\i backend/android-db/migrations/035_admin_unified_agent_tariff.sql

DO $$
BEGIN
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.rental_pcs
    WHERE hourly_coin_units::numeric IS DISTINCT FROM hourly_rupiah::numeric*10
  ) THEN
    RAISE EXCEPTION 'RP10_TARIFF_NORMALIZATION_FAILED';
  END IF;
  IF (SELECT hourly_coin_units FROM androiddb_v0.rental_pcs
      WHERE id='30000000-0000-0000-0000-000000000001')<>60000 THEN
    RAISE EXCEPTION 'GAL TYS_EXPECTED_60000_INTERNAL_UNITS';
  END IF;
  IF (SELECT hourly_coin_units FROM androiddb_v0.rental_pcs
      WHERE id='30000000-0000-0000-0000-000000000002')<>70000 THEN
    RAISE EXCEPTION 'RTX3060_EXPECTED_70000_INTERNAL_UNITS';
  END IF;
END;
$$;

-- Disabling a PC while StarDesk itself reports an active session must fail closed.
UPDATE androiddb_v0.agent_devices SET stardesk_session_active=true
WHERE id='40000000-0000-0000-0000-000000000001';
DO $smoke$
DECLARE result jsonb;
BEGIN
  BEGIN
    result:=api.androiddb_v0_admin_agent_set_enabled(
      'owner-test-token','40000000-0000-0000-0000-000000000001',false);
    RAISE EXCEPTION 'ACTIVE_STAR DESK_DISABLE_SHOULD_FAIL';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'ANDROIDDB_V0_AGENT_PC_SESSION_ACTIVE' THEN RAISE; END IF;
  END;
END;
$smoke$;

UPDATE androiddb_v0.agent_devices SET stardesk_session_active=false
WHERE id='40000000-0000-0000-0000-000000000001';

-- An open Remote Coin reservation must also block disabling the PC.
INSERT INTO androiddb_v0.coin_rental_sessions(id,rental_pc_id,status)
VALUES('50000000-0000-0000-0000-000000000001',
       '30000000-0000-0000-0000-000000000001','requested');
DO $$
DECLARE result jsonb;
BEGIN
  BEGIN
    result:=api.androiddb_v0_admin_agent_set_enabled(
      'owner-test-token','40000000-0000-0000-0000-000000000001',false);
    RAISE EXCEPTION 'ACTIVE_PC_DISABLE_SHOULD_FAIL';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'ANDROIDDB_V0_AGENT_PC_SESSION_ACTIVE' THEN RAISE; END IF;
  END;
  IF NOT (SELECT enabled FROM androiddb_v0.rental_pcs
          WHERE id='30000000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION 'PC_DISABLED_DURING_ACTIVE_RESERVATION';
  END IF;
END;
$$;

UPDATE androiddb_v0.coin_rental_sessions SET status='ended'
WHERE id='50000000-0000-0000-0000-000000000001';
DO $$
DECLARE result jsonb;
BEGIN
  result:=api.androiddb_v0_admin_agent_set_enabled(
    'owner-test-token','40000000-0000-0000-0000-000000000001',false);
  IF result->>'ok'<>'true' OR result->>'enabled'<>'false' THEN
    RAISE EXCEPTION 'AGENT_DISABLE_RPC_FAILED:%',result;
  END IF;
  result:=api.androiddb_v0_admin_agent_set_enabled(
    'owner-test-token','40000000-0000-0000-0000-000000000001',true);
  IF result->>'ok'<>'true' OR result->>'enabled'<>'true' THEN
    RAISE EXCEPTION 'AGENT_ENABLE_RPC_FAILED:%',result;
  END IF;
  IF (SELECT count(*) FROM androiddb_v0.audit_events
      WHERE event_name='agent_pc_remote_access_updated')<>2 THEN
    RAISE EXCEPTION 'AGENT_ENABLE_AUDIT_EVENT_MISSING';
  END IF;
END;
$$;

SELECT 'PASS: migration 035 corrected all rental PC tariff units to Rupiah x10 and guarded Agent access toggles' AS result;
