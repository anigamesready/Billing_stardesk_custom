import http from "node:http";
import crypto from "node:crypto";
import { Pool } from "pg";
import { createFixedWindowRateLimiter } from "./agent-event-rate-limit.mjs";

const HOST = process.env.ANI_BIND || "127.0.0.1";
const PORT = Number(process.env.PORT || 8787);
const DATABASE_URL = process.env.DATABASE_URL || "";
const PEPPER = process.env.ANI_API_PEPPER || "";
const BLYNK_AUTH_TOKEN = process.env.BLYNK_AUTH_TOKEN || "";
const BLYNK_POWER_PIN = String(process.env.BLYNK_POWER_PIN || "V0").trim().toUpperCase();
const BOOTSTRAP_TOKEN = process.env.ANI_ADMIN_BOOTSTRAP_TOKEN || "";
const STARDESK_PAIRING_KEY = process.env.ANI_STARDESK_PAIRING_KEY || "";
const ALLOWED_ORIGINS = (process.env.ANI_ALLOWED_ORIGINS || "").split(",").map(x => x.trim()).filter(Boolean);
const MAX_BODY = 2 * 1024 * 1024;

if (!DATABASE_URL) throw new Error("DATABASE_URL_REQUIRED");
if (PEPPER.length < 32) throw new Error("ANI_API_PEPPER_MUST_BE_AT_LEAST_32_CHARACTERS");
const isLoopback = ["127.0.0.1", "::1", "localhost"].includes(HOST);
if (!isLoopback && ALLOWED_ORIGINS.length === 0) {
  throw new Error("LAN_BIND_REQUIRES_EXPLICIT_ANI_ALLOWED_ORIGINS");
}

const pool = new Pool({
  connectionString: DATABASE_URL,
  max: 5,
  idleTimeoutMillis: 30000,
  connectionTimeoutMillis: 5000,
  statement_timeout: 15000,
  application_name: "ani-games-ready-local-api"
});

const sha256 = value => crypto.createHash("sha256").update(String(value)).digest("hex");
const bucketHash = (...parts) => sha256(PEPPER + "|" + parts.join("|"));
const consumeAgentSessionEventRate = createFixedWindowRateLimiter({
  limit: 20,
  windowMs: 60_000,
  maxBuckets: 4096
});
const consumeAgentStarDeskCaptureRate = createFixedWindowRateLimiter({
  limit: 6,
  windowMs: 60_000,
  maxBuckets: 4096
});
const consumeAgentEnrollRate = createFixedWindowRateLimiter({
  limit: 10,
  windowMs: 60_000,
  maxBuckets: 4096
});
const consumeWolRelayEnrollRate = createFixedWindowRateLimiter({
  limit: 5,
  windowMs: 60_000,
  maxBuckets: 4096
});
const consumeWolPairCodeRate = createFixedWindowRateLimiter({
  limit: 4,
  windowMs: 60_000,
  maxBuckets: 4096
});
const consumePartnerPublicRegistrationRate = createFixedWindowRateLimiter({
  limit: 8,
  windowMs: 60_000,
  maxBuckets: 4096
});
const consumePartnerPublicRegistrationGlobalRate = createFixedWindowRateLimiter({
  limit: 40,
  windowMs: 60_000,
  maxBuckets: 4096
});
const bearer = req => {
  const value = String(req.headers.authorization || "");
  const m = value.match(/^Bearer\s+(.+)$/i);
  return m ? m[1].trim() : "";
};
const nowIso = () => new Date().toISOString();

async function query(sql, params = []) {
  return pool.query(sql, params);
}
async function scalar(sql, params = []) {
  const r = await query(sql, params);
  return r.rows[0]?.result ?? null;
}
async function callRateLimit(key) {
  const result = await scalar("SELECT api.admin_login_rate_limit_consume($1::text) AS result", [key]);
  if (result?.allowed !== true) {
    const error = new Error("LOGIN_RATE_LIMITED");
    error.status = 429;
    error.retryAfter = Math.max(1, Math.min(900, Number(result?.retry_after_seconds) || 60));
    throw error;
  }
}
async function clearRateLimit(keys) {
  if (!keys.length) return;
  await scalar("SELECT api.admin_login_rate_limit_clear($1::text[]) AS result", [keys]);
}
function clientIp(req) {
  // Deliberately do not trust X-Forwarded-For; a future reverse proxy must be configured explicitly.
  return String(req.socket.remoteAddress || "unknown").replace(/^::ffff:/, "").slice(0, 128);
}

function send(res, status, data, headers = {}) {
  const body = status === 204 || data === undefined ? "" : JSON.stringify(data);
  res.writeHead(status, {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
    ...headers
  });
  res.end(body);
}
function cors(req, res) {
  const origin = req.headers.origin;
  if (!origin) return true;
  const allow = isLoopback ? (ALLOWED_ORIGINS.length ? ALLOWED_ORIGINS : ["*"]) : ALLOWED_ORIGINS;
  if (allow.includes("*")) {
    res.setHeader("access-control-allow-origin", "*");
  } else if (allow.includes(origin)) {
    res.setHeader("access-control-allow-origin", origin);
    res.setHeader("vary", "Origin");
  } else {
    return false;
  }
  res.setHeader("access-control-allow-methods", "GET,POST,OPTIONS");
  res.setHeader("access-control-allow-headers", "authorization,apikey,content-type,x-client-info,x-ani-bootstrap-token");
  res.setHeader("access-control-max-age", "600");
  return true;
}
async function readJson(req) {
  let size = 0;
  const chunks = [];
  for await (const chunk of req) {
    size += chunk.length;
    if (size > MAX_BODY) {
      const e = new Error("REQUEST_BODY_TOO_LARGE");
      e.status = 413;
      throw e;
    }
    chunks.push(chunk);
  }
  if (!size) return {};
  try {
    const value = JSON.parse(Buffer.concat(chunks).toString("utf8"));
    if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("JSON_OBJECT_REQUIRED");
    return value;
  } catch {
    const e = new Error("INVALID_JSON_BODY");
    e.status = 400;
    throw e;
  }
}
const val = (body, key, fallback = null) => Object.hasOwn(body, key) ? body[key] : fallback;
const str = (value, max = 512) => String(value ?? "").trim().slice(0, max);
const int = (value, min = 0, max = Number.MAX_SAFE_INTEGER) => Math.max(min, Math.min(max, Math.trunc(Number(value) || 0)));

function httpStatus(error) {
  if (error.status) return error.status;
  const m = String(error.message || "");
  if (/INVALID_WOL_RELAY_TOKEN|WOL_RELAY_AUTH_REQUIRED|ANDROIDDB_V0_CLIENT_AUTH_REQUIRED|ANDROIDDB_V0_CLIENT_SESSION_EXPIRED|ANDROIDDB_V0_REFRESH_EXPIRED|ANDROIDDB_V0_HOST_REVOKED|ANDROIDDB_V0_INVALID_CREDENTIALS|REMOTE_PLAY_AUTH_REQUIRED|REMOTE_PLAY_SESSION_EXPIRED|REMOTE_PLAY_REFRESH_EXPIRED|REMOTE_PLAY_HOST_AUTH_REQUIRED|REMOTE_PLAY_HOST_REVOKED|REMOTE_PLAY_INVALID_CREDENTIALS|REMOTE_PLAY_ENROLLMENT_INVALID|INVALID_DEVICE_TOKEN|INVALID_ENROLLMENT|ADMIN_NOT_AUTHENTICATED|ADMIN_SESSION_EXPIRED|ADMIN_REFRESH_EXPIRED|ADMIN_ACCOUNT_DISABLED|INVALID_CREDENTIALS|BILLING_NOT_AUTHENTICATED|BILLING_SESSION_EXPIRED|BILLING_ACCOUNT_DISABLED/.test(m)) return 401;
  if (/ANDROIDDB_V0_ACCOUNT_DISABLED|ANDROIDDB_V0_HOST_PERMISSION_REQUIRED|ANDROIDDB_V0_RENTAL_NOT_ACTIVE|REMOTE_PLAY_DISABLED|REMOTE_PLAY_ACCOUNT_DISABLED|REMOTE_PLAY_HOST_DISABLED|REMOTE_PLAY_HOST_PERMISSION_REQUIRED|REMOTE_PLAY_RENTAL_PERMISSION_REQUIRED|OWNER_ONLY|ORG_ACCESS_DENIED|ADMIN_ORG_ACCESS_DENIED|DEVICE_ACCESS_DENIED|DEVICE_DISABLED|RESELLER_FEATURE_NOT_AVAILABLE|COMMAND_NOT_ALLOWED|FREE_TEST_DISABLED|ADMIN_BOOTSTRAP_DENIED/.test(m)) return 403;
  if (/WOL_RELAY_NOT_FOUND|WOL_COMMAND_NOT_FOUND|ANDROIDDB_V0_RENTAL_NOT_FOUND|ANDROIDDB_V0_ORDER_NOT_FOUND|DEVICE_NOT_FOUND|REMOTE_PLAY_SESSION_NOT_FOUND|NOT_FOUND|RENTAL_NOT_FOUND|COMMAND_NOT_FOUND|RECOVERY_DEVICE_NOT_FOUND/.test(m)) return 404;
  if (/REMOTE_PLAY_SESSION_ACTIVE|REMOTE_PLAY_BILLING_SESSION_ACTIVE|REMOTE_PLAY_HOST_BUSY|REMOTE_PLAY_COOLDOWN_ACTIVE|REMOTE_PLAY_HOST_OFFLINE_OR_MEDIA_UNAVAILABLE|RENTAL_ACTIVE_ON_REMOTE_PLAY|ACTIVE_TIMER_LOCKED|ACTIVE_OFFLINE_LEASE|OFFLINE_LEASE_HELD|CODE_ALREADY_EXISTS|RENTAL_ACTIVE_ON_OTHER_PC|RENTAL_OFFLINE_LEASE_HELD_BY_OTHER_PC|PC_OFFLINE_COMMAND_BLOCKED|SHUTDOWN_TIMER_DISABLED|ADMIN_BOOTSTRAP_ALREADY_CONFIGURED|ANDROIDDB_V0_COIN_PC_UNAVAILABLE|ANDROIDDB_V0_COIN_AGENT_OFFLINE|ANDROIDDB_V0_COIN_BALANCE_EMPTY|ANDROIDDB_V0_STARDESK_INVITE_NOT_READY|ANDROIDDB_V0_STARDESK_ALREADY_ACTIVE|ANDROIDDB_V0_COIN_SESSION_NO_LONGER_REQUESTABLE|ANDROIDDB_V0_AGENT_MONITOR_OFFLINE|WOL_RELAY_ENROLLMENT_INVALID|WOL_RELAY_PAIR_CODE_INVALID|WOL_RELAY_PAIR_CODE_INVALID_OR_EXPIRED|WOL_RELAY_NOT_AVAILABLE|WOL_RELAY_PAIR_CODE_EXPIRED|WOL_PC_RELAY_NOT_PAIRED|WOL_PC_NETWORK_NOT_REPORTED|WOL_PC_ASSIGNED_RELAY_OFFLINE|WOL_COMMAND_ALREADY_PENDING|ANDROIDDB_V0_WOL_NETWORK_INVALID|ANDROIDDB_V0_AGENT_PC_NOT_AVAILABLE/.test(m)) return 409;
  if (/RATE_LIMITED/.test(m)) return 429;
  if (/ECONNREFUSED|ETIMEDOUT|57P01|08006|08001/.test(m)) return 503;
  return 400;
}
function publicError(error) {
  const m = String(error.message || "REQUEST_FAILED");
  if (/^[A-Z0-9_:-]{3,80}$/.test(m)) return m;
  if (error.code === "23505") return "DUPLICATE_VALUE";
  if (error.code === "23503") return "RELATED_RECORD_NOT_FOUND";
  if (error.code === "23514") return "VALIDATION_FAILED";
  return "REQUEST_FAILED";
}

