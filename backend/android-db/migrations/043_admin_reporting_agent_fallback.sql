-- StarDesk Custom 043: restore Admin Coin/Partner reports and safe Agent revoke fallback.
-- Baseline is the live 042 meter-continuity schema. No legacy Reseller commerce tables are installed.
BEGIN;

DO $preflight$
DECLARE
  v text; scale_value integer; price_value integer;
  missing text[];
BEGIN
  SELECT schema_version INTO v
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;
  SELECT coin_scale,coin_price_rupiah INTO scale_value,price_value
  FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;
  IF v <> 'androiddb_v0_042_agent_stop_meter_continuity'
     OR scale_value <> 1 OR price_value <> 10 THEN
    RAISE EXCEPTION 'STAR_DESK_043_REQUIRES_042_NATIVE_COIN (schema %, scale %, price %)',
      v,scale_value,price_value;
  END IF;
  SELECT array_remove(ARRAY[
    CASE WHEN to_regclass('androiddb_v0.agent_devices') IS NULL THEN 'androiddb_v0.agent_devices' END,
    CASE WHEN to_regclass('androiddb_v0.agent_enrollments') IS NULL THEN 'androiddb_v0.agent_enrollments' END,
    CASE WHEN to_regclass('androiddb_v0.rental_pcs') IS NULL THEN 'androiddb_v0.rental_pcs' END,
    CASE WHEN to_regclass('androiddb_v0.coin_topup_orders') IS NULL THEN 'androiddb_v0.coin_topup_orders' END,
    CASE WHEN to_regclass('androiddb_v0.coin_wallets') IS NULL THEN 'androiddb_v0.coin_wallets' END,
    CASE WHEN to_regclass('androiddb_v0.coin_lots') IS NULL THEN 'androiddb_v0.coin_lots' END,
    CASE WHEN to_regclass('androiddb_v0.coin_ledger') IS NULL THEN 'androiddb_v0.coin_ledger' END,
    CASE WHEN to_regclass('androiddb_v0.coin_rental_sessions') IS NULL THEN 'androiddb_v0.coin_rental_sessions' END,
    CASE WHEN to_regclass('androiddb_v0.partner_profiles') IS NULL THEN 'androiddb_v0.partner_profiles' END,
    CASE WHEN to_regclass('androiddb_v0.partner_registration_requests') IS NULL THEN 'androiddb_v0.partner_registration_requests' END,
    CASE WHEN to_regclass('androiddb_v0.partner_commission_ledger') IS NULL THEN 'androiddb_v0.partner_commission_ledger' END,
    CASE WHEN to_regprocedure('private.androiddb_v0_require_admin(text)') IS NULL THEN 'private.androiddb_v0_require_admin(text)' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_admin_partner_reporting_summary(text,timestamptz,timestamptz)') IS NULL THEN 'api.androiddb_v0_admin_partner_reporting_summary(text,timestamptz,timestamptz)' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)') IS NULL THEN 'api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)' END
  ],NULL) INTO missing;
  IF coalesce(cardinality(missing),0)>0 THEN
    RAISE EXCEPTION 'STAR_DESK_043_REQUIRED_SCHEMA_OR_PARTNER_RPC_MISSING: %',
      array_to_string(missing,', ');
  END IF;
END;
$preflight$;

