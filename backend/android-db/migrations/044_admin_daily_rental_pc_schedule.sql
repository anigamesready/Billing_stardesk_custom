-- StarDesk Custom 044: additive Admin rental-day report and PC schedule.
-- Reads the existing Coin session/meter tables; does not create a parallel rental table.
-- Reuses the official FIFO/expiry-aware projected finish helper from migration 040.
BEGIN;

DO $preflight$
DECLARE
  v_schema text;
  v_scale integer;
  v_price integer;
  missing text[];
BEGIN
  SELECT schema_version
    INTO v_schema
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE
  FOR UPDATE;

  SELECT coin_scale,coin_price_rupiah
    INTO v_scale,v_price
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE;

  IF v_schema<>'androiddb_v0_043_admin_reporting_agent_fallback'
     OR v_scale<>1 OR v_price<>10 THEN
    RAISE EXCEPTION
      'STAR_DESK_044_REQUIRES_043_NATIVE_COIN (schema %, scale %, price %)',
      v_schema,v_scale,v_price;
  END IF;

  SELECT array_remove(ARRAY[
    CASE WHEN to_regclass('androiddb_v0.rental_pcs') IS NULL THEN 'androiddb_v0.rental_pcs' END,
    CASE WHEN to_regclass('androiddb_v0.rental_accounts') IS NULL THEN 'androiddb_v0.rental_accounts' END,
    CASE WHEN to_regclass('androiddb_v0.agent_devices') IS NULL THEN 'androiddb_v0.agent_devices' END,
    CASE WHEN to_regclass('androiddb_v0.coin_rental_sessions') IS NULL THEN 'androiddb_v0.coin_rental_sessions' END,
    CASE WHEN to_regclass('androiddb_v0.coin_session_billing_events') IS NULL THEN 'androiddb_v0.coin_session_billing_events' END,
    CASE WHEN to_regprocedure('private.androiddb_v0_require_admin(text)') IS NULL THEN 'private.androiddb_v0_require_admin(text)' END,
    CASE WHEN to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NULL THEN 'private.androiddb_v0_coin_projected_end_at(uuid)' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_admin_reporting_summary(text,timestamptz,timestamptz)') IS NULL THEN 'api.androiddb_v0_admin_reporting_summary(text,timestamptz,timestamptz)' END,
    CASE WHEN to_regprocedure('api.androiddb_v0_admin_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)') IS NULL THEN 'api.androiddb_v0_admin_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)' END
  ],NULL) INTO missing;

  IF coalesce(cardinality(missing),0)>0 THEN
    RAISE EXCEPTION 'STAR_DESK_044_REQUIRED_SCHEMA_OR_RPC_MISSING: %',
      array_to_string(missing,', ');
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='agent_devices'
      AND column_name='stardesk_session_state'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='agent_devices'
      AND column_name='stardesk_session_active'
  ) THEN
    RAISE EXCEPTION 'STAR_DESK_044_AGENT_SESSION_STATE_COLUMNS_MISSING';
  END IF;
END;
$preflight$;

-- Add only reporting indexes. Existing Coin/rental rows and constraints are untouched.
CREATE INDEX IF NOT EXISTS androiddb_v0_coin_sessions_org_requested_idx
  ON androiddb_v0.coin_rental_sessions(org_id,requested_at DESC);