async function adminSessionResponse(data) {
  const expiresAt = Math.floor(new Date(data.expires_at).getTime() / 1000);
  const user = {
    id: data.auth_user_id,
    email: data.email || null,
    app_metadata: { role: data.role },
    user_metadata: { username: data.username }
  };
  return {
    access_token: data.token,
    token_type: "bearer",
    expires_in: Math.max(0, expiresAt - Math.floor(Date.now() / 1000)),
    expires_at: expiresAt,
    refresh_token: data.refresh_token,
    user
  };
}
async function adminLogin(username, password, req) {
  const ip = clientIp(req);
  const key = bucketHash("admin-login", ip, str(username, 120).toLowerCase());
  const lookupKey = bucketHash("admin-login-lookup", ip, str(username, 120).toLowerCase());
  await callRateLimit(key, 5);
  const data = await scalar("SELECT api.admin_login($1::text,$2::text) AS result", [str(username, 120), String(password || "")]);
  await clearRateLimit([key, lookupKey]);
  const user = await scalar("SELECT api.admin_get_user($1::text) AS result", [data.token]);
  return adminSessionResponse({ ...data, email: user?.email });
}
async function billingLogin(username, password, req) {
  const key = bucketHash("billing-login", clientIp(req), str(username, 120).toLowerCase());
  await callRateLimit(key, 5);
  const data = await scalar("SELECT api.billing_login($1::text,$2::text) AS result", [str(username, 120), String(password || "")]);
  await clearRateLimit([key]);
  return data;
}