-- A revoked Agent stays revoked permanently. This table snapshots the PC
-- configuration and revoke event so the same rental PC can be paired to a
-- freshly installed Agent identity without reusing the old credential.
CREATE TABLE IF NOT EXISTS androiddb_v0.agent_revocation_fallbacks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  agent_device_id uuid NOT NULL,
  rental_pc_id uuid NOT NULL REFERENCES androiddb_v0.rental_pcs(id) ON DELETE RESTRICT,
  display_name text NOT NULL,
  gpu_class text NOT NULL,
  hourly_rupiah integer NOT NULL,
  hourly_coin_units integer NOT NULL,
  pc_enabled boolean NOT NULL,
  computer_name text NOT NULL DEFAULT '',
  windows_version text NOT NULL DEFAULT '',
  gpu_name text NOT NULL DEFAULT '',
  agent_version text NOT NULL DEFAULT '',
  paired_at timestamptz NOT NULL,
  last_heartbeat_at timestamptz,
  revoked_at timestamptz NOT NULL,
  revoked_by uuid,
  revoke_reason text NOT NULL DEFAULT 'Owner revoked pairing',
  restored_at timestamptz,
  restored_by uuid,
  replacement_agent_device_id uuid,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT androiddb_v0_agent_revocation_fallback_identity_uq UNIQUE(agent_device_id),
  CONSTRAINT androiddb_v0_agent_revocation_fallback_restore_ck CHECK (
    (restored_at IS NULL AND restored_by IS NULL AND replacement_agent_device_id IS NULL)
    OR (restored_at IS NOT NULL AND restored_by IS NOT NULL AND replacement_agent_device_id IS NOT NULL)
  )
);
-- Backfill Agents revoked before DB 043 so the new Admin fallback table is useful
-- immediately after upgrade, not only for revokes performed in the future.
INSERT INTO androiddb_v0.agent_revocation_fallbacks(
  org_id,agent_device_id,rental_pc_id,display_name,gpu_class,
  hourly_rupiah,hourly_coin_units,pc_enabled,computer_name,
  windows_version,gpu_name,agent_version,paired_at,last_heartbeat_at,
  revoked_at,revoked_by,revoke_reason
)
SELECT d.org_id,d.id,d.rental_pc_id,pc.display_name,pc.gpu_class,
  pc.hourly_rupiah,pc.hourly_coin_units,pc.enabled,d.computer_name,
  d.windows_version,d.gpu_name,d.agent_version,d.paired_at,d.last_heartbeat_at,
  coalesce(d.revoked_at,d.updated_at,clock_timestamp()),NULL,'Agent was already revoked before DB 043'
FROM androiddb_v0.agent_devices d
JOIN androiddb_v0.rental_pcs pc ON pc.id=d.rental_pc_id
WHERE d.revoked_at IS NOT NULL OR d.status='revoked'
ON CONFLICT(agent_device_id) DO NOTHING;

CREATE INDEX IF NOT EXISTS androiddb_v0_agent_revocation_fallback_owner_idx
  ON androiddb_v0.agent_revocation_fallbacks(org_id,revoked_at DESC);
CREATE INDEX IF NOT EXISTS androiddb_v0_agent_revocation_fallback_open_idx
  ON androiddb_v0.agent_revocation_fallbacks(org_id,created_at DESC)
  WHERE restored_at IS NULL;

ALTER TABLE androiddb_v0.agent_revocation_fallbacks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE androiddb_v0.agent_revocation_fallbacks
  FROM PUBLIC,stardesk_v0_runtime,stardesk_v0_login;

-- The old table-level UNIQUE(rental_pc_id) included revoked rows forever.
-- Replace it with a partial unique index: one live Agent per PC, while keeping
-- every revoked identity as an immutable history row.
DO $drop_old_pc_unique$
DECLARE c record;
BEGIN
  FOR c IN
    SELECT conname
    FROM pg_constraint
    WHERE conrelid='androiddb_v0.agent_devices'::regclass
      AND contype='u'
      AND pg_get_constraintdef(oid)='UNIQUE (rental_pc_id)'
  LOOP
    EXECUTE format('ALTER TABLE androiddb_v0.agent_devices DROP CONSTRAINT %I',c.conname);
  END LOOP;
END;
$drop_old_pc_unique$;
CREATE UNIQUE INDEX IF NOT EXISTS androiddb_v0_agent_devices_active_pc_uidx
  ON androiddb_v0.agent_devices(rental_pc_id)
  WHERE revoked_at IS NULL;

