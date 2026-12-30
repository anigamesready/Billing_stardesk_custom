const API_BASE = "https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/rest/v1/rpc/";
const ALLOWED_REMOTE_RPCS = Object.freeze([
  "androiddb_v0_remote_login",
  "androiddb_v0_remote_refresh",
  "androiddb_v0_remote_logout",
  "androiddb_v0_remote_dashboard",
  "androiddb_v0_remote_coin_wallet",
  "androiddb_v0_remote_coin_history",
  "androiddb_v0_remote_host_readiness",
  "androiddb_v0_remote_coin_create_topup",
  "androiddb_v0_remote_request_session",
  "androiddb_v0_remote_session_status",
  "androiddb_v0_remote_cancel_session",
  "androiddb_v0_remote_wol_power_on",
  "androiddb_v0_remote_wol_power_status",
  "androiddb_v0_partner_public_register_client"
]);
const ALLOWED = new Set(ALLOWED_REMOTE_RPCS);
const PUBLIC_RPCS = new Set([
  "androiddb_v0_remote_login",
  "androiddb_v0_remote_refresh",
  "androiddb_v0_partner_public_register_client"
]);
const MAX_REQUEST_BYTES = 64 * 1024;
const MAX_RESPONSE_BYTES = 2 * 1024 * 1024;
const TIMEOUT_MS = 25_000;

function json(status, value, extraHeaders = {}) {
  return new Response(JSON.stringify(value), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "x-content-type-options": "nosniff",
      "referrer-policy": "no-referrer",
      ...extraHeaders
    }
  });
}

export default async function remoteApiHandler(request) {
  if (request.method !== "POST") {
    return json(405, { ok: false, error: "METHOD_NOT_ALLOWED" }, { allow: "POST" });
  }

  // Do not reject a JSON POST solely by its Origin header. WebKit/Safari, installed
  // PWAs, browser privacy modes and reverse proxies can serialize Origin differently
  // (including "null"). This endpoint is not CORS-enabled: OPTIONS is rejected below,
  // non-JSON form posts are rejected, RPC names are allowlisted, and private RPCs require
  // a Bearer token. Origin is deliberately never forwarded to the Android DB gateway.

  const contentType = request.headers.get("content-type") || "";
  if (!contentType.toLowerCase().startsWith("application/json")) {
    return json(415, { ok: false, error: "CONTENT_TYPE_NOT_SUPPORTED" });
  }

  let rawBody;
  try {
    rawBody = await request.text();
  } catch {
    return json(400, { ok: false, error: "REQUEST_BODY_UNREADABLE" });
  }
  if (new TextEncoder().encode(rawBody).byteLength > MAX_REQUEST_BYTES) {
    return json(413, { ok: false, error: "REQUEST_BODY_TOO_LARGE" });
  }

  let body;
  try {
    body = JSON.parse(rawBody);
  } catch {
    return json(400, { ok: false, error: "INVALID_JSON" });
  }

  const rpc = typeof body?.rpc === "string" ? body.rpc : "";
  const payload = body?.payload;
  if (!ALLOWED.has(rpc)) {
    return json(404, { ok: false, error: "RPC_NOT_ALLOWED" });
  }
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    return json(400, { ok: false, error: "RPC_PAYLOAD_INVALID" });
  }

  const authorization = request.headers.get("authorization") || "";
  if (!PUBLIC_RPCS.has(rpc) && !/^Bearer\s+[^\s]{16,8192}$/i.test(authorization)) {
    return json(401, { ok: false, error: "AUTH_REQUIRED" });
  }
  if (authorization.length > 8200) {
    return json(400, { ok: false, error: "AUTH_HEADER_TOO_LARGE" });
  }

  const upstreamHeaders = new Headers({
    "content-type": "application/json",
    "accept": "application/json"
  });
  if (!PUBLIC_RPCS.has(rpc)) {
    upstreamHeaders.set("authorization", authorization);
  }

  let upstream;
  try {
    upstream = await fetch(API_BASE + rpc, {
      method: "POST",
      headers: upstreamHeaders,
      body: JSON.stringify(payload),
      redirect: "error",
      cache: "no-store",
      signal: AbortSignal.timeout(TIMEOUT_MS)
    });
  } catch (error) {
    const timedOut = error?.name === "TimeoutError" || error?.name === "AbortError";
    return json(timedOut ? 504 : 502, {
      ok: false,
      error: timedOut ? "REMOTE_API_TIMEOUT" : "REMOTE_GATEWAY_UNREACHABLE"
    });
  }

  let responseBody;
  try {
    responseBody = await upstream.text();
  } catch {
    return json(502, { ok: false, error: "REMOTE_GATEWAY_RESPONSE_UNREADABLE" });
  }
  if (new TextEncoder().encode(responseBody).byteLength > MAX_RESPONSE_BYTES) {
    return json(502, { ok: false, error: "REMOTE_GATEWAY_RESPONSE_TOO_LARGE" });
  }

  // Distinguish a downstream Gateway policy rejection from the removed Netlify
  // Origin gate, so any future cross-browser failure identifies the failing hop.
  if (upstream.status === 403) {
    try {
      const upstreamError = JSON.parse(responseBody);
      if (upstreamError?.error === "ORIGIN_NOT_ALLOWED") {
        return json(502, {
          ok: false,
          error: "REMOTE_GATEWAY_ORIGIN_REJECTED",
          source: "android-db-gateway"
        });
      }
    } catch {}
  }

  const headers = {
    "content-type": upstream.headers.get("content-type") || "application/json; charset=utf-8",
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
    "referrer-policy": "no-referrer"
  };
  const retryAfter = upstream.headers.get("retry-after");
  if (retryAfter && /^[0-9]{1,6}$/.test(retryAfter)) {
    headers["retry-after"] = retryAfter;
  }

  return new Response(responseBody, {
    status: upstream.status,
    headers
  });
}

export { ALLOWED_REMOTE_RPCS };