const RPC = {
  admin_context: { auth: "admin", sql: "SELECT api.admin_context($1::text) AS result", args: [] },
  admin_context_v2: { auth: "admin", sql: "SELECT api.admin_context_v2($1::text) AS result", args: [] },
  admin_rental_accounts_global: { auth: "admin", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.code),'[]'::jsonb) AS result FROM api.admin_rental_accounts_global($1::text,$2::uuid) x", args: ["p_org_id"] },
  admin_create_rental_global: { auth: "admin", sql: "SELECT api.admin_create_rental_global($1::text,$2::uuid,$3::text,$4::text,$5::bigint,$6::text,$7::timestamptz) AS result", args: ["p_org_id","p_code","p_category","p_minutes","p_client_label","p_expiry_at"] },
  admin_update_rental_global: { auth: "admin", sql: "SELECT api.admin_update_rental_global($1::text,$2::uuid,$3::uuid,$4::text,$5::text,$6::bigint,$7::text,$8::timestamptz,$9::text) AS result", args: ["p_org_id","p_rental_id","p_code","p_category","p_minutes","p_client_label","p_expiry_at","p_status"] },
  admin_disable_rental_global: { auth: "admin", sql: "SELECT api.admin_disable_rental_global($1::text,$2::uuid,$3::uuid) AS result", args: ["p_org_id","p_rental_id"] },
  admin_delete_rental_global: { auth: "admin", sql: "SELECT api.admin_delete_rental_global($1::text,$2::uuid,$3::uuid) AS result", args: ["p_org_id","p_rental_id"] },
  admin_recent_alerts: { auth: "admin", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.created_at),'[]'::jsonb) AS result FROM api.admin_recent_alerts($1::text,$2::uuid,$3::timestamptz) x", args: ["p_org_id","p_since"] },
  admin_selected_sessions: { auth: "admin", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.started_at DESC),'[]'::jsonb) AS result FROM api.admin_selected_sessions($1::text,$2::uuid,$3::uuid) x", args: ["p_org_id","p_device_id"] },
  admin_command: { auth: "admin", sql: "SELECT api.admin_command($1::text,$2::uuid,$3::uuid,$4::text,$5::jsonb) AS result", args: ["p_org_id","p_device_id","p_command","p_payload"] },
  create_device_recovery_enrollment: { auth: "admin", sql: "SELECT api.create_device_recovery_enrollment($1::text,$2::uuid,$3::bigint) AS result", args: ["p_device_id","p_minutes"] },
  report_rental_period_breakdown: { auth: "admin", sql: "SELECT api.report_rental_period_breakdown($1::text,$2::uuid,$3::timestamptz,$4::timestamptz) AS result", args: ["p_org_id","p_from","p_to"] },
  admin_change_password: { auth: "admin", sql: "SELECT api.admin_change_password($1::text,$2::text,$3::text) AS result", args: ["p_current_password","p_new_password"] },

  create_enrollment: { auth: "admin", sql: "SELECT api.create_enrollment($1::text,$2::uuid,$3::text,$4::bigint) AS result", args: ["p_org_id","p_label","p_minutes"] },
  create_reseller: { auth: "admin", sql: "SELECT api.create_reseller($1::text,$2::text,$3::text) AS result", args: ["p_name","p_slug"] },
  dashboard_billing_user: { auth: "admin", sql: "SELECT api.dashboard_billing_user($1::text,$2::text,$3::text,$4::text,$5::text,$6::text,$7::uuid,$8::text,$9::uuid) AS result", args: ["p_action","p_username","p_password","p_status","p_role","p_org_id","p_display_name","p_user_id"] },
  dashboard_billing_users: { auth: "admin", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.username),'[]'::jsonb) AS result FROM api.dashboard_billing_users($1::text) x", args: [] },
  report_detailed_usage_page: { auth: "admin", sql: "SELECT api.report_detailed_usage_page($1::text,$2::uuid,$3::timestamptz,$4::timestamptz,$5::integer,$6::timestamptz,$7::uuid) AS result", args: ["p_org_id","p_from","p_to","p_limit","p_before_started_at","p_before_session_id"] },
  report_monthly_rental_summary: { auth: "admin", sql: "SELECT api.report_monthly_rental_summary($1::text,$2::uuid,$3::timestamptz,$4::timestamptz) AS result", args: ["p_org_id","p_from","p_to"] },
  report_summary_compact: { auth: "admin", sql: "SELECT api.report_summary_compact($1::text,$2::uuid,$3::timestamptz,$4::timestamptz) AS result", args: ["p_org_id","p_from","p_to"] },
  save_theme: { auth: "admin", sql: "SELECT api.save_theme($1::text,$2::uuid,$3::text,$4::text,$5::text,$6::text,$7::text,$8::text,$9::text,$10::text,$11::text) AS result", args: ["p_org_id","p_name","p_brand_title","p_brand_subtitle","p_primary_color","p_secondary_color","p_card_color","p_media_url","p_wallpaper_url","p_logo_url"] },
  admin_command_status: { auth: "admin", sql: "SELECT api.admin_command_status($1::text,$2::uuid,$3::uuid) AS result", args: ["p_org_id","p_command_id"] },
  admin_active_sessions: { auth: "admin", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.started_at DESC),'[]'::jsonb) AS result FROM api.admin_active_sessions($1::text,$2::uuid) x", args: ["p_org_id"] },
  admin_activity: { auth: "admin", sql: "SELECT api.admin_activity($1::text,$2::uuid,$3::timestamptz,$4::timestamptz,$5::integer) AS result", args: ["p_org_id","p_from","p_to","p_limit"] },
  admin_device_state: { auth: "admin", sql: "SELECT api.admin_device_state($1::text,$2::uuid,$3::uuid) AS result", args: ["p_org_id","p_device_id"] },
  admin_devices: { auth: "admin", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.device_name,x.client_id),'[]'::jsonb) AS result FROM api.admin_devices($1::text,$2::uuid) x", args: ["p_org_id"] },
  admin_disconnect_device: { auth: "admin", sql: "SELECT api.admin_disconnect_device($1::text,$2::uuid,$3::uuid) AS result", args: ["p_org_id","p_device_id"] },
  admin_get_free_test_policy: { auth: "admin", sql: "SELECT api.admin_get_free_test_policy($1::text) AS result", args: [] },
  admin_get_billing_stop_pause_policy: { auth: "admin", sql: "SELECT api.admin_get_billing_stop_pause_policy($1::text) AS result", args: [] },
  admin_rename_device: { auth: "admin", sql: "SELECT api.admin_rename_device($1::text,$2::uuid,$3::uuid,$4::text) AS result", args: ["p_org_id","p_device_id","p_device_name"] },
  admin_rental_accounts: { auth: "admin", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.code),'[]'::jsonb) AS result FROM api.admin_rental_accounts($1::text,$2::uuid,$3::uuid) x", args: ["p_org_id","p_device_id"] },
  admin_set_free_test_policy: { auth: "admin", sql: "SELECT api.admin_set_free_test_policy($1::text,$2::boolean) AS result", args: ["p_enabled"] },
  admin_set_billing_stop_pause_policy: { auth: "admin", sql: "SELECT api.admin_set_billing_stop_pause_policy($1::text,$2::boolean) AS result", args: ["p_enabled"] },
  admin_start_trial: { auth: "admin", sql: "SELECT api.admin_start_trial($1::text,$2::uuid,$3::uuid) AS result", args: ["p_org_id","p_device_id"] },

  admin_remote_play_set_host_permission: { auth: "admin", sql: "SELECT api.admin_remote_play_set_host_permission($1::text,$2::uuid,$3::boolean) AS result", args: ["p_device_id","p_enabled"] },
  admin_remote_play_set_rental_permission: { auth: "admin", sql: "SELECT api.admin_remote_play_set_rental_permission($1::text,$2::uuid,$3::boolean) AS result", args: ["p_rental_account_id","p_enabled"] },
  admin_remote_play_issue_client_credential: { auth: "admin", sql: "SELECT api.admin_remote_play_issue_client_credential($1::text,$2::uuid) AS result", args: ["p_rental_account_id"] },
  admin_remote_play_issue_host_enrollment: { auth: "admin", sql: "SELECT api.admin_remote_play_issue_host_enrollment($1::text,$2::uuid,$3::integer) AS result", args: ["p_device_id","p_valid_minutes"] },
  admin_remote_play_sessions: { auth: "admin", sql: "SELECT api.admin_remote_play_sessions($1::text,$2::integer) AS result", args: ["p_limit"] },
  admin_remote_play_dashboard: { auth: "admin", sql: "SELECT api.admin_remote_play_dashboard($1::text,$2::integer) AS result", args: ["p_limit"] },
  wol_relay_create_enrollment: { auth: "admin", sql: "SELECT api.wol_relay_create_enrollment($1::text) AS result", args: [] },
  wol_relay_status: { auth: "admin", sql: "SELECT api.wol_relay_status($1::text) AS result", args: [] },
  wol_relay_enqueue: { auth: "admin", sql: "SELECT api.wol_relay_enqueue($1::text,$2::uuid) AS result", args: ["p_target_device_id"] },
  wol_relay_command_status: { auth: "admin", sql: "SELECT api.wol_relay_command_status($1::text,$2::uuid) AS result", args: ["p_command_id"] },
  wol_relay_probe_request: { auth: "admin", sql: "SELECT api.wol_relay_probe_request($1::text) AS result", args: [] },
  wol_relay_probe_status: { auth: "admin", sql: "SELECT api.wol_relay_probe_status($1::text,$2::uuid) AS result", args: ["p_probe_id"] },
  admin_remote_coin_topups: { auth: "admin", sql: "SELECT api.admin_remote_coin_topups($1::text,$2::integer) AS result", args: ["p_limit"] },
  admin_remote_coin_overview: { auth: "admin", sql: "SELECT api.admin_remote_coin_overview($1::text,$2::integer) AS result", args: ["p_limit"] },
  admin_remote_coin_wallet: { auth: "admin", sql: "SELECT api.admin_remote_coin_wallet($1::text,$2::uuid,$3::integer) AS result", args: ["p_rental_account_id","p_history_limit"] },
  admin_remote_coin_approve_topup: { auth: "admin", sql: "SELECT api.admin_remote_coin_approve_topup($1::text,$2::uuid) AS result", args: ["p_order_id"] },
  admin_remote_coin_reject_topup: { auth: "admin", sql: "SELECT api.admin_remote_coin_reject_topup($1::text,$2::uuid,$3::text) AS result", args: ["p_order_id","p_reason"] },
  admin_remote_coin_set_device_rate: { auth: "admin", sql: "SELECT api.admin_remote_coin_set_device_rate($1::text,$2::uuid,$3::text) AS result", args: ["p_device_id","p_gpu_class"] },
  admin_remote_coin_link_stardesk_device: { auth: "admin", sql: "SELECT api.admin_remote_coin_link_stardesk_device($1::text,$2::uuid,$3::text,$4::boolean) AS result", args: ["p_device_id","p_stardesk_device_id","p_enabled"] },

  androiddb_v0_admin_wol_create_enrollment: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_wol_create_enrollment($1::text) AS result", args: [] },
  androiddb_v0_admin_wol_relays: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_wol_relays($1::text) AS result", args: [] },
  androiddb_v0_admin_wol_revoke: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_wol_revoke($1::text,$2::uuid) AS result", args: ["p_relay_id"] },
  androiddb_v0_admin_wol_enqueue: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_wol_enqueue($1::text,$2::uuid) AS result", args: ["p_rental_pc_id"] },
  androiddb_v0_admin_wol_command_status: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_wol_command_status($1::text,$2::uuid) AS result", args: ["p_command_id"] },
  androiddb_v0_agent_pair_wol_relay: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_pair_wol_relay($1::text,$2::text) AS result", args: ["p_pair_code"] },
  androiddb_v0_agent_unpair_wol_relay: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_unpair_wol_relay($1::text) AS result", args: [] },
  androiddb_v0_agent_wol_relay_status: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_wol_relay_status($1::text) AS result", args: [] },
  androiddb_v0_agent_update_wol_network: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_update_wol_network($1::text,$2::text,$3::inet,$4::integer) AS result", args: ["p_mac_address","p_broadcast_address","p_udp_port"] },

  // Admin Android DB v0 — separate Coin-rental domain; never route these to legacy rental APIs.
  androiddb_v0_admin_dashboard: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_dashboard($1::text,$2::integer)) AS result", args: ["p_limit"] },
  androiddb_v0_admin_coin_expiry_policy_get: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_coin_expiry_policy_get($1::text) AS result", args: [] },
  androiddb_v0_admin_coin_expiry_policy_set: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_coin_expiry_policy_set($1::text,$2::integer,$3::integer,$4::integer,$5::integer,$6::integer,$7::integer) AS result", args: ["p_day_5000","p_day_10000","p_day_20000","p_day_30000","p_day_40000","p_day_over_40000"] },
  androiddb_v0_remote_coin_expiry_policy: { auth: "remote_client", sql: "SELECT api.androiddb_v0_remote_coin_expiry_policy($1::text) AS result", args: [] },
  androiddb_v0_admin_create_rental: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_create_rental($1::text,$2::text,$3::text) AS result", args: ["p_code","p_client_label"] },
  androiddb_v0_admin_set_rental_status: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_set_rental_status($1::text,$2::uuid,$3::boolean) AS result", args: ["p_rental_account_id","p_enabled"] },
  androiddb_v0_admin_delete_rental: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_delete_rental($1::text,$2::uuid) AS result", args: ["p_rental_account_id"] },
  androiddb_v0_admin_wallet: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_wallet($1::text,$2::uuid,$3::integer)) AS result", args: ["p_rental_account_id","p_history_limit"] },
  androiddb_v0_admin_approve_topup: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_approve_topup($1::text,$2::uuid)) AS result", args: ["p_order_id"] },
  androiddb_v0_admin_reject_topup: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_reject_topup($1::text,$2::uuid,$3::text) AS result", args: ["p_order_id","p_reason"] },
  androiddb_v0_admin_set_device_rate: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_set_device_rate($1::text,$2::uuid,$3::text)) AS result", args: ["p_device_id","p_gpu_class"] },
  androiddb_v0_admin_set_device_custom_rate: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_set_device_custom_rate($1::text,$2::uuid,$3::text,$4::integer,$5::integer)) AS result", args: ["p_device_id","p_gpu_class","p_hourly_rupiah","p_hourly_coin_units"] },
  androiddb_v0_admin_link_stardesk_device: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_link_stardesk_device($1::text,$2::uuid,$3::text,$4::boolean) AS result", args: ["p_device_id","p_stardesk_device_id","p_enabled"] },
  androiddb_v0_admin_set_host_permission: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_set_host_permission($1::text,$2::uuid,$3::boolean) AS result", args: ["p_device_id","p_enabled"] },
  androiddb_v0_admin_issue_host_enrollment: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_issue_host_enrollment($1::text,$2::uuid,$3::integer) AS result", args: ["p_device_id","p_valid_minutes"] },
  androiddb_v0_admin_agent_pair: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_agent_pair($1::text,$2::text,$3::text,$4::text)) AS result", args: ["p_pair_code","p_display_name","p_gpu_class"] },
  androiddb_v0_admin_agent_pair_manual: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_agent_pair_manual($1::text,$2::text,$3::text,$4::text,$5::integer,$6::integer)) AS result", args: ["p_pair_code","p_display_name","p_gpu_class","p_hourly_rupiah","p_hourly_coin_units"] },
  androiddb_v0_admin_agent_list: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_agent_list($1::text)) AS result", args: [] },
  androiddb_v0_admin_agent_update_pc: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_agent_update_pc($1::text,$2::uuid,$3::text,$4::text)) AS result", args: ["p_agent_device_id","p_display_name","p_gpu_class"] },
  androiddb_v0_admin_agent_update_pc_manual: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_agent_update_pc_manual($1::text,$2::uuid,$3::text,$4::text,$5::integer,$6::integer)) AS result", args: ["p_agent_device_id","p_display_name","p_gpu_class","p_hourly_rupiah","p_hourly_coin_units"] },
  androiddb_v0_admin_agent_set_enabled: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_agent_set_enabled($1::text,$2::uuid,$3::boolean) AS result", args: ["p_agent_device_id","p_enabled"] },
  androiddb_v0_admin_agent_enqueue_command: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_agent_enqueue_command($1::text,$2::uuid,$3::text,$4::jsonb) AS result", args: ["p_agent_device_id","p_command","p_payload"] },
  androiddb_v0_admin_agent_command_status: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_agent_command_status($1::text,$2::uuid) AS result", args: ["p_command_id"] },
  androiddb_v0_admin_agent_revoke: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_agent_revoke($1::text,$2::uuid) AS result", args: ["p_agent_device_id"] },
  androiddb_v0_agent_heartbeat: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_heartbeat($1::text,$2::text,$3::text,$4::text,$5::text) AS result", args: ["p_agent_version","p_computer_name","p_windows_version","p_gpu_name"] },
  androiddb_v0_agent_pulse: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_pulse($1::text,$2::text,$3::text,$4::text,$5::text,$6::boolean,$7::uuid,$8::uuid) AS result", args: ["p_agent_version","p_computer_name","p_windows_version","p_gpu_name","p_monitor_alive","p_monitor_lost_event_id","p_event_id"] },
  androiddb_v0_agent_ack: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_ack($1::text,$2::uuid,$3::text,$4::text) AS result", args: ["p_command_id","p_status","p_result"] },
  androiddb_v0_agent_ui_monitor_heartbeat: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_ui_monitor_heartbeat($1::text) AS result", args: [] },
  androiddb_v0_agent_stardesk_session_tick: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_stardesk_session_tick($1::text,$2::uuid) AS result", args: ["p_event_id"] },
  androiddb_v0_agent_session_context: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_session_context($1::text) AS result", args: [] },
  androiddb_v0_agent_pending_stop: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_pending_stop($1::text) AS result", args: [] },
  androiddb_v0_agent_confirm_stop: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_confirm_stop($1::text,$2::uuid,$3::uuid) AS result", args: ["p_command_id","p_event_id"] },
  androiddb_v0_agent_stardesk_session_event_v2: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_stardesk_session_event_v2($1::text,$2::text,$3::uuid,$4::bigint,$5::uuid) AS result", args: ["p_event_type","p_session_id","p_event_seq","p_event_id"] },
  androiddb_v0_remote_session_status: { auth: "remote_client", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_remote_session_status($1::text)) AS result", args: [] },
  androiddb_v0_remote_cancel_session: { auth: "remote_client", sql: "SELECT api.androiddb_v0_remote_cancel_session($1::text,$2::uuid,$3::text) AS result", args: ["p_session_id","p_reason"] },
  androiddb_v0_remote_host_readiness: { auth: "remote_client", sql: "SELECT api.androiddb_v0_remote_host_readiness($1::text) AS result", args: [] },
  androiddb_v0_host_heartbeat: { auth: "remote_host", sql: "SELECT api.androiddb_v0_host_heartbeat($1::text,$2::boolean,$3::text) AS result", args: ["p_stardesk_ready","p_agent_version"] },
  androiddb_v0_remote_logout: { auth: "remote_client", sql: "SELECT api.androiddb_v0_remote_logout($1::text) AS result", args: [] },
  androiddb_v0_remote_dashboard: { auth: "remote_client", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_remote_dashboard($1::text)) AS result", args: [] },
  androiddb_v0_remote_coin_wallet: { auth: "remote_client", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_remote_coin_wallet($1::text)) AS result", args: [] },
  androiddb_v0_remote_coin_history: { auth: "remote_client", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_remote_coin_history($1::text,$2::integer)) AS result", args: ["p_limit"] },
  androiddb_v0_remote_coin_create_topup: { auth: "remote_client", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_remote_coin_create_topup($1::text,$2::bigint,$3::text)) AS result", args: ["p_amount_rupiah","p_idempotency_key"] },
  androiddb_v0_remote_wol_power_on: { auth: "remote_client", sql: "SELECT api.androiddb_v0_remote_wol_power_on($1::text,$2::uuid,$3::text) AS result", args: ["p_rental_pc_id","p_idempotency_key"] },
  androiddb_v0_remote_wol_power_status: { auth: "remote_client", sql: "SELECT api.androiddb_v0_remote_wol_power_status($1::text,$2::uuid) AS result", args: ["p_request_id"] },
  androiddb_v0_remote_refresh: { sql: "SELECT api.androiddb_v0_remote_refresh($1::text) AS result", args: ["p_refresh_token"] },

  remote_coin_wallet: { auth: "remote_client", sql: "SELECT api.remote_coin_wallet($1::text) AS result", args: [] },
  remote_coin_dashboard: { auth: "remote_client", sql: "SELECT api.remote_coin_dashboard($1::text) AS result", args: [] },
  remote_coin_history: { auth: "remote_client", sql: "SELECT api.remote_coin_history($1::text,$2::integer) AS result", args: ["p_limit"] },
  remote_coin_create_topup: { auth: "remote_client", sql: "SELECT api.remote_coin_create_topup($1::text,$2::bigint,$3::text) AS result", args: ["p_amount_rupiah","p_idempotency_key"] },

  remote_play_refresh: { sql: "SELECT api.remote_play_refresh($1::text) AS result", args: ["p_refresh_token"] },
  remote_play_logout: { auth: "remote_client", sql: "SELECT api.remote_play_logout($1::text) AS result", args: [] },
  remote_play_dashboard: { auth: "remote_client", sql: "SELECT api.remote_play_dashboard($1::text) AS result", args: [] },
  remote_play_request_session: { auth: "remote_client", sql: "SELECT api.remote_play_request_session($1::text,$2::uuid,$3::text) AS result", args: ["p_device_id","p_idempotency_key"] },
  remote_play_session_heartbeat: { auth: "remote_client", sql: "SELECT api.remote_play_session_heartbeat($1::text,$2::uuid) AS result", args: ["p_session_id"] },
  remote_play_session_connected: { auth: "remote_client", sql: "SELECT api.remote_play_session_connected($1::text,$2::uuid) AS result", args: ["p_session_id"] },
  remote_play_end_session: { auth: "remote_client", sql: "SELECT api.remote_play_end_session($1::text,$2::uuid,$3::text) AS result", args: ["p_session_id","p_reason"] },
  remote_play_pairing_prepare: { auth: "remote_client", sql: "SELECT api.remote_play_pairing_prepare($1::text,$2::uuid,$3::text,$4::text,$5::inet) AS result", args: ["p_session_id","p_pin","p_client_name","p_client_address"] },

  remote_play_host_enroll: { sql: "SELECT api.remote_play_host_enroll($1::text,$2::text) AS result", args: ["p_enrollment_code","p_agent_version"] },
  remote_play_host_heartbeat: { auth: "remote_host", sql: "SELECT api.remote_play_host_heartbeat($1::text,$2::boolean,$3::inet,$4::text) AS result", args: ["p_sunshine_ready","p_media_address","p_agent_version"] },
  remote_play_host_next_command: { auth: "remote_host", sql: "SELECT api.remote_play_host_next_command($1::text) AS result", args: [] },
  remote_play_host_ack: { auth: "remote_host", sql: "SELECT api.remote_play_host_ack($1::text,$2::uuid,$3::text,$4::jsonb) AS result", args: ["p_command_id","p_status","p_result"] },
  remote_play_host_pairing_poll: { auth: "remote_host", sql: "SELECT api.remote_play_host_pairing_poll($1::text,$2::uuid) AS result", args: ["p_session_id"] },
  remote_play_host_pairing_complete: { auth: "remote_host", sql: "SELECT api.remote_play_host_pairing_complete($1::text,$2::uuid,$3::uuid,$4::boolean,$5::text,$6::text) AS result", args: ["p_session_id","p_challenge_id","p_success","p_sunshine_pairing_id","p_failure_reason"] },

  // Owner Pro mappings share the existing billing/admin authentication contexts.
  androiddb_v0_owner_context: { auth: "billing", sql: "SELECT api.androiddb_v0_owner_context($1::text) AS result", args: [] },
  androiddb_v0_owner_pc_list: { auth: "billing", sql: "SELECT api.androiddb_v0_owner_pc_list($1::text) AS result", args: [] },
  androiddb_v0_owner_active_sessions: { auth: "billing", sql: "SELECT api.androiddb_v0_owner_active_sessions($1::text) AS result", args: [] },
  androiddb_v0_owner_reports: { auth: "billing", sql: "SELECT api.androiddb_v0_owner_reports($1::text,$2::timestamptz,$3::timestamptz) AS result", args: ["p_from","p_to"] },
  androiddb_v0_owner_history: { auth: "billing", sql: "SELECT api.androiddb_v0_owner_history($1::text,$2::integer) AS result", args: ["p_limit"] },
  androiddb_v0_owner_claim_create: { auth: "billing", sql: "SELECT api.androiddb_v0_owner_claim_create($1::text,$2::bigint,$3::text,$4::text) AS result", args: ["p_amount_rp","p_payout_method","p_payout_destination"] },
  androiddb_v0_admin_owner_directory: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_owner_directory($1::text) AS result", args: [] },
  androiddb_v0_admin_owner_fee_get: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_owner_fee_get($1::text) AS result", args: [] },
  androiddb_v0_admin_owner_fee_set: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_owner_fee_set($1::text,$2::numeric,$3::numeric,$4::numeric,$5::bigint) AS result", args: ["p_total_fee_percent","p_partner_fee_percent","p_admin_fee_percent","p_minimum_claim_rp"] },
  androiddb_v0_admin_owner_assign_pc: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_owner_assign_pc($1::text,$2::uuid,$3::uuid,$4::text) AS result", args: ["p_partner_org_id","p_pc_id","p_note"] },
  androiddb_v0_admin_owner_unassign_pc: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_owner_unassign_pc($1::text,$2::uuid,$3::text) AS result", args: ["p_assignment_id","p_note"] },
  androiddb_v0_admin_owner_claims: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_owner_claims($1::text,$2::integer) AS result", args: ["p_limit"] },
  androiddb_v0_admin_owner_claim_action: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_owner_claim_action($1::text,$2::uuid,$3::text,$4::text,$5::text) AS result", args: ["p_claim_id","p_action","p_note","p_payout_reference"] },

  billing_rental_accounts: { auth: "billing", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.code),'[]'::jsonb) AS result FROM api.billing_rental_accounts($1::text,$2::uuid,$3::uuid) x", args: ["p_org_id","p_device_id"] },
  billing_create_rental: { auth: "billing", sql: "SELECT api.billing_create_rental($1::text,$2::uuid,$3::uuid,$4::text,$5::text,$6::bigint,$7::text,$8::timestamptz) AS result", args: ["p_org_id","p_device_id","p_code","p_category","p_minutes","p_client_label","p_expiry_at"] },
  billing_edit_rental: { auth: "billing", sql: "SELECT api.billing_edit_rental($1::text,$2::uuid,$3::uuid,$4::text,$5::bigint,$6::text,$7::timestamptz) AS result", args: ["p_org_id","p_rental_id","p_category","p_minutes","p_client_label","p_expiry_at"] },
  billing_delete_rental: { auth: "billing", sql: "SELECT api.billing_delete_rental($1::text,$2::uuid,$3::uuid) AS result", args: ["p_org_id","p_rental_id"] },
  billing_start_trial: { auth: "billing", sql: "SELECT api.billing_start_trial($1::text,$2::uuid,$3::uuid) AS result", args: ["p_org_id","p_device_id"] },
  billing_disconnect_device: { auth: "billing", sql: "SELECT api.billing_disconnect_device($1::text,$2::uuid,$3::uuid) AS result", args: ["p_org_id","p_device_id"] },
  billing_devices: { auth: "billing", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.device_name,x.client_id),'[]'::jsonb) AS result FROM api.billing_devices($1::text,$2::uuid) x", args: ["p_org_id"] },
  billing_active_sessions: { auth: "billing", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.started_at DESC),'[]'::jsonb) AS result FROM api.billing_active_sessions($1::text,$2::uuid) x", args: ["p_org_id"] },
  billing_context: { auth: "billing", sql: "SELECT api.billing_context($1::text) AS result", args: [] },
  billing_logout: { auth: "billing", sql: "SELECT api.billing_logout($1::text) AS result", args: [] },
  billing_change_password: { auth: "billing", sql: "SELECT api.billing_change_password($1::text,$2::text,$3::text) AS result", args: ["p_current_password","p_new_password"] },
  billing_reseller_rental_accounts_global: { auth: "billing", sql: "SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.code),'[]'::jsonb) AS result FROM api.billing_reseller_rental_accounts_global($1::text,$2::uuid) x", args: ["p_org_id"] },
  billing_reseller_create_rental_global: { auth: "billing", sql: "SELECT api.billing_reseller_create_rental_global($1::text,$2::uuid,$3::text,$4::text,$5::bigint,$6::text,$7::timestamptz) AS result", args: ["p_org_id","p_code","p_category","p_minutes","p_client_label","p_expiry_at"] },
  billing_reseller_edit_rental_global: { auth: "billing", sql: "SELECT api.billing_reseller_edit_rental_global($1::text,$2::uuid,$3::uuid,$4::text,$5::bigint,$6::text,$7::text,$8::timestamptz) AS result", args: ["p_org_id","p_rental_id","p_category","p_minutes","p_client_label","p_status","p_expiry_at"] },
  billing_reseller_delete_rental_global: { auth: "billing", sql: "SELECT api.billing_reseller_delete_rental_global($1::text,$2::uuid,$3::uuid) AS result", args: ["p_org_id","p_rental_id"] },
  billing_command: { auth: "billing", sql: "SELECT api.billing_command($1::text,$2::uuid,$3::uuid,$4::text,$5::jsonb) AS result", args: ["p_org_id","p_device_id","p_command","p_payload"] },
  billing_command_status: { auth: "billing", sql: "SELECT api.billing_command_status($1::text,$2::uuid) AS result", args: ["p_command_id"] },
  androiddb_v0_admin_reporting_summary: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_reporting_summary($1::text,$2::timestamptz,$3::timestamptz) AS result", args: ["p_from","p_to"] },
  androiddb_v0_admin_reporting_rows: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_reporting_rows($1::text,$2::text,$3::timestamptz,$4::timestamptz,$5::integer,$6::integer) AS result", args: ["p_sheet","p_from","p_to","p_limit","p_offset"] },
  androiddb_v0_admin_report_export_audit: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_report_export_audit($1::text,$2::text,$3::timestamptz,$4::timestamptz,$5::jsonb,$6::jsonb,$7::text,$8::text) AS result", args: ["p_report_scope","p_from","p_to","p_filters","p_row_counts","p_file_name","p_sha256"] },
  androiddb_v0_admin_partner_create: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_create($1::text,$2::text,$3::text) AS result", args: ["p_name","p_slug"] },
  androiddb_v0_admin_partner_account: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_account($1::text,$2::text,$3::text,$4::text,$5::text,$6::uuid,$7::text,$8::uuid) AS result", args: ["p_action","p_username","p_password","p_status","p_partner_org_id","p_display_name","p_user_id"] },
  androiddb_v0_admin_partner_update: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_update($1::text,$2::uuid,$3::text,$4::bigint) AS result", args: ["p_partner_org_id","p_status","p_minimum_claim_rp"] },
  androiddb_v0_admin_partner_set_commission_rate: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_set_commission_rate($1::text,$2::uuid,$3::numeric) AS result", args: ["p_partner_org_id","p_rate_percent"] },
  androiddb_v0_admin_partner_profiles: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_profiles($1::text) AS result", args: [] },
  androiddb_v0_admin_partner_registrations: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_registrations($1::text,$2::text,$3::integer) AS result", args: ["p_status","p_limit"] },
  androiddb_v0_admin_partner_registration_review: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_registration_review($1::text,$2::uuid,$3::text,$4::text) AS result", args: ["p_request_id","p_action","p_note"] },
  androiddb_v0_admin_partner_claims: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_claims($1::text,$2::integer) AS result", args: ["p_limit"] },
  androiddb_v0_admin_partner_claim_action: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_claim_action($1::text,$2::uuid,$3::text,$4::text,$5::text) AS result", args: ["p_claim_id","p_action","p_note","p_payout_reference"] },
  androiddb_v0_admin_partner_reporting_summary: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_reporting_summary($1::text,$2::timestamptz,$3::timestamptz) AS result", args: ["p_from","p_to"] },
  androiddb_v0_admin_partner_reporting_rows: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_partner_reporting_rows($1::text,$2::text,$3::timestamptz,$4::timestamptz,$5::integer,$6::integer) AS result", args: ["p_sheet","p_from","p_to","p_limit","p_offset"] },
  // Partner Android DB RPCs: require a billing/partner session token; SQL enforces PARTNER_ADMIN scope.
  androiddb_v0_partner_register_client: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_register_client($1::text,$2::text,$3::text,$4::text) AS result", args: ["p_client_code","p_client_name","p_phone_number"] },
  // Public signup is resolved from an active referral code inside the SECURITY DEFINER SQL function.
  androiddb_v0_partner_public_register_client: { auth: null, sql: "SELECT api.androiddb_v0_partner_public_register_client($1::text,$2::text,$3::text,$4::text) AS result", args: ["p_referral_code","p_client_code","p_client_name","p_phone_number"] },
  androiddb_v0_partner_registrations: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_registrations($1::text,$2::integer) AS result", args: ["p_limit"] },
  androiddb_v0_partner_members: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_members($1::text,$2::integer) AS result", args: ["p_limit"] },
  androiddb_v0_partner_context: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_context($1::text) AS result", args: [] },
  androiddb_v0_partner_claim_create: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_claim_create($1::text,$2::bigint,$3::text,$4::text) AS result", args: ["p_amount_rp","p_payout_method","p_payout_destination"] },
  androiddb_v0_partner_history: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_history($1::text,$2::integer) AS result", args: ["p_limit"] },
  androiddb_v0_admin_pc_schedule: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_pc_schedule($1::text) AS result", args: [] },
  androiddb_v0_admin_daily_rental_report: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_daily_rental_report($1::text,$2::date,$3::date,$4::integer,$5::integer) AS result", args: ["p_from","p_to","p_limit","p_offset"] },
  androiddb_v0_admin_agent_revocation_list: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_agent_revocation_list($1::text,$2::integer) AS result", args: ["p_limit"] },
  androiddb_v0_admin_agent_restore: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_agent_restore($1::text,$2::uuid,$3::text) AS result", args: ["p_fallback_id","p_pair_code"] },
};