-- Preserve the original revoke contract, but write the fallback snapshot in the
-- same transaction as revocation. Repeated revoke calls are idempotent.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_revoke(
  p_session_token text,p_agent_device_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  d androiddb_v0.agent_devices%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
  fallback_id uuid;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT * INTO d
  FROM androiddb_v0.agent_devices
  WHERE id=p_agent_device_id AND org_id=a.org_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_NOT_FOUND'; END IF;

  IF EXISTS(
    SELECT 1 FROM androiddb_v0.coin_rental_sessions
    WHERE agent_device_id=d.id AND status='connected'
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION';
  END IF;
  IF EXISTS(
    SELECT 1 FROM androiddb_v0.agent_stop_commands
    WHERE agent_device_id=d.id AND status='pending'
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_STOP_CONFIRMATION_PENDING';
  END IF;

  SELECT * INTO pc FROM androiddb_v0.rental_pcs WHERE id=d.rental_pc_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_NOT_FOUND'; END IF;

  SELECT id INTO fallback_id
  FROM androiddb_v0.agent_revocation_fallbacks
  WHERE agent_device_id=d.id;

  IF d.revoked_at IS NULL THEN
    INSERT INTO androiddb_v0.agent_revocation_fallbacks(
      org_id,agent_device_id,rental_pc_id,display_name,gpu_class,
      hourly_rupiah,hourly_coin_units,pc_enabled,computer_name,
      windows_version,gpu_name,agent_version,paired_at,last_heartbeat_at,
      revoked_at,revoked_by,revoke_reason
    ) VALUES(
      d.org_id,d.id,d.rental_pc_id,pc.display_name,pc.gpu_class,
      pc.hourly_rupiah,pc.hourly_coin_units,pc.enabled,d.computer_name,
      d.windows_version,d.gpu_name,d.agent_version,d.paired_at,d.last_heartbeat_at,
      clock_timestamp(),a.auth_user_id,'Owner revoked pairing'
    )
    ON CONFLICT(agent_device_id) DO NOTHING
    RETURNING id INTO fallback_id;

    UPDATE androiddb_v0.agent_devices
    SET revoked_at=clock_timestamp(),status='revoked',updated_at=clock_timestamp()
    WHERE id=d.id AND org_id=a.org_id;

    UPDATE androiddb_v0.agent_commands
    SET status='expired',completed_at=clock_timestamp()
    WHERE agent_device_id=d.id AND status IN ('queued','delivered','started');

    UPDATE androiddb_v0.agent_enrollments
    SET status='revoked'
    WHERE agent_device_id=d.id;
  END IF;

  IF fallback_id IS NULL THEN
    SELECT id INTO fallback_id
    FROM androiddb_v0.agent_revocation_fallbacks
    WHERE agent_device_id=d.id;
  END IF;

  INSERT INTO androiddb_v0.audit_events(org_id,actor_family,actor_id,event_name,target_id,payload)
  VALUES(a.org_id,'admin',a.auth_user_id::text,'agent_revoked',d.id::text,
    jsonb_build_object('fallback_id',fallback_id,'rental_pc_id',d.rental_pc_id));

  RETURN jsonb_build_object(
    'ok',true,'agent_device_id',d.id,'status','revoked',
    'fallback_id',fallback_id
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_revocation_list(
  p_session_token text,p_limit integer DEFAULT 200
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  rows_json jsonb;
  lim integer:=least(greatest(coalesce(p_limit,200),1),500);
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.revoked_at DESC),'[]'::jsonb)
  INTO rows_json
  FROM (
    SELECT f.id AS fallback_id,f.agent_device_id,f.rental_pc_id,
      f.display_name,f.gpu_class,f.hourly_rupiah,f.hourly_coin_units,
      f.pc_enabled,f.computer_name,f.windows_version,f.gpu_name,f.agent_version,
      f.paired_at,f.last_heartbeat_at,f.revoked_at,f.revoke_reason,
      f.restored_at,f.replacement_agent_device_id,
      (f.restored_at IS NOT NULL) AS restored
    FROM androiddb_v0.agent_revocation_fallbacks f
    WHERE f.org_id=a.org_id
    ORDER BY f.revoked_at DESC
    LIMIT lim
  ) x;
  RETURN jsonb_build_object(
    'ok',true,'fallbacks',rows_json,
    'fallback_count',jsonb_array_length(rows_json),
    'pending_count',(SELECT count(*) FROM androiddb_v0.agent_revocation_fallbacks
      WHERE org_id=a.org_id AND restored_at IS NULL),
    'server_time',clock_timestamp()
  );
END;
$function$;

-- The restore action requires a *new* pending pairing code and token hash.
-- It links that new identity to the original PC/rate, while the old identity
-- and its old agent_enrollments row stay revoked and unusable.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_restore(
  p_session_token text,p_fallback_id uuid,p_pair_code text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public','androiddb_v0','private','extensions','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  f androiddb_v0.agent_revocation_fallbacks%ROWTYPE;
  e androiddb_v0.agent_enrollments%ROWTYPE;
  pc androiddb_v0.rental_pcs%ROWTYPE;
  new_device_id uuid;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);

  IF p_fallback_id IS NULL
     OR length(btrim(coalesce(p_pair_code,'')))<>8
     OR p_pair_code !~ '^[0-9]{8}$' THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_RESTORE_INPUT_INVALID';
  END IF;

  SELECT * INTO f
  FROM androiddb_v0.agent_revocation_fallbacks
  WHERE id=p_fallback_id AND org_id=a.org_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_FALLBACK_NOT_FOUND'; END IF;
  IF f.restored_at IS NOT NULL THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_FALLBACK_ALREADY_RESTORED';
  END IF;

  SELECT * INTO pc
  FROM androiddb_v0.rental_pcs
  WHERE id=f.rental_pc_id AND org_id=a.org_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_FALLBACK_PC_MISSING'; END IF;

  IF EXISTS(
    SELECT 1 FROM androiddb_v0.agent_devices
    WHERE rental_pc_id=f.rental_pc_id AND revoked_at IS NULL
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_ALREADY_HAS_ACTIVE_AGENT';
  END IF;

  SELECT * INTO e
  FROM androiddb_v0.agent_enrollments
  WHERE pair_code_hash=encode(extensions.digest(p_pair_code,'sha256'),'hex')
    AND status='pending'
    AND expires_at>clock_timestamp()
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PAIR_CODE_INVALID_OR_EXPIRED'; END IF;
  IF e.agent_device_id=f.agent_device_id THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_OLD_IDENTITY_CANNOT_BE_RESTORED';
  END IF;
  IF EXISTS(SELECT 1 FROM androiddb_v0.agent_devices WHERE id=e.agent_device_id)
     OR EXISTS(SELECT 1 FROM androiddb_v0.agent_devices WHERE agent_token_hash=e.agent_token_hash) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_NEW_IDENTITY_ALREADY_EXISTS';
  END IF;

  INSERT INTO androiddb_v0.agent_devices(
    id,org_id,rental_pc_id,agent_token_hash,computer_name,windows_version,
    gpu_name,agent_version,status,last_heartbeat_at,paired_at,updated_at,revoked_at
  ) VALUES(
    e.agent_device_id,f.org_id,f.rental_pc_id,e.agent_token_hash,
    left(coalesce(e.computer_name,''),120),
    left(coalesce(e.windows_version,''),160),
    left(coalesce(e.gpu_name,''),160),
    left(coalesce(e.agent_version,''),80),
    'offline',NULL,clock_timestamp(),clock_timestamp(),NULL
  )
  RETURNING id INTO new_device_id;

  UPDATE androiddb_v0.agent_enrollments
  SET status='paired',approved_by=a.auth_user_id,approved_at=clock_timestamp(),
      rental_pc_id=f.rental_pc_id
  WHERE id=e.id;

  UPDATE androiddb_v0.agent_revocation_fallbacks
  SET restored_at=clock_timestamp(),restored_by=a.auth_user_id,
      replacement_agent_device_id=new_device_id
  WHERE id=f.id;

  INSERT INTO androiddb_v0.audit_events(org_id,actor_family,actor_id,event_name,target_id,payload)
  VALUES(a.org_id,'admin',a.auth_user_id::text,'agent_restored_from_fallback',new_device_id::text,
    jsonb_build_object(
      'fallback_id',f.id,
      'old_agent_device_id',f.agent_device_id,
      'rental_pc_id',f.rental_pc_id,
      'new_agent_device_id',new_device_id,
      'old_identity_remains_revoked',true
    ));

  RETURN jsonb_build_object(
    'ok',true,'status','paired','fallback_id',f.id,
    'old_agent_device_id',f.agent_device_id,
    'agent_device_id',new_device_id,
    'rental_pc_id',f.rental_pc_id,
    'display_name',f.display_name,
    'gpu_class',f.gpu_class,
    'hourly_rupiah',pc.hourly_rupiah,
    'hourly_coin_units',pc.hourly_coin_units
  );
END;
$function$;

-- Reporting summary for the live DB 042 Coin/Partner model. Legacy Reseller
-- stock/commerce figures are explicitly zero/not tracked, never fabricated.
CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_reporting_summary(
  p_session_token text,p_from timestamptz,p_to timestamptz
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  v_from timestamptz:=coalesce(p_from,date_trunc('month',clock_timestamp()));
  v_to timestamptz:=coalesce(p_to,clock_timestamp());
  coin_sold numeric:=0;
  gross_collected bigint:=0;
  coin_spent numeric:=0;
  coin_expired numeric:=0;
  circulation numeric:=0;
  ready numeric:=0;
  rental_hours numeric:=0;
  member_count bigint:=0;
  pc_count bigint:=0;
  online_pc_count bigint:=0;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF v_to<v_from THEN RAISE EXCEPTION 'REPORT_DATE_RANGE_INVALID'; END IF;

  SELECT coalesce(sum(coin_amount),0),
         coalesce(sum(amount_rupiah) FILTER(WHERE payment_method='qris_static'),0)
  INTO coin_sold,gross_collected
  FROM androiddb_v0.coin_topup_orders
  WHERE status='approved'
    AND approved_at>=v_from AND approved_at<v_to+interval '1 microsecond'
    AND rental_account_id IN (
      SELECT id FROM androiddb_v0.rental_accounts WHERE org_id=a.org_id
    );

  SELECT coalesce(sum(w.balance),0) INTO circulation
  FROM androiddb_v0.coin_wallets w
  JOIN androiddb_v0.rental_accounts r ON r.id=w.rental_account_id
  WHERE r.org_id=a.org_id;

  SELECT coalesce(sum(l.remaining_coins),0) INTO ready
  FROM androiddb_v0.coin_lots l
  JOIN androiddb_v0.coin_wallets w ON w.id=l.wallet_id
  JOIN androiddb_v0.rental_accounts r ON r.id=w.rental_account_id
  WHERE r.org_id=a.org_id AND l.remaining_coins>0
    AND l.expires_at>clock_timestamp();

  SELECT coalesce(sum(le.amount_coins),0) INTO coin_spent
  FROM androiddb_v0.coin_ledger le
  JOIN androiddb_v0.coin_wallets w ON w.id=le.wallet_id
  JOIN androiddb_v0.rental_accounts r ON r.id=w.rental_account_id
  WHERE r.org_id=a.org_id AND le.event_type='session_debit'
    AND le.created_at>=v_from AND le.created_at<v_to+interval '1 microsecond';

  SELECT coalesce(sum(le.amount_coins),0) INTO coin_expired
  FROM androiddb_v0.coin_ledger le
  JOIN androiddb_v0.coin_wallets w ON w.id=le.wallet_id
  JOIN androiddb_v0.rental_accounts r ON r.id=w.rental_account_id
  WHERE r.org_id=a.org_id AND le.event_type='lot_expired'
    AND le.created_at>=v_from AND le.created_at<v_to+interval '1 microsecond';

  SELECT count(*) INTO member_count
  FROM androiddb_v0.rental_accounts
  WHERE org_id=a.org_id AND status<>'deleted';

  SELECT count(*) INTO pc_count
  FROM androiddb_v0.rental_pcs WHERE org_id=a.org_id;

  SELECT count(*) INTO online_pc_count
  FROM androiddb_v0.agent_devices
  WHERE org_id=a.org_id AND revoked_at IS NULL
    AND status='online'
    AND last_heartbeat_at>=clock_timestamp()-interval '60 seconds';

  SELECT coalesce(sum(greatest(0,
    extract(epoch FROM (coalesce(ended_at,clock_timestamp())-connected_at))/3600)),0)
  INTO rental_hours
  FROM androiddb_v0.coin_rental_sessions
  WHERE org_id=a.org_id AND connected_at IS NOT NULL
    AND connected_at>=v_from AND connected_at<v_to+interval '1 microsecond'
    AND status IN ('connected','ended');

  RETURN jsonb_build_object(
    'ok',true,'period_from',v_from,'period_to',v_to,'timezone','Asia/Jakarta',
    'gross_collected_rp',gross_collected,
    'reseller_stock_collected_rp',0,
    'total_cash_collected_rp',gross_collected,
    'coin_sold',coin_sold,
    'coin_in_circulation',circulation,
    'coin_ready_for_rental',ready,
    'coin_spent_for_rental',coin_spent,
    'coin_expired_in_period',coin_expired,
    'rental_hours',round(rental_hours,2),
    'member_count',member_count,'pc_count',pc_count,
    'pc_online_now',online_pc_count,
    'reseller_gross_margin_rp',0,
    'reseller_retail_sales_rp',0,
    'reseller_stock_coin',0,
    'legacy_reseller_reporting_available',false,
    'refunds_tracked',false,
    'note','Snapshot balances are current; Coin sales, debit and expiry are period flows. Legacy Reseller stock commerce and refunds are not enabled in this DB model.'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_reporting_rows(
  p_session_token text,p_sheet text,p_from timestamptz,p_to timestamptz,
  p_limit integer DEFAULT 500,p_offset integer DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  v_from timestamptz:=coalesce(p_from,date_trunc('month',clock_timestamp()));
  v_to timestamptz:=coalesce(p_to,clock_timestamp());
  v_rows jsonb:='[]'::jsonb;
  lim integer:=least(greatest(coalesce(p_limit,500),1),500);
  off integer:=greatest(coalesce(p_offset,0),0);
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF v_to<v_from THEN RAISE EXCEPTION 'REPORT_DATE_RANGE_INVALID'; END IF;

  IF p_sheet='users' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb)
    INTO v_rows
    FROM (
      SELECT r.id,r.code,r.client_label,r.status,r.created_at,
        coalesce(w.balance,0) AS coin_balance,
        coalesce((SELECT sum(l.remaining_coins) FROM androiddb_v0.coin_lots l
          WHERE l.wallet_id=w.id AND l.expires_at>clock_timestamp()),0) AS coin_ready,
        coalesce(pp.referral_code,'') AS reseller_referral_code
      FROM androiddb_v0.rental_accounts r
      LEFT JOIN androiddb_v0.coin_wallets w ON w.rental_account_id=r.id
      LEFT JOIN androiddb_v0.partner_member_attributions ma
        ON ma.rental_account_id=r.id AND ma.owner_org_id=a.org_id
      LEFT JOIN androiddb_v0.partner_profiles pp
        ON pp.partner_org_id=ma.partner_org_id
      WHERE r.org_id=a.org_id AND r.created_at>=v_from
        AND r.created_at<v_to+interval '1 microsecond'
      ORDER BY r.created_at DESC LIMIT lim OFFSET off
    ) x;
  ELSIF p_sheet='pcs' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.display_name),'[]'::jsonb)
    INTO v_rows
    FROM (
      SELECT pc.id,pc.display_name,pc.gpu_class,pc.hourly_rupiah,
        pc.hourly_coin_units,pc.enabled,
        ad.status AS agent_status,ad.last_heartbeat_at,
        CASE WHEN ad.revoked_at IS NOT NULL THEN 'revoked'
          WHEN ad.last_heartbeat_at>=clock_timestamp()-interval '60 seconds' THEN 'online'
          WHEN ad.last_heartbeat_at IS NULL THEN 'unknown' ELSE 'offline' END AS effective_status
      FROM androiddb_v0.rental_pcs pc
      LEFT JOIN LATERAL (
        SELECT d.status,d.revoked_at,d.last_heartbeat_at
        FROM androiddb_v0.agent_devices d
        WHERE d.rental_pc_id=pc.id AND d.org_id=pc.org_id
        ORDER BY (d.revoked_at IS NULL) DESC,d.updated_at DESC
        LIMIT 1
      ) ad ON true
      WHERE pc.org_id=a.org_id
      ORDER BY pc.display_name LIMIT lim OFFSET off
    ) x;
  ELSIF p_sheet='sessions' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.requested_at DESC),'[]'::jsonb)
    INTO v_rows
    FROM (
      SELECT s.id,s.status,s.requested_at,s.connected_at,s.ended_at,s.end_reason,
        r.code AS member_code,pc.display_name AS pc_name,pc.gpu_class,
        round(greatest(0,extract(epoch FROM
          (coalesce(s.ended_at,clock_timestamp())-s.connected_at))/3600),2) AS rental_hours,
        s.debited_coin_units
      FROM androiddb_v0.coin_rental_sessions s
      JOIN androiddb_v0.rental_accounts r ON r.id=s.rental_account_id
      JOIN androiddb_v0.rental_pcs pc ON pc.id=s.rental_pc_id
      WHERE s.org_id=a.org_id AND s.requested_at>=v_from
        AND s.requested_at<v_to+interval '1 microsecond'
      ORDER BY s.requested_at DESC LIMIT lim OFFSET off
    ) x;
  ELSIF p_sheet='sales' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb)
    INTO v_rows
    FROM (
      SELECT o.id,o.created_at,o.approved_at,o.status,o.payment_method,
        o.amount_rupiah,o.coin_amount,o.expiry_days,r.code AS member_code,
        r.client_label,0::bigint AS reseller_gross_margin_rp
      FROM androiddb_v0.coin_topup_orders o
      JOIN androiddb_v0.rental_accounts r ON r.id=o.rental_account_id
      WHERE r.org_id=a.org_id AND o.created_at>=v_from
        AND o.created_at<v_to+interval '1 microsecond'
      ORDER BY o.created_at DESC LIMIT lim OFFSET off
    ) x;
  ELSIF p_sheet='ledger' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC),'[]'::jsonb)
    INTO v_rows
    FROM (
      SELECT le.id,le.created_at,le.event_type,le.amount_coins,
        le.balance_after,le.reference_type,le.reference_id,r.code AS member_code
      FROM androiddb_v0.coin_ledger le
      JOIN androiddb_v0.coin_wallets w ON w.id=le.wallet_id
      JOIN androiddb_v0.rental_accounts r ON r.id=w.rental_account_id
      WHERE r.org_id=a.org_id AND le.created_at>=v_from
        AND le.created_at<v_to+interval '1 microsecond'
      ORDER BY le.created_at DESC LIMIT lim OFFSET off
    ) x;
  ELSIF p_sheet IN ('resellers','reseller_sales','reseller_stock_orders',
                    'reseller_commissions','claims') THEN
    -- Historical sheet names retained by this workbook for compatibility.
    -- DB042 does not enable legacy Reseller commerce; return a truthful empty sheet.
    v_rows:='[]'::jsonb;
  ELSE
    RAISE EXCEPTION 'REPORT_SHEET_NOT_SUPPORTED';
  END IF;

  RETURN jsonb_build_object(
    'ok',true,'sheet',p_sheet,'period_from',v_from,'period_to',v_to,
    'timezone','Asia/Jakarta','limit',lim,'offset',off,
    'rows',v_rows,'row_count',jsonb_array_length(v_rows)
  );
