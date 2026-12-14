-- Disposable fixture for migrations 049 and 056. No production DB is touched.
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;
DO $$ BEGIN CREATE ROLE stardesk_v0_runtime; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE stardesk_v0_owner; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE ani_api_runtime; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE SCHEMA IF NOT EXISTS private;
CREATE SCHEMA IF NOT EXISTS api;
CREATE SCHEMA IF NOT EXISTS androiddb_v0;

CREATE TABLE private.stardesk_custom_install_meta (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton IS TRUE),
  schema_version text NOT NULL,
  source_ref text NOT NULL,
  runtime_role text NOT NULL,
  api_login_role text NOT NULL
);
INSERT INTO private.stardesk_custom_install_meta(singleton,schema_version,source_ref,runtime_role,api_login_role)
VALUES (true,'androiddb_v0_048_agent_pulse_request_batch','PARTNER_5_TOPUP_CAP_053','stardesk_v0_runtime','stardesk_v0_login');

CREATE TABLE public.organizations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL DEFAULT 'Test org'
);
CREATE TABLE public.admin_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  auth_user_id uuid NOT NULL,
  role text NOT NULL,
  org_id uuid NOT NULL REFERENCES public.organizations(id),
  status text NOT NULL DEFAULT 'active'
);
CREATE TABLE androiddb_v0.rental_pcs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id),
  display_name text NOT NULL,
  gpu_class text NOT NULL DEFAULT 'RTX 5060',
  hourly_rupiah integer NOT NULL DEFAULT 8000,
  hourly_coin_units integer NOT NULL DEFAULT 800,
  enabled boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE androiddb_v0.agent_devices (
  id uuid PRIMARY KEY,
  org_id uuid NOT NULL REFERENCES public.organizations(id),
  rental_pc_id uuid NOT NULL UNIQUE REFERENCES androiddb_v0.rental_pcs(id),
  agent_token_hash text NOT NULL UNIQUE,
  status text NOT NULL DEFAULT 'online',
  revoked_at timestamptz
);
CREATE TABLE androiddb_v0.audit_events (
  id bigserial PRIMARY KEY,
  org_id uuid NOT NULL,
  actor_family text NOT NULL,
  actor_id text NOT NULL,
  event_name text NOT NULL,
  target_id text NOT NULL,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE OR REPLACE FUNCTION private.androiddb_v0_require_admin(p_session_token text)
RETURNS public.admin_accounts
LANGUAGE plpgsql SECURITY DEFINER
AS $$
DECLARE a public.admin_accounts%ROWTYPE;
BEGIN
  IF p_session_token <> 'test-admin-token' THEN RAISE EXCEPTION 'ADMIN_SESSION_INVALID'; END IF;
  SELECT * INTO a FROM public.admin_accounts WHERE role='SUPER_ADMIN' AND status='active' LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'OWNER_ONLY'; END IF;
  RETURN a;
END;
$$;

INSERT INTO public.organizations(id,name)
VALUES ('10000000-0000-4000-8000-000000000001','Ani WoL Fixture');
INSERT INTO public.admin_accounts(auth_user_id,role,org_id,status)
VALUES ('20000000-0000-4000-8000-000000000002','SUPER_ADMIN',
        '10000000-0000-4000-8000-000000000001','active');
INSERT INTO androiddb_v0.rental_pcs(id,org_id,display_name)
VALUES
 ('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','PC Lokasi A'),
 ('30000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','PC Lokasi B'),
 ('30000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000001','PC Belum Pair');
INSERT INTO androiddb_v0.agent_devices(id,org_id,rental_pc_id,agent_token_hash)
VALUES
 ('40000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001',encode(extensions.digest(convert_to('agent-token-a','UTF8'),'sha256'),'hex')),
 ('40000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000002',encode(extensions.digest(convert_to('agent-token-b','UTF8'),'sha256'),'hex'))
ON CONFLICT DO NOTHING;