async function rpcRequest(req, res, name, body) {
  if (name === "admin_login_lookup") {
    const login = str(val(body,"p_login"),120);
    const key = bucketHash("admin-login-lookup",clientIp(req),login.toLowerCase());
    await callRateLimit(key);
    const result = await scalar("SELECT COALESCE(jsonb_agg(to_jsonb(x)),'[]'::jsonb) AS result FROM api.admin_login_lookup($1::text) x",[login]);
    return send(res,200,result);
  }
  if (name === "admin_login") {
    const data = await adminLogin(val(body,"p_username",val(body,"username",val(body,"email"))), val(body,"p_password",val(body,"password")), req);
    return send(res, 200, data);
  }
  if (name === "androiddb_v0_remote_login") {
    const rentalCode = str(val(body,"p_rental_code"),40).toUpperCase();
    const key = bucketHash("androiddb-v0-remote-login",clientIp(req),rentalCode);
    await callRateLimit(key);
    const result = await scalar("SELECT api.androiddb_v0_remote_login($1::text,$2::text) AS result",[
      rentalCode,str(val(body,"p_client_install_id"),128)
    ]);
    await clearRateLimit([key]);
    return send(res,200,result);
  }
  if (name === "androiddb_v0_agent_sync_stardesk_pairing") {
    const token = bearer(req);
    if (!token) return send(res,401,{message:"AUTH_REQUIRED"});
    const key = bucketHash("androiddb-v0-stardesk-capture",clientIp(req),token.slice(0,24));
    const rate = consumeAgentStarDeskCaptureRate(key);
    if (!rate.allowed) {
      const retry = Math.max(1,Math.min(60,Number(rate.retryAfterSeconds)||1));
      return send(res,429,{ok:false,error:"AGENT_STARDESK_CAPTURE_RATE_LIMITED",retry_after_seconds:retry},
        {"retry-after":String(retry)});
    }
    const secret = Buffer.from(STARDESK_PAIRING_KEY, "base64");
    if (secret.length !== 32) {
      return send(res,503,{ok:false,error:"STARDESK_PAIRING_ENCRYPTION_NOT_CONFIGURED"});
    }
    const deviceId = str(val(body,"p_stardesk_device_id"),180);
    const verificationCode = str(val(body,"p_verification_code"),128).toUpperCase();
    const rawInviteUrl = str(val(body,"p_invite_url"),2048);
    let inviteUrl;
    try {
      const parsed = new URL(rawInviteUrl);
      const tokenMatch = parsed.pathname.match(/^\/invite\/([A-Za-z0-9_-]{20,256})$/);
      const queryKeys = [...parsed.searchParams.keys()];
      if (parsed.protocol !== "https:" || parsed.hostname !== "app.stardesk.net" ||
          parsed.port || parsed.username || parsed.password || parsed.hash ||
          !tokenMatch || queryKeys.some(x => x !== "lang") ||
          parsed.searchParams.size > 1 ||
          (parsed.searchParams.has("lang") && !/^[A-Za-z]{2}(?:-[A-Za-z]{2})?$/.test(parsed.searchParams.get("lang") || ""))) {
        throw new Error("INVITE_URL_NOT_ALLOWED");
      }
      inviteUrl = parsed.origin + parsed.pathname + parsed.search;
    } catch {
      return send(res,400,{ok:false,error:"STARDESK_INVITE_URL_INVALID"});
    }
    if (!deviceId || !/^[A-Z0-9]{8}$/.test(verificationCode) || !inviteUrl) {
      return send(res,400,{ok:false,error:"STARDESK_CAPTURE_FIELDS_REQUIRED"});
    }
    const encryptSecret = value => {
      const nonce = crypto.randomBytes(12);
      const cipher = crypto.createCipheriv("aes-256-gcm",secret,nonce);
      const encrypted = Buffer.concat([cipher.update(value,"utf8"),cipher.final()]);
      return {
        ciphertext: encrypted.toString("base64"),
        nonce: nonce.toString("base64"),
        tag: cipher.getAuthTag().toString("base64")
      };
    };
    const verification = encryptSecret(verificationCode);
    const invite = encryptSecret(inviteUrl);
    const fingerprint = crypto.createHash("sha256").update([deviceId,verificationCode,inviteUrl].join("\n"),"utf8").digest("hex");
    const result = await scalar(
      "SELECT api.androiddb_v0_agent_sync_stardesk_pairing($1::text,$2::text,$3::text,$4::text,$5::text,$6::text,$7::text,$8::text,$9::text) AS result",
      [token,deviceId,verification.ciphertext,verification.nonce,verification.tag,
        invite.ciphertext,invite.nonce,invite.tag,fingerprint]
    );
    return send(res,200,result);
  }
  if (name === "androiddb_v0_agent_stardesk_session_event") {
    const token = bearer(req);
    if (!token) return send(res,401,{message:"AUTH_REQUIRED"});
    const eventType = str(val(body,"p_event_type"),16).toLowerCase();
    const eventId = str(val(body,"p_event_id"),36);
    if (!["connected","ended","monitor_lost"].includes(eventType) ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(eventId)) {
      return send(res,400,{ok:false,error:"STARDESK_SESSION_EVENT_INVALID"});
    }
    const key = bucketHash("androiddb-v0-stardesk-session-event",clientIp(req),token.slice(0,24));
    const rate = consumeAgentSessionEventRate(key);
    if (!rate.allowed) {
      const retry = Math.max(1,Math.min(60,Number(rate.retryAfterSeconds)||1));
      return send(res,429,{ok:false,error:"AGENT_SESSION_EVENT_RATE_LIMITED",retry_after_seconds:retry},
        {"retry-after":String(retry)});
    }
    const result = await scalar(
      "SELECT api.androiddb_v0_agent_stardesk_session_event($1::text,$2::text,$3::uuid) AS result",
      [token,eventType,eventId]
    );
    return send(res,200,result);
  }
  if (name === "androiddb_v0_remote_request_session") {
    const token = bearer(req);
    if (!token) return send(res,401,{message:"AUTH_REQUIRED"});
    const pcId = str(val(body,"p_rental_pc_id"),36);
    const idempotency = str(val(body,"p_idempotency_key"),128);
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(pcId) ||
        idempotency.length < 8) {
      return send(res,400,{ok:false,error:"COIN_SESSION_REQUEST_INVALID"});
    }
    const key = bucketHash("androiddb-v0-remote-session-request",clientIp(req),token.slice(0,24));
    await callRateLimit(key);
    const secret = Buffer.from(STARDESK_PAIRING_KEY, "base64");
    if (secret.length !== 32) {
      return send(res,503,{ok:false,error:"STARDESK_PAIRING_ENCRYPTION_NOT_CONFIGURED"});
    }

    const result = await scalar(
      "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_remote_request_session($1::text,$2::uuid,$3::text)) AS result",
      [token,pcId,idempotency]
    );

    const verificationCiphertext = String(result?.verification_ciphertext || "");
    const verificationNonce = String(result?.verification_nonce || "");
    const verificationTag = String(result?.verification_tag || "");
    const inviteCiphertext = String(result?.invite_url_ciphertext || "");
    const inviteNonce = String(result?.invite_url_nonce || "");
    const inviteTag = String(result?.invite_url_tag || "");
    const deviceId = str(result?.stardesk_device_id,180);

    if (!deviceId || !verificationCiphertext || !verificationNonce || !verificationTag ||
        !inviteCiphertext || !inviteNonce || !inviteTag) {
      await clearRateLimit([key]);
      return send(res,409,{ok:false,error:"STARDESK_INVITE_NOT_READY"});
    }

    try {
      const decrypt = (ciphertext,nonce,tag) => {
        const decipher = crypto.createDecipheriv("aes-256-gcm",secret,Buffer.from(nonce,"base64"));
        decipher.setAuthTag(Buffer.from(tag,"base64"));
        return Buffer.concat([
          decipher.update(Buffer.from(ciphertext,"base64")),decipher.final()
        ]).toString("utf8");
      };
      const verificationCode = decrypt(verificationCiphertext,verificationNonce,verificationTag);
      const inviteUrl = decrypt(inviteCiphertext,inviteNonce,inviteTag);
      const parsedInvite = new URL(inviteUrl);
      const tokenMatch = parsedInvite.pathname.match(/^\/invite\/([A-Za-z0-9_-]{20,256})$/);
      const queryKeys = [...parsedInvite.searchParams.keys()];
      const safeInvite = parsedInvite.protocol === "https:" &&
        parsedInvite.hostname === "app.stardesk.net" && !parsedInvite.port &&
        !parsedInvite.username && !parsedInvite.password && !parsedInvite.hash &&
        tokenMatch && queryKeys.every(x => x === "lang") &&
        parsedInvite.searchParams.size <= 1 &&
        (!parsedInvite.searchParams.has("lang") ||
          /^[A-Za-z]{2}(?:-[A-Za-z]{2})?$/.test(parsedInvite.searchParams.get("lang") || ""));
      if (!/^[A-Z0-9]{8}$/.test(verificationCode) || !safeInvite) {
        await clearRateLimit([key]);
        return send(res,502,{ok:false,error:"STARDESK_PAIRING_PAYLOAD_INVALID"});
      }

      const {
        verification_ciphertext,verification_nonce,verification_tag,
        invite_url_ciphertext,invite_url_nonce,invite_url_tag,
        ...safeResult
      } = result;
      await clearRateLimit([key]);
      return send(res,200,{
        ...safeResult,
        stardesk_device_id:deviceId,
        verification_code:verificationCode,
        invite_url:parsedInvite.toString()
      });
    } catch {
      await clearRateLimit([key]);
      return send(res,502,{ok:false,error:"STARDESK_PAIRING_DECRYPT_FAILED"});
    }
  }
  if (name === "androiddb_v0_admin_agent_pair" || name === "androiddb_v0_admin_agent_pair_manual") {
    const token = bearer(req);
    if (!token) return send(res,401,{message:"AUTH_REQUIRED"});
    const key = bucketHash("androiddb-v0-agent-owner-pair",clientIp(req),token.slice(0,24));
    await callRateLimit(key);
    const spec = RPC[name];
    const result = await scalar(spec.sql,[token,...spec.args.map(k => val(body,k))]);
    await clearRateLimit([key]);
    return send(res,200,result);
  }
  if (name === "androiddb_v0_agent_enroll_request") {
    const agentId = str(val(body,"p_agent_device_id"),36);
    const pairHash = str(val(body,"p_pair_code_hash"),64).toLowerCase();
    const key = bucketHash("androiddb-v0-agent-enroll",clientIp(req));
    const rate = consumeAgentEnrollRate(key);
    if (!rate.allowed) {
      const retry = Math.max(1,Math.min(60,Number(rate.retryAfterSeconds)||1));
      return send(res,429,{ok:false,error:"AGENT_ENROLL_RATE_LIMITED",retry_after_seconds:retry},
        {"retry-after":String(retry)});
    }
    const result = await scalar(
      "SELECT api.androiddb_v0_agent_enroll_request($1::uuid,$2::text,$3::text,$4::text,$5::text,$6::text,$7::text) AS result",
      [
        agentId,
        str(val(body,"p_agent_token_hash"),64).toLowerCase(),
        pairHash,
        str(val(body,"p_computer_name"),120),
        str(val(body,"p_windows_version"),160),
        str(val(body,"p_gpu_name"),160),
        str(val(body,"p_agent_version"),80)
      ]
    );
    return send(res,200,result);
  }
  if (name === "androiddb_v0_host_enroll") {
    const enrollmentCode = str(val(body,"p_enrollment_code"),128).toLowerCase();
    const key = bucketHash("androiddb-v0-host-enroll",clientIp(req),enrollmentCode);
    await callRateLimit(key,10);
    const result = await scalar("SELECT api.androiddb_v0_host_enroll($1::text,$2::text) AS result",[
      enrollmentCode,str(val(body,"p_agent_version"),80)
    ]);
    await clearRateLimit([key]);
    return send(res,200,result);
  }
  if (name === "remote_play_login") {
    const rentalCode = str(val(body,"p_rental_code"),120).toUpperCase();
    const key = bucketHash("remote-play-login",clientIp(req),rentalCode);
    await callRateLimit(key);
    const result = await scalar("SELECT api.remote_play_login($1::text,$2::text,$3::text) AS result",[
      str(val(body,"p_rental_code"),120),str(val(body,"p_activation_code"),128),str(val(body,"p_client_install_id"),128)
    ]);
    await clearRateLimit([key]);
    return send(res,200,result);
  }
  if (name === "remote_play_host_enroll") {
    const enrollmentCode = str(val(body,"p_enrollment_code"),128).toLowerCase();
    const key = bucketHash("remote-play-host-enroll",clientIp(req),enrollmentCode);
    await callRateLimit(key,10);
    const result = await scalar("SELECT api.remote_play_host_enroll($1::text,$2::text) AS result",[
      enrollmentCode,str(val(body,"p_agent_version"),80)
    ]);
    await clearRateLimit([key]);
    return send(res,200,result);
  }
  if (name === "billing_login") {
    const data = await billingLogin(val(body,"p_username"), val(body,"p_password"), req);
    return send(res, 200, data);
  }
  if (name === "remote_play_pairing_prepare") {
    const token = bearer(req);
    if (!token) return send(res, 401, { message: "AUTH_REQUIRED" });
    const sessionId = str(val(body,"p_session_id"),80);
    const key = bucketHash("remote-play-pairing",clientIp(req),token.slice(0,24),sessionId);
    await callRateLimit(key,4);
    const spec = RPC[name];
    const result = await scalar(spec.sql,[token,...spec.args.map(k => val(body,k))]);
    await clearRateLimit([key]);
    return send(res,200,result);
  }
  if (name === "androiddb_v0_partner_public_register_client") {
    const referralCode = str(val(body,"p_referral_code"),24).toUpperCase();
    // The API sits behind the Gateway/Relay and cannot prove the original browser IP here.
    // Enforce a per-referral budget plus a process-wide cap instead of trusting forwarded IP headers.
    const referralKey = bucketHash("androiddb-v0-partner-public-register-referral",referralCode);
    const referralRate = consumePartnerPublicRegistrationRate(referralKey);
    if (!referralRate.allowed) {
      const retry = Math.max(1,Math.min(60,Number(referralRate.retryAfterSeconds)||1));
      return send(res,429,{ok:false,error:"PARTNER_PUBLIC_REGISTER_RATE_LIMITED",retry_after_seconds:retry},
        {"retry-after":String(retry)});
    }
    const globalKey = bucketHash("androiddb-v0-partner-public-register-global");
    const globalRate = consumePartnerPublicRegistrationGlobalRate(globalKey);
    if (!globalRate.allowed) {
      const retry = Math.max(1,Math.min(60,Number(globalRate.retryAfterSeconds)||1));
      return send(res,429,{ok:false,error:"PARTNER_PUBLIC_REGISTER_GLOBAL_RATE_LIMITED",retry_after_seconds:retry},
        {"retry-after":String(retry)});
    }
    const spec = RPC[name];
    const result = await scalar(spec.sql,spec.args.map(k => val(body,k)));
    return send(res,200,result);
  }
  const spec = RPC[name];
  if (!spec) return send(res, 404, { message: "RPC_NOT_ALLOWED" });
  const token = bearer(req);
  if (spec.auth && !token) return send(res, 401, { message: "AUTH_REQUIRED" });

  // New Agent session/control RPCs share a fixed-window budget. Polling is
  // expected to be low-frequency; a broken loop must not turn into DB log spam.
  if (spec.auth === "agent" && [
      "androiddb_v0_agent_pulse",
      "androiddb_v0_agent_session_context",
      "androiddb_v0_agent_pending_stop",
      "androiddb_v0_agent_confirm_stop",
      "androiddb_v0_agent_stardesk_session_event_v2"
    ].includes(name)) {
    const key = bucketHash("androiddb-v0-agent-session-control",clientIp(req),token.slice(0,24));
    const rate = consumeAgentSessionEventRate(key);
    if (!rate.allowed) {
      const retry = Math.max(1,Math.min(60,Number(rate.retryAfterSeconds)||1));
      return send(res,429,{ok:false,error:"AGENT_SESSION_CONTROL_RATE_LIMITED",retry_after_seconds:retry},
        {"retry-after":String(retry)});
    }
  }

  const args = spec.auth ? [token, ...spec.args.map(k => val(body,k))] : spec.args.map(k => val(body,k));
  const result = await scalar(spec.sql, args);
  return send(res, 200, result);
}