END;
$function$;

CREATE TABLE IF NOT EXISTS androiddb_v0.report_export_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  generated_by uuid NOT NULL,
  report_scope text NOT NULL CHECK (length(report_scope) BETWEEN 1 AND 80),
  period_from timestamptz,
  period_to timestamptz,
  filters jsonb NOT NULL DEFAULT '{}'::jsonb,
  row_counts jsonb NOT NULL DEFAULT '{}'::jsonb,
  file_name text NOT NULL CHECK (length(file_name) BETWEEN 1 AND 180),
  sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS androiddb_v0_report_export_audit_owner_recent_idx
  ON androiddb_v0.report_export_audit(owner_org_id,created_at DESC);
ALTER TABLE androiddb_v0.report_export_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE androiddb_v0.report_export_audit
  FROM PUBLIC,stardesk_v0_runtime,stardesk_v0_login;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_report_export_audit(
  p_session_token text,p_report_scope text,p_from timestamptz,p_to timestamptz,
  p_filters jsonb,p_row_counts jsonb,p_file_name text,p_sha256 text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE a public.admin_accounts%ROWTYPE; report_id uuid;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);
  IF length(trim(coalesce(p_file_name,''))) NOT BETWEEN 1 AND 180
     OR coalesce(p_sha256,'') !~ '^[0-9a-f]{64}$'
     OR coalesce(p_to,p_from)<coalesce(p_from,p_to) THEN
    RAISE EXCEPTION 'REPORT_EXPORT_METADATA_INVALID';
  END IF;
  INSERT INTO androiddb_v0.report_export_audit(
    owner_org_id,generated_by,report_scope,period_from,period_to,
    filters,row_counts,file_name,sha256
  ) VALUES(
    a.org_id,a.auth_user_id,left(p_report_scope,80),p_from,p_to,
    coalesce(p_filters,'{}'::jsonb),coalesce(p_row_counts,'{}'::jsonb),
    p_file_name,p_sha256
  )
  RETURNING id INTO report_id;
  RETURN jsonb_build_object('ok',true,'report_id',report_id,
    'created_at',clock_timestamp());