CREATE INDEX IF NOT EXISTS androiddb_v0_coin_session_billing_events_created_idx
  ON androiddb_v0.coin_session_billing_events(created_at,session_id);

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_pc_schedule(
  p_session_token text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  v_now timestamptz:=clock_timestamp();
  v_rows jsonb:='[]'::jsonb;
  v_summary jsonb:='{}'::jsonb;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);

  WITH pc_rows AS (
    SELECT
      pc.id AS pc_id,
      pc.display_name,
      pc.gpu_class,
      pc.hourly_rupiah,
      pc.hourly_coin_units,
      pc.enabled AS pc_enabled,
      ad.id AS agent_device_id,
      ad.computer_name,
      ad.windows_version,
      ad.gpu_name AS agent_gpu_name,
      ad.agent_version,
      ad.status AS agent_status,
      ad.last_heartbeat_at,
      ad.revoked_at,
      coalesce(ad.stardesk_session_active,false) AS stardesk_session_active,
      coalesce(ad.stardesk_session_state,'unknown') AS stardesk_session_state,
      s.id AS session_id,
      s.status AS session_status,
      s.rental_account_id,
      r.code AS member_code,
      r.client_label AS member_name,
      s.requested_at,
      s.request_expires_at,
      s.connected_at,
      s.last_billed_at,
      s.ended_at,
      s.end_reason,
      s.debited_coin_units,
      s.termination_status,
      s.termination_requested_at,
      s.termination_confirmed_at,
      s.stop_command_id,
      projection.estimated_finish_at,
      CASE
        WHEN s.status='connected' AND projection.estimated_finish_at IS NOT NULL
        THEN greatest(0,floor(extract(epoch FROM (projection.estimated_finish_at-v_now))))::bigint
        ELSE NULL
      END AS remaining_seconds,
      CASE
        WHEN s.status='connected' AND s.connected_at IS NOT NULL
        THEN greatest(0,floor(extract(epoch FROM (v_now-s.connected_at))))::bigint
        ELSE 0::bigint
      END AS elapsed_seconds,
      CASE
        WHEN ad.id IS NULL THEN 'UNPAIRED'
        WHEN ad.revoked_at IS NOT NULL OR ad.status='revoked' THEN 'UNPAIRED'
        WHEN ad.status IS DISTINCT FROM 'online'
          OR ad.last_heartbeat_at IS NULL
          OR ad.last_heartbeat_at<v_now-interval '60 seconds' THEN 'OFFLINE'
        WHEN coalesce(ad.stardesk_session_active,false)
          OR coalesce(ad.stardesk_session_state,'unknown')<>'idle' THEN 'CHECK_REQUIRED'
        WHEN pc.enabled IS NOT TRUE THEN 'DISABLED'
        ELSE 'READY'
      END AS idle_pc_state,
      CASE
        WHEN s.status='connected' THEN 'RENTED'
        WHEN s.status='requested' THEN 'CONNECTING'
        WHEN pc.enabled IS NOT TRUE THEN 'DISABLED'
        WHEN ad.id IS NULL OR ad.revoked_at IS NOT NULL OR ad.status='revoked' THEN 'UNPAIRED'
        WHEN ad.status IS DISTINCT FROM 'online'
          OR ad.last_heartbeat_at IS NULL
          OR ad.last_heartbeat_at<v_now-interval '60 seconds' THEN 'OFFLINE'
        WHEN coalesce(ad.stardesk_session_active,false)
          OR coalesce(ad.stardesk_session_state,'unknown')<>'idle' THEN 'CHECK_REQUIRED'
        ELSE 'READY'
      END AS pc_state
    FROM androiddb_v0.rental_pcs pc
    LEFT JOIN LATERAL (
      SELECT d.*
      FROM androiddb_v0.agent_devices d
      WHERE d.rental_pc_id=pc.id AND d.org_id=pc.org_id
      ORDER BY (d.revoked_at IS NULL) DESC,d.updated_at DESC,d.id DESC
      LIMIT 1
    ) ad ON TRUE
    LEFT JOIN LATERAL (
      SELECT cs.*
      FROM androiddb_v0.coin_rental_sessions cs
      WHERE cs.org_id=pc.org_id
        AND cs.rental_pc_id=pc.id
        AND cs.status IN ('requested','connected')
      ORDER BY CASE WHEN cs.status='connected' THEN 0 ELSE 1 END,
               cs.requested_at DESC,cs.id DESC
      LIMIT 1
    ) s ON TRUE
    LEFT JOIN androiddb_v0.rental_accounts r
      ON r.id=s.rental_account_id AND r.org_id=pc.org_id
    LEFT JOIN LATERAL (
      SELECT private.androiddb_v0_coin_projected_end_at(s.id) AS estimated_finish_at
      WHERE s.status='connected'
    ) projection ON TRUE
    WHERE pc.org_id=a.org_id
  )
  SELECT
    coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.display_name,x.pc_id),'[]'::jsonb),
    jsonb_build_object(
      'total_pcs',count(*),
      'ready',count(*) FILTER (WHERE pc_state='READY'),
      'rented',count(*) FILTER (WHERE pc_state='RENTED'),
      'connecting',count(*) FILTER (WHERE pc_state='CONNECTING'),
      'offline',count(*) FILTER (WHERE pc_state='OFFLINE'),
      'unpaired',count(*) FILTER (WHERE pc_state='UNPAIRED'),
      'disabled',count(*) FILTER (WHERE pc_state='DISABLED'),
      'check_required',count(*) FILTER (WHERE pc_state='CHECK_REQUIRED'),
      'running_sessions',count(*) FILTER (WHERE session_status='connected'),
      'pending_sessions',count(*) FILTER (WHERE session_status='requested')
    )
  INTO v_rows,v_summary
  FROM pc_rows x;

  RETURN jsonb_build_object(
    'ok',true,
    'server_time',v_now,
    'timezone','Asia/Jakarta',
    'summary',v_summary,
    'rows',v_rows
  );