async function deviceRequest(req, res, path, body) {
  // Accept the Android DB device Bearer token; body.token remains supported for legacy compatibility.
  // body.token remains supported for legacy compatibility. Never log either value.
  const token = bearer(req) || str(body.token, 512);
  if (path === "/device/wol/enroll") {
    const code = str(body.code, 64).toUpperCase();
    const installationId = str(body.installationId, 128);
    if (!/^[A-F0-9]{12}$/.test(code) || installationId.length < 8) {
      return send(res, 400, {ok:false,error:"INVALID_WOL_RELAY_ENROLLMENT"});
    }
    const rateKey = bucketHash("wol-relay-enroll", clientIp(req), code);
    const rate = consumeWolRelayEnrollRate(rateKey);
    if (!rate.allowed) {
      const retry = Math.max(1, Math.min(60, rate.retryAfterSeconds || 1));
      return send(res,429,{ok:false,error:"WOL_RELAY_ENROLL_RATE_LIMITED",retry_after_seconds:retry},{"retry-after":String(retry)});
    }
    const result = await scalar(
      "SELECT api.androiddb_v0_wol_relay_register($1::text,$2::text,$3::text,$4::text,$5::text) AS result",
      [code,str(body.relayName,100),installationId,str(body.appVersion,64),str(body.model,100)]
    );
    return send(res,200,result);
  }
  if (path === "/device/wol/pair-code") {
    if (!token) return send(res,401,{ok:false,error:"WOL_RELAY_AUTH_REQUIRED"});
    const rateKey = bucketHash("wol-relay-pair-code", clientIp(req), token.slice(0,24));
    const rate = consumeWolPairCodeRate(rateKey);
    if (!rate.allowed) {
      const retry = Math.max(1, Math.min(60, rate.retryAfterSeconds || 1));
      return send(res,429,{ok:false,error:"WOL_PAIR_CODE_RATE_LIMITED",retry_after_seconds:retry},{"retry-after":String(retry)});
    }
    return send(res,200,await scalar(
      "SELECT api.androiddb_v0_wol_relay_create_pairing_code($1::text) AS result",[token]
    ));
  }
  if (path === "/device/wol/revoke") {
    if (!token) return send(res,401,{ok:false,error:"WOL_RELAY_AUTH_REQUIRED"});
    return send(res,200,await scalar(
      "SELECT api.androiddb_v0_wol_relay_self_revoke($1::text) AS result",[token]
    ));
  }
  if (path === "/device/wol/heartbeat") {
    if (!token) return send(res,401,{ok:false,error:"WOL_RELAY_AUTH_REQUIRED"});
    return send(res,200,await scalar(
      "SELECT api.androiddb_v0_wol_relay_heartbeat($1::text,$2::jsonb) AS result",
      [token,body.metrics && typeof body.metrics === "object" ? body.metrics : {}]
    ));
  }
  if (path === "/device/wol/poll") {
    if (!token) return send(res,401,{ok:false,error:"WOL_RELAY_AUTH_REQUIRED"});
    return send(res,200,await scalar("SELECT api.androiddb_v0_wol_relay_poll($1::text) AS result",[token]));
  }
  if (path === "/device/wol/ack") {
    if (!token) return send(res,401,{ok:false,error:"WOL_RELAY_AUTH_REQUIRED"});
    const commandId=str(body.commandId,64);
    const status=str(body.status,32);
    const result=body.result && typeof body.result === "object" ? body.result : {};
    return send(res,200,await scalar(
      "SELECT api.androiddb_v0_wol_relay_ack($1::text,$2::uuid,$3::text,$4::jsonb) AS result",
      [token,commandId,status,result]
    ));
  }
  if (path === "/device/wol/probe-ack") {
    if (!token) return send(res,401,{ok:false,error:"WOL_RELAY_AUTH_REQUIRED"});
    const probeId=str(body.probeId,64), nonce=str(body.nonce,64);
    const metrics=body.metrics && typeof body.metrics === "object" ? body.metrics : {};
    return send(res,200,await scalar(
      "SELECT api.wol_relay_probe_ack($1::text,$2::uuid,$3::uuid,$4::jsonb) AS result",
      [token,probeId,nonce,metrics]
    ));
  }
  if (path === "/device/enroll") {
    const code = str(body.code,80).toUpperCase();
    const clientId = str(body.clientId,128);
    const deviceName = str(body.deviceName,120);
    const appVersion = str(body.appVersion,64);
    if (!/^[A-Z0-9-]{4,80}$/.test(code) || !clientId) return send(res,400,{ok:false,error:"INVALID_REQUEST"});
    const keys = [
      { key: bucketHash("device-enroll-client",clientId.toUpperCase()), max: 5, clear: true },
      { key: bucketHash("device-enroll-code",code), max: 5, clear: true }
    ];
    const ip = clientIp(req);
    if (ip && ip !== "unknown") keys.unshift({key:bucketHash("device-enroll-ip",ip),max:60,clear:false});
    for (const item of keys) {
      const limit = await scalar("SELECT api.device_pairing_rate_limit_consume($1::text,$2::integer) AS result",[item.key,item.max]);
      if (limit?.allowed !== true) {
        const retry = Math.max(1,Math.min(900,Number(limit?.retry_after_seconds)||60));
        return send(res,429,{ok:false,error:"PAIRING_RATE_LIMITED",retry_after_seconds:retry},{"retry-after":String(retry)});
      }
    }
    const data = await scalar("SELECT api.redeem_device($1::text,$2::text,$3::text,$4::text) AS result",[code,clientId,deviceName,appVersion]);
    await scalar("SELECT api.device_pairing_rate_limit_clear($1::text[]) AS result",[keys.filter(x=>x.clear).map(x=>x.key)]);
    return send(res,200,{ok:true,...data});
  }
  if (path === "/device/alert") {
    if (!token || !str(body.eventId,128) || !str(body.message,240)) return send(res,400,{ok:false,error:"alert_fields_required"});
    const eventType = str(body.eventType,64);
    if (!["session_expired","session_stopped"].includes(eventType)) return send(res,400,{ok:false,error:"invalid_alert_type"});
    const data = await scalar("SELECT api.device_emit_admin_alert($1::text,$2::text,$3::text,$4::text,$5::jsonb,$6::timestamptz) AS result",
      [token,str(body.eventId,128),eventType,str(body.message,240),body.payload||{},body.occurredAt||nowIso()]);
    return send(res,200,{ok:true,...data});
  }
  if (path === "/device/disconnect") return send(res,200,{ok:true,...await scalar("SELECT api.device_disconnect($1::text) AS result",[token])});
  if (path === "/device/test-policy") return send(res,200,await scalar("SELECT api.device_free_test_policy($1::text) AS result",[token]));
  if (path === "/device/session-control-policy") return send(res,200,await scalar("SELECT api.device_session_control_policy($1::text) AS result",[token]));
  if (path === "/device/rental/lookup") return send(res,200,await scalar("SELECT api.device_rental_lookup($1::text,$2::text) AS result",[token,str(body.code,120)]));
  if (path === "/device/session/start") return send(res,200,await scalar("SELECT api.device_start_rental_session($1::text,$2::text,$3::text) AS result",[token,str(body.code,120),body.sourceEventId?str(body.sourceEventId,128):null]));
  if (path === "/device/session/end") return send(res,200,await scalar("SELECT api.device_end_rental_session($1::text,$2::text,$3::bigint,$4::text) AS result",[token,str(body.code,120),int(body.remainingSeconds),body.sourceEventId?str(body.sourceEventId,128):null]));
  if (path === "/device/rental/release") return send(res,200,await scalar("SELECT api.device_release_rental_lease($1::text,$2::text) AS result",[token,str(body.code,120)]));
  if (path === "/device/sync-cursor") return send(res,200,await scalar("SELECT api.device_sync_cursor($1::text) AS result",[token]));
  if (path === "/device/heartbeat") return send(res,200,{ok:true,...await scalar("SELECT api.device_heartbeat($1::text,$2::text,$3::jsonb) AS result",[token,str(body.appVersion,64),body.metadata||{}])});
  if (path === "/device/watchdog") return send(res,200,{ok:true,...await scalar("SELECT api.device_watchdog_poll($1::text) AS result",[token])});
  if (path === "/device/ack") {
    const commandId = str(body.commandId,64);
    const status = str(body.status||"acknowledged",32);
    const result = body.result && typeof body.result === "object" ? body.result : {};
    const ack = await scalar("SELECT api.device_ack($1::text,$2::uuid,$3::text,$4::jsonb) AS result",[token,commandId,status,result]);
    let trial = null;
    if (["completed","failed","expired"].includes(status)) {
      trial = await scalar("SELECT api.device_finalize_trial($1::text,$2::uuid,$3::text,$4::jsonb) AS result",[token,commandId,status,result]);
    }
    return send(res,200,{ok:true,...ack,...(trial?{trial}:{})});
  }
  if (path === "/device/sync") return send(res,200,{ok:true,...await scalar("SELECT api.device_sync($1::text,$2::jsonb) AS result",[token,Array.isArray(body.events)?body.events:[]])});
  if (path === "/device/pull") return send(res,200,{ok:true,...await scalar("SELECT api.device_pull_sync($1::text,$2::timestamptz) AS result",[token,body.cursor||null])});
  if (path === "/device/rentals") return send(res,200,await scalar("SELECT api.device_rentals_snapshot($1::text) AS result",[token]));
  return send(res,404,{ok:false,error:"not_found",path});
}