END;
$function$;

DO $grants$
DECLARE fn record;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='api' AND p.proname IN (
      'androiddb_v0_admin_agent_revoke',
      'androiddb_v0_admin_agent_revocation_list',
      'androiddb_v0_admin_agent_restore',
      'androiddb_v0_admin_reporting_summary',
      'androiddb_v0_admin_reporting_rows',
      'androiddb_v0_admin_report_export_audit'
    )
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',fn.signature);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO stardesk_v0_runtime',fn.signature);
  END LOOP;
END;
$grants$;

DO $postflight$
BEGIN
  IF to_regclass('androiddb_v0.agent_revocation_fallbacks') IS NULL
     OR to_regclass('androiddb_v0.report_export_audit') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_agent_revocation_list(text,integer)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_agent_restore(text,uuid,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_reporting_summary(text,timestamptz,timestamptz)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_report_export_audit(text,text,timestamptz,timestamptz,jsonb,jsonb,text,text)') IS NULL THEN
    RAISE EXCEPTION 'STAR_DESK_043_REQUIRED_RPC_MISSING';
  END IF;
  IF NOT has_function_privilege(
      'stardesk_v0_runtime',
      'api.androiddb_v0_admin_agent_restore(text,uuid,text)','EXECUTE')
     OR NOT has_function_privilege(
      'stardesk_v0_runtime',
      'api.androiddb_v0_admin_reporting_summary(text,timestamptz,timestamptz)','EXECUTE') THEN
    RAISE EXCEPTION 'STAR_DESK_043_RUNTIME_GRANT_MISSING';
  END IF;
  IF (SELECT coin_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)<>1
     OR (SELECT coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)<>10 THEN
    RAISE EXCEPTION 'STAR_DESK_043_NATIVE_COIN_BASELINE_CHANGED';
  END IF;
END;
$postflight$;

UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_043_admin_reporting_agent_fallback',
    source_ref='ADMIN_REPORTING_AGENT_FALLBACK_043'
WHERE singleton
  AND schema_version='androiddb_v0_042_agent_stop_meter_continuity';

COMMIT;