END;
$function$;

CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_daily_rental_report(
  p_session_token text,
  p_from date DEFAULT NULL,
  p_to date DEFAULT NULL,
  p_limit integer DEFAULT 500,
  p_offset integer DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'androiddb_v0','public','private','pg_catalog'
AS $function$
DECLARE
  a public.admin_accounts%ROWTYPE;
  v_now timestamptz:=clock_timestamp();
  v_from_date date:=coalesce(p_from,(clock_timestamp() AT TIME ZONE 'Asia/Jakarta')::date);
  v_to_date date:=coalesce(p_to,v_from_date);
  v_from timestamptz;
  v_to timestamptz;
  v_limit integer:=least(greatest(coalesce(p_limit,500),1),1000);
  v_offset integer:=greatest(coalesce(p_offset,0),0);
  v_total bigint:=0;
  v_sessions jsonb:='[]'::jsonb;
  v_daily jsonb:='[]'::jsonb;
  v_hours numeric:=0;
  v_coin numeric:=0;
  v_running bigint:=0;
  v_ended bigint:=0;
BEGIN
  a:=private.androiddb_v0_require_admin(p_session_token);

  IF v_to_date<v_from_date THEN
    RAISE EXCEPTION 'ADMIN_DAILY_RENTAL_DATE_RANGE_INVALID';
  END IF;
  IF v_to_date-v_from_date>365 THEN
    RAISE EXCEPTION 'ADMIN_DAILY_RENTAL_RANGE_MAX_366_DAYS';
  END IF;

  v_from:=v_from_date::timestamp AT TIME ZONE 'Asia/Jakarta';
  v_to:=(v_to_date+1)::timestamp AT TIME ZONE 'Asia/Jakarta';

  -- Session detail uses interval overlap, so an ongoing session started on the
  -- previous date is still visible on the selected report date.
  WITH matched AS (
    SELECT
      s.id,s.status,s.requested_at,s.request_expires_at,
      s.connected_at,s.last_billed_at,s.ended_at,s.end_reason,
      s.rental_account_id,s.rental_pc_id,s.agent_device_id,
      s.hourly_coin_units,s.debited_coin_units,
      s.termination_status,s.termination_requested_at,
      s.termination_confirmed_at,s.stop_command_id,
      r.code AS member_code,r.client_label AS member_name,
      pc.display_name AS pc_name,pc.gpu_class,pc.hourly_rupiah,
      ad.status AS agent_status,
      ad.last_heartbeat_at,
      coalesce(ad.stardesk_session_state,'unknown') AS stardesk_session_state,
      projection.estimated_finish_at
    FROM androiddb_v0.coin_rental_sessions s
    JOIN androiddb_v0.rental_accounts r
      ON r.id=s.rental_account_id AND r.org_id=s.org_id
    JOIN androiddb_v0.rental_pcs pc
      ON pc.id=s.rental_pc_id AND pc.org_id=s.org_id
    LEFT JOIN androiddb_v0.agent_devices ad
      ON ad.id=s.agent_device_id AND ad.org_id=s.org_id
    LEFT JOIN LATERAL (
      SELECT private.androiddb_v0_coin_projected_end_at(s.id) AS estimated_finish_at
      WHERE s.status='connected'
    ) projection ON TRUE
    WHERE s.org_id=a.org_id
      AND coalesce(s.connected_at,s.requested_at)<v_to
      AND coalesce(
        s.ended_at,
        CASE
          WHEN s.status='connected' THEN v_now
          WHEN s.status='requested' THEN s.request_expires_at
          ELSE s.requested_at
        END
      )>=v_from
  )
  SELECT count(*) INTO v_total FROM matched;

  WITH matched AS (
    SELECT
      s.id,s.status,s.requested_at,s.request_expires_at,
      s.connected_at,s.last_billed_at,s.ended_at,s.end_reason,
      s.rental_account_id,s.rental_pc_id,s.agent_device_id,
      s.hourly_coin_units,s.debited_coin_units,
      s.termination_status,s.termination_requested_at,
      s.termination_confirmed_at,s.stop_command_id,
      r.code AS member_code,r.client_label AS member_name,
      pc.display_name AS pc_name,pc.gpu_class,pc.hourly_rupiah,
      ad.status AS agent_status,
      ad.last_heartbeat_at,
      coalesce(ad.stardesk_session_state,'unknown') AS stardesk_session_state,
      projection.estimated_finish_at
    FROM androiddb_v0.coin_rental_sessions s
    JOIN androiddb_v0.rental_accounts r
      ON r.id=s.rental_account_id AND r.org_id=s.org_id
    JOIN androiddb_v0.rental_pcs pc
      ON pc.id=s.rental_pc_id AND pc.org_id=s.org_id
    LEFT JOIN androiddb_v0.agent_devices ad
      ON ad.id=s.agent_device_id AND ad.org_id=s.org_id
    LEFT JOIN LATERAL (
      SELECT private.androiddb_v0_coin_projected_end_at(s.id) AS estimated_finish_at
      WHERE s.status='connected'
    ) projection ON TRUE
    WHERE s.org_id=a.org_id
      AND coalesce(s.connected_at,s.requested_at)<v_to
      AND coalesce(
        s.ended_at,
        CASE
          WHEN s.status='connected' THEN v_now
          WHEN s.status='requested' THEN s.request_expires_at
          ELSE s.requested_at
        END
      )>=v_from
  )
  SELECT
    coalesce(jsonb_agg(x.row_json ORDER BY x.requested_at DESC,x.session_id DESC),'[]'::jsonb),
    coalesce(max(x.total_count),v_total)
  INTO v_sessions,v_total
  FROM (
    SELECT
      s.id AS session_id,
      s.requested_at,
      count(*) OVER() AS total_count,
      jsonb_build_object(
        'session_id',s.id,
        'rental_date',(coalesce(s.connected_at,s.requested_at) AT TIME ZONE 'Asia/Jakarta')::date,
        'status',s.status,
        'member_code',s.member_code,
        'member_name',s.member_name,
        'pc_id',s.rental_pc_id,
        'pc_name',s.pc_name,
        'gpu_class',s.gpu_class,
        'hourly_rupiah',s.hourly_rupiah,
        'hourly_coin_units',s.hourly_coin_units,
        'agent_status',s.agent_status,
        'stardesk_session_state',s.stardesk_session_state,
        'last_heartbeat_at',s.last_heartbeat_at,
        'requested_at',s.requested_at,
        'request_expires_at',s.request_expires_at,
        'connected_at',s.connected_at,
        'last_billed_at',s.last_billed_at,
        'ended_at',s.ended_at,
        'estimated_finish_at',s.estimated_finish_at,
        'remaining_seconds',CASE
          WHEN s.status='connected' AND s.estimated_finish_at IS NOT NULL
          THEN greatest(0,floor(extract(epoch FROM (s.estimated_finish_at-v_now))))::bigint
          ELSE NULL END,
        'elapsed_seconds',CASE
          WHEN s.connected_at IS NOT NULL
          THEN greatest(0,floor(extract(epoch FROM (coalesce(s.ended_at,v_now)-s.connected_at))))::bigint
          ELSE 0 END,
        'rental_hours',CASE
          WHEN s.connected_at IS NOT NULL
          THEN round(greatest(0,extract(epoch FROM (coalesce(s.ended_at,v_now)-s.connected_at))/3600),2)
          ELSE 0 END,
        'period_seconds',CASE
          WHEN s.connected_at IS NOT NULL
          THEN greatest(0,floor(extract(epoch FROM (
            least(coalesce(s.ended_at,v_now),v_to)-greatest(s.connected_at,v_from)
          ))))::bigint
          ELSE 0 END,
        'debited_coin_units',s.debited_coin_units,
        'termination_status',s.termination_status,
        'termination_requested_at',s.termination_requested_at,
        'termination_confirmed_at',s.termination_confirmed_at,
        'end_reason',s.end_reason,
        'stop_command_id',s.stop_command_id,
        'period_billing_events',coalesce(events.event_count,0),
        'period_coin_charged',coalesce(events.coin_charged,0)
      ) AS row_json
    FROM matched s
    LEFT JOIN LATERAL (
      SELECT count(*)::bigint AS event_count,
             coalesce(sum(e.charged_coin_units),0)::numeric AS coin_charged
      FROM androiddb_v0.coin_session_billing_events e
      WHERE e.session_id=s.id
        AND e.created_at>=v_from AND e.created_at<v_to
    ) events ON TRUE
    ORDER BY s.requested_at DESC,s.id DESC
    LIMIT v_limit OFFSET v_offset
  ) x;

  WITH days AS (
    SELECT
      g::date AS report_date,
      g::date::timestamp AT TIME ZONE 'Asia/Jakarta' AS day_start,
      (g::date+1)::timestamp AT TIME ZONE 'Asia/Jakarta' AS day_end
    FROM generate_series(v_from_date::timestamp,v_to_date::timestamp,interval '1 day') g
  ),
  daily_coin AS (
    SELECT
      (e.created_at AT TIME ZONE 'Asia/Jakarta')::date AS report_date,
      coalesce(sum(e.charged_coin_units),0)::numeric AS coin_charged,
      count(*)::bigint AS billing_event_count
    FROM androiddb_v0.coin_session_billing_events e
    JOIN androiddb_v0.coin_rental_sessions s ON s.id=e.session_id
    WHERE s.org_id=a.org_id
      AND e.created_at>=v_from AND e.created_at<v_to
    GROUP BY (e.created_at AT TIME ZONE 'Asia/Jakarta')::date
  ),
  daily_usage AS (
    SELECT
      d.report_date,
      count(s.id) FILTER (
        WHERE (s.connected_at IS NOT NULL
          AND s.connected_at<d.day_end
          AND coalesce(s.ended_at,v_now)>d.day_start)
          OR (s.connected_at IS NULL
          AND s.requested_at>=d.day_start AND s.requested_at<d.day_end)
      )::bigint AS session_count,
      count(s.id) FILTER (
        WHERE s.status='requested'
          AND s.requested_at>=d.day_start AND s.requested_at<d.day_end
      )::bigint AS requested_count,
      count(s.id) FILTER (
        WHERE s.connected_at IS NOT NULL
          AND s.connected_at>=d.day_start AND s.connected_at<d.day_end
      )::bigint AS started_count,
      count(s.id) FILTER (
        WHERE s.ended_at>=d.day_start AND s.ended_at<d.day_end
      )::bigint AS ended_count,
      count(s.id) FILTER (
        WHERE s.status='connected'
          AND s.connected_at IS NOT NULL
          AND s.connected_at<d.day_end
          AND s.ended_at IS NULL
      )::bigint AS running_snapshot_count,
      coalesce(sum(greatest(0,extract(epoch FROM (
        least(coalesce(s.ended_at,v_now),d.day_end)
        -greatest(s.connected_at,d.day_start)
      )))) FILTER (WHERE s.connected_at IS NOT NULL),0)::numeric AS duration_seconds
    FROM days d
    LEFT JOIN androiddb_v0.coin_rental_sessions s
      ON s.org_id=a.org_id
     AND (
       (s.connected_at IS NOT NULL
         AND s.connected_at<d.day_end
         AND coalesce(s.ended_at,v_now)>d.day_start)
       OR (s.connected_at IS NULL
         AND s.requested_at>=d.day_start
         AND s.requested_at<d.day_end)
     )
    GROUP BY d.report_date
  )
  SELECT
    coalesce(jsonb_agg(jsonb_build_object(
      'report_date',u.report_date,
      'session_count',u.session_count,
      'requested_count',u.requested_count,
      'started_count',u.started_count,
      'ended_count',u.ended_count,
      'running_snapshot_count',u.running_snapshot_count,
      'rental_hours',round(u.duration_seconds/3600,2),
      'rental_seconds',floor(u.duration_seconds)::bigint,
      'coin_charged',coalesce(c.coin_charged,0),
      'billing_event_count',coalesce(c.billing_event_count,0)
    ) ORDER BY u.report_date DESC),'[]'::jsonb),
    coalesce(sum(u.duration_seconds),0)/3600,
    coalesce(sum(c.coin_charged),0),
    coalesce(sum(u.running_snapshot_count),0),
    coalesce(sum(u.ended_count),0)
  INTO v_daily,v_hours,v_coin,v_ended
  FROM daily_usage u
  LEFT JOIN daily_coin c ON c.report_date=u.report_date;

  SELECT count(*)::bigint INTO v_running
  FROM androiddb_v0.coin_rental_sessions s
  WHERE s.org_id=a.org_id
    AND s.status='connected'
    AND s.connected_at IS NOT NULL
    AND s.ended_at IS NULL
    AND s.connected_at<v_to
    AND coalesce(s.ended_at,v_now)>v_from;

  RETURN jsonb_build_object(
    'ok',true,
    'period_from',v_from_date,
    'period_to',v_to_date,
    'period_start',v_from,
    'period_end_exclusive',v_to,
    'timezone','Asia/Jakarta',
    'server_time',v_now,
    'summary',jsonb_build_object(
      'session_rows',v_total,
      'running_snapshot_sessions',v_running,
      'ended_sessions_in_period',v_ended,
      'rental_hours_in_period',round(v_hours,2),
      'coin_charged_in_period',v_coin
    ),
    'daily_rows',v_daily,
    'sessions',v_sessions,
    'limit',v_limit,
    'offset',v_offset
  );
END;
$function$;

REVOKE ALL ON FUNCTION api.androiddb_v0_admin_pc_schedule(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION api.androiddb_v0_admin_daily_rental_report(text,date,date,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_pc_schedule(text) TO stardesk_v0_runtime;
GRANT EXECUTE ON FUNCTION api.androiddb_v0_admin_daily_rental_report(text,date,date,integer,integer) TO stardesk_v0_runtime;

DO $postflight$
BEGIN
  IF to_regprocedure('api.androiddb_v0_admin_pc_schedule(text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_daily_rental_report(text,date,date,integer,integer)') IS NULL
     OR NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_pc_schedule(text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_daily_rental_report(text,date,date,integer,integer)','EXECUTE') THEN
    RAISE EXCEPTION 'STAR_DESK_044_ADMIN_REPORT_RPC_GRANT_MISSING';
  END IF;
  IF (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)
       <>'androiddb_v0_043_admin_reporting_agent_fallback' THEN
    RAISE EXCEPTION 'STAR_DESK_044_BASELINE_CHANGED_DURING_MIGRATION';
  END IF;
END;
$postflight$;

UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_044_admin_daily_rental_pc_schedule',
    source_ref='ADMIN_DAILY_RENTAL_PC_SCHEDULE_044'
WHERE singleton IS TRUE
  AND schema_version='androiddb_v0_043_admin_reporting_agent_fallback'
  AND runtime_role='stardesk_v0_runtime'
  AND api_login_role='stardesk_v0_login';

DO $marker_check$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM private.stardesk_custom_install_meta
    WHERE singleton IS TRUE
      AND schema_version='androiddb_v0_044_admin_daily_rental_pc_schedule'
      AND runtime_role='stardesk_v0_runtime'
      AND api_login_role='stardesk_v0_login'
  ) THEN
    RAISE EXCEPTION 'STAR_DESK_044_SCHEMA_MARKER_UPDATE_FAILED';
  END IF;
END;
$marker_check$;

COMMIT;