async function authRequest(req, res, url, path) {
  if (path === "/auth/v1/token" && req.method === "POST") {
    const body = await readJson(req);
    const grant = url.searchParams.get("grant_type");
    if (grant === "password") {
      const data = await adminLogin(val(body,"email",val(body,"username")),val(body,"password"),req);
      return send(res,200,data);
    }
    if (grant === "refresh_token") {
      const data = await scalar("SELECT api.admin_refresh_session($1::text) AS result",[str(body.refresh_token,512)]);
      const user = await scalar("SELECT api.admin_get_user($1::text) AS result",[data.token]);
      return send(res,200,await adminSessionResponse({...data,email:user?.email}));
    }
    if (grant === "billing_refresh") {
      const data = await scalar("SELECT api.billing_refresh_session($1::text) AS result",[str(body.refresh_token,512)]);
      return send(res,200,data);
    }
    return send(res,400,{message:"GRANT_TYPE_NOT_SUPPORTED"});
  }
  if (path === "/auth/v1/user" && req.method === "GET") {
    const token = bearer(req);
    if (!token) return send(res,401,{message:"AUTH_REQUIRED"});
    const user = await scalar("SELECT api.admin_get_user($1::text) AS result",[token]);
    return send(res,200,user);
  }
  if (path === "/auth/v1/logout" && req.method === "POST") {
    const token = bearer(req);
    if (!token) return send(res,204,null);
    await scalar("SELECT api.admin_logout($1::text) AS result",[token]);
    return send(res,204,null);
  }
  return send(res,404,{message:"AUTH_ROUTE_NOT_FOUND"});
}

function validatedBlynkPin() {
  if (!/^V[0-9]+$/.test(BLYNK_POWER_PIN)) throw new Error("BLYNK_POWER_PIN_INVALID");
  return BLYNK_POWER_PIN;
}
async function blynkFetch(url, timeoutMs = 8000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    return await fetch(url, { signal: controller.signal, cache: "no-store", redirect: "error" });
  } catch (_) {
    const error = new Error("BLYNK_UPSTREAM_UNAVAILABLE");
    error.status = 502;
    throw error;
  } finally { clearTimeout(timer); }
}
async function requireOwnerAdmin(token) {
  if (!token) { const e = new Error("AUTH_REQUIRED"); e.status = 401; throw e; }
  // This owner-only RPC validates the same opaque Android DB Admin session used by the app.
  await scalar("SELECT api.wol_relay_status($1::text) AS result", [token]);
  const context = await scalar("SELECT api.admin_context($1::text) AS result", [token]);
  if (!Array.isArray(context?.orgs) || context.orgs.length === 0) throw new Error("ADMIN_ORG_ACCESS_DENIED");
  return context;
}
async function blynkWrite(value) {
  const url = new URL("https://blynk.cloud/external/api/update");
  url.searchParams.set("token", BLYNK_AUTH_TOKEN);
  url.searchParams.set(validatedBlynkPin(), value);
  const response = await blynkFetch(url, 8000);
  const body = (await response.text()).trim();
  return { ok: response.ok && !/error|invalid token|wrong pin|no datastream|not found/i.test(body), status: response.status, body };
}
async function validateBlynkDevice(token, context, deviceId) {
  if (!deviceId) throw new Error("device_id_required");
  const accessible = [];
  for (const org of context.orgs) {
    const rows = await scalar(
      "SELECT COALESCE(jsonb_agg(to_jsonb(x)), '[]'::jsonb) AS result FROM api.admin_devices($1::text,$2::uuid) x",
      [token, org.id]
    );
    if (Array.isArray(rows)) accessible.push(...rows);
  }
  const visible = accessible.filter(row => !(row?.metadata && Object.hasOwn(row.metadata, "pairingDuplicateArchivedAt")));
  if (!visible.some(row => String(row.id) === String(deviceId))) throw new Error("DEVICE_NOT_ACCESSIBLE");
  const mapped = visible.filter(row => String(row?.metadata?.blynkPowerTarget).toLowerCase() === "true");
  if (mapped.length > 1) throw new Error("BLYNK_DEVICE_MAPPING_CONFLICT");
  if (mapped.length === 1 && String(mapped[0].id) !== String(deviceId)) throw new Error("BLYNK_DEVICE_MAPPING_MISMATCH");
  if (mapped.length === 0 && visible.length !== 1) throw new Error("BLYNK_DEVICE_MAPPING_REQUIRED");
}
async function iotRequest(req, res, path, body = {}) {
  const token = bearer(req);
  const context = await requireOwnerAdmin(token);
  if (!BLYNK_AUTH_TOKEN) return send(res, 503, { ok:false, error:"BLYNK_AUTH_TOKEN_NOT_CONFIGURED" });
  const pin = validatedBlynkPin();
  const statusUrl = new URL("https://blynk.cloud/external/api/isHardwareConnected");
  statusUrl.searchParams.set("token", BLYNK_AUTH_TOKEN);
  const statusResponse = await blynkFetch(statusUrl, 8000);
  const statusBody = (await statusResponse.text()).trim();
  if (!statusResponse.ok || /invalid token|error/i.test(statusBody)) {
    return send(res, 502, { ok:false, error:"BLYNK_STATUS_UNAVAILABLE" });
  }
  const online = statusBody.toLowerCase() === "true";
  if (path === "/iot/status") return send(res, 200, { ok:true, online, pin });
  if (path !== "/iot/power") return send(res, 404, { ok:false, error:"IOT_ROUTE_NOT_FOUND" });
  if (!online) return send(res, 503, { ok:false, error:"BLYNK_DEVICE_OFFLINE" });
  await validateBlynkDevice(token, context, str(body.deviceId, 128));
  const high = await blynkWrite("1");
  if (!high.ok) {
    try { await blynkWrite("0"); } catch (_) {}
    return send(res, 502, { ok:false, error:"BLYNK_COMMAND_FAILED", pin });
  }
  await new Promise(resolve => setTimeout(resolve, 500));
  let low = await blynkWrite("0"), releaseRecovered = false;
  if (!low.ok) {
    try { low = await blynkWrite("0"); releaseRecovered = !!low.ok; }
    catch (_) { low = { ok:false, body:"release retry failed", status:0 }; }
  }
  if (!low.ok) return send(res, 502, { ok:false, error:"BLYNK_RELEASE_FAILED", releaseRecovered:false, pin });
  return send(res, 200, { ok:true, message:"power_pulse_sent", pin, pulse_ms:500, deviceId:str(body.deviceId,128), releaseRecovered });
}

async function handler(req, res) {
  const started = Date.now();
  const url = new URL(req.url || "/", "http://127.0.0.1");
  if (!cors(req,res)) return send(res,403,{error:"ORIGIN_NOT_ALLOWED"});
  if (req.method === "OPTIONS") return send(res,204,null);
  try {
    let path = url.pathname.replace(/\/+$/,"") || "/";
    const prefix = "/functions/v1/ani-games-api";
    if (path === prefix || path.startsWith(prefix + "/")) path = path.slice(prefix.length) || "/";
    if (path === "/health" && req.method === "GET") {
      await query("SELECT 1");
      return send(res,200,{app:"Ani Games Ready Local Server",api:"online",database:"online",apiVersion:"db-android-v1",remote_access_enabled:!isLoopback,bind_host:HOST,relay:"android-db"});
    }
    if (path.startsWith("/auth/v1/")) return await authRequest(req,res,url,path);
    if (path === "/iot/status" && req.method === "GET") return await iotRequest(req,res,path);
    if (path === "/iot/power" && req.method === "POST") return await iotRequest(req,res,path,await readJson(req));
    if (path === "/setup" && req.method === "GET") {
      if (!BOOTSTRAP_TOKEN || !isLoopback || !["127.0.0.1","::1","::ffff:127.0.0.1"].includes(req.socket.remoteAddress)) return send(res,404,{error:"NOT_FOUND"});
      res.writeHead(200,{"content-type":"text/html; charset=utf-8","cache-control":"no-store","x-content-type-options":"nosniff"});
      return res.end(`<!doctype html><html lang="id"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Ani Games Ready — Setup Owner</title><style>body{font:16px system-ui;background:#101827;color:#eef2ff;max-width:520px;margin:40px auto;padding:20px}input,button{box-sizing:border-box;width:100%;padding:13px;margin:8px 0;border-radius:8px;border:1px solid #475569}input{background:#0f172a;color:#fff}button{background:#2563eb;color:#fff;font-weight:700}small{color:#94a3b8}</style><h2>Setup Admin Ani Games Ready</h2><p>Buat akun Owner lokal pertama. Halaman ini hanya tersedia dari Redmi/localhost dan hanya bisa berhasil sekali.</p><form id="f"><label>Username / Email</label><input name="username" required minlength="3" maxlength="120"><label>Password (minimal 12 karakter)</label><input name="password" type="password" required minlength="12" maxlength="200"><label>Nama rental / organisasi</label><input name="org_name" required minlength="2" maxlength="120"><button>Buat Admin Owner</button></form><p id="s"></p><small>Database lokal Ani Games Ready. Blynk/WoL tidak disentuh.</small><script>document.getElementById('f').addEventListener('submit',async e=>{e.preventDefault();const f=new FormData(e.target),s=document.getElementById('s');s.textContent='Memproses…';try{const r=await fetch('/api/admin/bootstrap',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({username:f.get('username'),password:f.get('password'),org_name:f.get('org_name')})});const d=await r.json();if(!r.ok)throw new Error(d.error||'Gagal');s.textContent='Owner lokal berhasil dibuat. Silakan login melalui Admin DB Android.';e.target.reset()}catch(x){s.textContent='Gagal: '+x.message}});</script></html>`);
    }
    if (path === "/api/admin/bootstrap" && req.method === "POST") {
      if (!BOOTSTRAP_TOKEN || !isLoopback || !["127.0.0.1","::1","::ffff:127.0.0.1"].includes(req.socket.remoteAddress)) return send(res,403,{ok:false,error:"ADMIN_BOOTSTRAP_DENIED"});
      const body = await readJson(req);
      const data = await scalar("SELECT api.admin_bootstrap_owner($1::text,$2::text,$3::text,$4::text) AS result",
        [BOOTSTRAP_TOKEN,str(body.username,120),String(body.password||""),str(body.org_name,120)]);
      return send(res,200,data);
    }
    if (path.startsWith("/rest/v1/rpc/") && req.method === "POST") {
      const name = path.slice("/rest/v1/rpc/".length);
      const body = await readJson(req);
      return await rpcRequest(req,res,name,body);
    }
    if (path.startsWith("/device/") && req.method === "POST") {
      const body = await readJson(req);
      return await deviceRequest(req,res,path,body);
    }
    if (path.startsWith("/wol/")) return send(res,404,{ok:false,error:"WOL_ROUTE_NOT_FOUND"});
    if (path.startsWith("/iot/")) return send(res,404,{ok:false,error:"IOT_ROUTE_NOT_FOUND"});
    return send(res,404,{ok:false,error:"NOT_FOUND",path});
  } catch (error) {
    const status = httpStatus(error);
    const code = publicError(error);
    // Never log request bodies, bearer tokens, passwords, bootstrap secrets or database URLs.
    process.stderr.write(JSON.stringify({level:"error",path:url.pathname,code,status,elapsed_ms:Date.now()-started})+"\n");
    const headers = error.retryAfter ? {"retry-after":String(error.retryAfter)} : {};
    return send(res,status,{ok:false,error:code},headers);
  } finally {
    if (req.method !== "OPTIONS") {
      process.stdout.write(JSON.stringify({level:"access",method:req.method,path:url.pathname,status:res.statusCode||0,elapsed_ms:Date.now()-started})+"\n");
    }
  }
}

async function main() {
  await query("SELECT 1");
  const server = http.createServer(handler);
  server.requestTimeout = 30000;
  server.headersTimeout = 15000;
  server.keepAliveTimeout = 5000;
  server.listen(PORT,HOST,() => {
    process.stdout.write(JSON.stringify({level:"info",app:"Ani Games Ready Local Server",api:"online",host:HOST,port:PORT,relay:"android-db"})+"\n");
  });

  // Internal-only watchdog; deliberately absent from the public REST RPC allowlist.
  let remotePlayWatchdogBusy = false;
  const runRemotePlayWatchdog = async () => {
    if (remotePlayWatchdogBusy) return;
    remotePlayWatchdogBusy = true;
    try {
      const result = await scalar("SELECT api.remote_play_watchdog_sweep() AS result");
      const settled = Number(result?.settled_sessions || 0);
      if (settled > 0) {
        process.stdout.write(JSON.stringify({level:"info",event:"remote_play_watchdog_settled",settled_sessions:settled,checked_sessions:Number(result?.checked_sessions || 0)})+"\n");
      }
    } catch (error) {
      process.stderr.write(JSON.stringify({level:"warn",event:"remote_play_watchdog_failed",error:publicError(error)})+"\n");
    } finally {
      remotePlayWatchdogBusy = false;
    }
  };

  const watchdogProbe = await query("SELECT to_regprocedure('api.remote_play_watchdog_sweep()') IS NOT NULL AS ready");
  const remotePlayWatchdogTimer = watchdogProbe.rows[0]?.ready
    ? setInterval(() => { void runRemotePlayWatchdog(); }, 15000)
    : null;
  if (remotePlayWatchdogTimer) {
    remotePlayWatchdogTimer.unref();
    await runRemotePlayWatchdog();
  } else {
    process.stderr.write(JSON.stringify({level:"warn",event:"remote_play_watchdog_not_installed"})+"\n");
  }

  const stop = async () => {
    if (remotePlayWatchdogTimer) clearInterval(remotePlayWatchdogTimer);
    server.close(async () => {
      await pool.end();
      process.exit(0);
    });
    setTimeout(() => process.exit(1),10000).unref();
  };
  process.on("SIGINT",stop);
  process.on("SIGTERM",stop);
}
main().catch(async error => {
  process.stderr.write(JSON.stringify({level:"fatal",error:publicError(error)})+"\n");
  await pool.end().catch(()=>{});
  process.exit(1);
});
