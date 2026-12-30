import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import remoteApiHandler, { ALLOWED_REMOTE_RPCS } from "../netlify/functions/remote-api.mjs";

const html = await readFile(new URL("../web-remote/index.html", import.meta.url), "utf8");
const scriptStart = html.indexOf("<script>");
const scriptEnd = html.indexOf("</script>", scriptStart);
assert.notEqual(scriptStart, -1, "web client contains inline JavaScript");
assert.notEqual(scriptEnd, -1, "web client inline script is closed");
const script = html.slice(scriptStart + 8, scriptEnd);
const apiSource = await readFile(new URL("../backend/android-db/server/server.mjs", import.meta.url), "utf8");
const netlifyProxySource = await readFile(new URL("../netlify/functions/remote-api.mjs", import.meta.url), "utf8");
const nativeCoinMigration = await readFile(new URL("../backend/android-db/migrations/036_native_coin_rp10.sql", import.meta.url), "utf8");

test("web client inline JavaScript parses", () => {
  assert.doesNotThrow(() => new Function(script));
});

test("API error helper is defined before requests and preserves Safari error metadata", () => {
  const helperStart = script.indexOf("function apiError(");
  const requestStart = script.indexOf("async function requestBrowserRpc(");
  assert.ok(helperStart >= 0, "apiError must be defined");
  assert.ok(requestStart > helperStart, "apiError must exist before requestBrowserRpc");
  const helperSource = script.slice(helperStart, requestStart).trim();
  const createApiError = new Function("return (" + helperSource + ");")();

  const rateLimit = createApiError("LOGIN_RATE_LIMITED", 429, 37);
  assert.ok(rateLimit instanceof Error);
  assert.equal(rateLimit.name, "RemoteApiError");
  assert.equal(rateLimit.code, "LOGIN_RATE_LIMITED");
  assert.equal(rateLimit.status, 429);
  assert.equal(rateLimit.retryAfterSeconds, 37);

  const network = createApiError("NETLIFY_REMOTE_PROXY_UNREACHABLE", 0, -1);
  assert.equal(network.code, "NETLIFY_REMOTE_PROXY_UNREACHABLE");
  assert.equal(network.status, 0);
  assert.equal(network.retryAfterSeconds, 0);
});

test("web client calls only the allowlisted Remote RPCs", () => {
  const calls = new Set();
  for (const match of script.matchAll(/(?:nativeRpc|requestBrowserRpc)\(\s*["']([^"']+)["']/g)) {
    calls.add(match[1]);
  }
  assert.ok(calls.size > 0, "RPC calls were found");
  for (const rpc of calls) assert.ok(ALLOWED_REMOTE_RPCS.includes(rpc), "RPC not allowlisted: " + rpc);
  assert.equal(ALLOWED_REMOTE_RPCS.length, 14);
});

test("frontend uses same-origin Netlify proxy and does not persist auth tokens", () => {
  assert.ok(script.includes('const ONLINE_API_BASE="/.netlify/functions/remote-api";'));
  assert.ok(!script.includes("ani-games-db-android-stage-gateway"));
  assert.ok(!script.includes('secretSet("remote_access_token"'));
  assert.ok(!script.includes('secretSet("remote_refresh_token"'));
  assert.ok(!script.includes('secretSet("remote_rental_code"'));
  assert.ok(script.includes("getBrowserClientInstallId()"));
});

test("browser API transport stays same-origin and works when AbortController is unavailable", () => {
  assert.ok(script.includes('method:"POST",mode:"same-origin",credentials:"omit",cache:"no-store"'));
  assert.ok(script.includes('const controller=typeof AbortController==="function"?new AbortController():null;'));
  assert.ok(script.includes('...(controller?{signal:controller.signal}:{})'));
  assert.ok(script.includes('else reject(apiError("ANDROID_DB_API_TIMEOUT",0));'));
  assert.ok(script.includes("Promise.race([fetch(ONLINE_API_BASE"));
  assert.ok(script.includes('headers={"Content-Type":"application/json","Accept":"application/json"}'));
});

test("reservation, Coin and WoL multi-PC lifecycle remain present", () => {
  for (const value of [
    "request_expires_at",
    "androiddb_v0_remote_request_session",
    "androiddb_v0_remote_session_status",
    "androiddb_v0_remote_cancel_session",
    "androiddb_v0_remote_wol_power_on",
    "androiddb_v0_remote_wol_power_status",
    "remoteWakeStorageKey",
    "queuePosition",
    "publicSessionEstimateMarkup",
    "androiddb_v0_remote_coin_create_topup"
  ]) assert.ok(script.includes(value), "Missing client behavior: " + value);
  assert.ok(script.includes('document.addEventListener("visibilitychange"'));
});

test("session invite is user-gesture driven in browser", () => {
  assert.ok(script.includes("function openSessionInvite()"));
  assert.ok(script.includes('window.open(invite,"_blank","noopener")'));
  assert.ok(!script.includes("  openSessionInvite();"));
});

test("top-up result exposes an explicit WhatsApp confirmation link", () => {
  assert.ok(html.includes('id="topupResult"'));
  assert.ok(script.includes("openTopupWhatsApp"));
  assert.ok(script.includes("order.order_id"));
});

test("proxy blocks unsupported HTTP methods", async () => {
  const response = await remoteApiHandler(new Request("https://example.netlify.app/.netlify/functions/remote-api", { method: "GET" }));
  assert.equal(response.status, 405);
});

test("proxy accepts Safari opaque Origin on JSON POST without granting CORS", async () => {
  const originalFetch = globalThis.fetch;
  let called = false;
  globalThis.fetch = async () => {
    called = true;
    return new Response(JSON.stringify({ ok: true }), { status: 200, headers: { "content-type": "application/json" } });
  };
  try {
    const request = new Request("https://netlify-internal.example/.netlify/functions/remote-api", {
      method: "POST",
      headers: { "content-type": "application/json", origin: "null" },
      body: JSON.stringify({ rpc: "androiddb_v0_remote_login", payload: { p_rental_code: "TEST" } })
    });
    const response = await remoteApiHandler(request);
    assert.equal(response.status, 200);
    assert.equal(called, true);
    assert.equal(response.headers.get("access-control-allow-origin"), null);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("proxy rejects cross-origin preflight and simple form submissions", async () => {
  const previousFetch = globalThis.fetch;
  let called = false;
  globalThis.fetch = async () => { called = true; return new Response("{}"); };
  try {
    const preflight = await remoteApiHandler(new Request("https://example.netlify.app/.netlify/functions/remote-api", {
      method: "OPTIONS",
      headers: {
        origin: "https://evil.example",
        "access-control-request-method": "POST",
        "access-control-request-headers": "content-type"
      }
    }));
    assert.equal(preflight.status, 405);

    const formPost = await remoteApiHandler(new Request("https://example.netlify.app/.netlify/functions/remote-api", {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded", origin: "https://evil.example" },
      body: "rpc=androiddb_v0_remote_login"
    }));
    assert.equal(formPost.status, 415);
    assert.equal(called, false);
    assert.equal(preflight.headers.get("access-control-allow-origin"), null);
    assert.equal(formPost.headers.get("access-control-allow-origin"), null);
  } finally {
    globalThis.fetch = previousFetch;
  }
});

test("proxy allows only a whitelisted public login RPC", async () => {
  const previousFetch = globalThis.fetch;
  let captured;
  globalThis.fetch = async (url, options) => {
    captured = { url: String(url), options };
    return new Response(JSON.stringify({ access_token: "temporary-access", refresh_token: "temporary-refresh" }), {
      status: 200, headers: { "content-type": "application/json" }
    });
  };
  try {
    const request = new Request("https://example.netlify.app/.netlify/functions/remote-api", {
      method: "POST",
      headers: { "content-type": "application/json", origin: "https://example.netlify.app" },
      body: JSON.stringify({ rpc: "androiddb_v0_remote_login", payload: { p_rental_code: "TEST-123" } })
    });
    const response = await remoteApiHandler(request);
    assert.equal(response.status, 200);
    assert.equal(captured.url, "https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/rest/v1/rpc/androiddb_v0_remote_login");
    assert.equal(captured.options.headers.get("origin"), null);
    assert.equal(captured.options.headers.get("authorization"), null);
  } finally {
    globalThis.fetch = previousFetch;
  }
});

test("proxy forwards bearer authorization only to authenticated Remote RPCs", async () => {
  const previousFetch = globalThis.fetch;
  let captured;
  globalThis.fetch = async (url, options) => {
    captured = { url: String(url), options };
    return new Response(JSON.stringify({ balance: 1234 }), { status: 200, headers: { "content-type": "application/json" } });
  };
  try {
    const request = new Request("https://example.netlify.app/.netlify/functions/remote-api", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        origin: "https://example.netlify.app",
        authorization: "Bearer example-access-token-123456"
      },
      body: JSON.stringify({ rpc: "androiddb_v0_remote_dashboard", payload: {} })
    });
    const response = await remoteApiHandler(request);
    assert.equal(response.status, 200);
    assert.equal(captured.options.headers.get("authorization"), "Bearer example-access-token-123456");
    assert.equal(captured.options.headers.get("origin"), null);
  } finally {
    globalThis.fetch = previousFetch;
  }
});

test("proxy rejects non-allowlisted RPC names and unauthenticated private calls", async () => {
  const previousFetch = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = async () => { calls += 1; return new Response("{}"); };
  try {
    const requestFor = (rpc, authorization) => new Request("https://example.netlify.app/.netlify/functions/remote-api", {
      method: "POST",
      headers: { "content-type": "application/json", ...(authorization ? { authorization } : {}) },
      body: JSON.stringify({ rpc, payload: {} })
    });
    const bad = await remoteApiHandler(requestFor("admin_login", ""));
    assert.equal(bad.status, 404);
    const noToken = await remoteApiHandler(requestFor("androiddb_v0_remote_dashboard", ""));
    assert.equal(noToken.status, 401);
    assert.equal(calls, 0);
  } finally {
    globalThis.fetch = previousFetch;
  }
});

test("proxy identifies Gateway Origin rejection separately from Netlify policy", async () => {
  const previousFetch = globalThis.fetch;
  globalThis.fetch = async () => new Response(JSON.stringify({ error: "ORIGIN_NOT_ALLOWED" }), {
    status: 403, headers: { "content-type": "application/json" }
  });
  try {
    const request = new Request("https://example.netlify.app/.netlify/functions/remote-api", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ rpc: "androiddb_v0_remote_login", payload: {} })
    });
    const response = await remoteApiHandler(request);
    const data = await response.json();
    assert.equal(response.status, 502);
    assert.equal(data.error, "REMOTE_GATEWAY_ORIGIN_REJECTED");
    assert.equal(data.source, "android-db-gateway");
  } finally {
    globalThis.fetch = previousFetch;
  }
});

test("proxy preserves upstream status and retry-after without caching", async () => {
  const previousFetch = globalThis.fetch;
  globalThis.fetch = async () => new Response(JSON.stringify({ ok: false, error: "LOGIN_RATE_LIMITED" }), {
    status: 429,
    headers: { "content-type": "application/json", "retry-after": "60", "set-cookie": "ignored=yes" }
  });
  try {
    const request = new Request("https://example.netlify.app/.netlify/functions/remote-api", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ rpc: "androiddb_v0_remote_login", payload: {} })
    });
    const response = await remoteApiHandler(request);
    assert.equal(response.status, 429);
    assert.equal(response.headers.get("retry-after"), "60");
    assert.equal(response.headers.get("cache-control"), "no-store");
    assert.equal(response.headers.get("set-cookie"), null);
  } finally {
    globalThis.fetch = previousFetch;
  }
});


test("top-up amount validation is exact and rejects fractions", () => {
  assert.ok(script.includes("function topupAmountIsValid(value)"));
  assert.ok(script.includes("Number.isSafeInteger(value)"));
  assert.ok(script.includes("function currentAmount(){const v=$(\"manualAmount\").value.trim();return v===\"\"?selectedAmount:Number(v)}"));
  assert.doesNotMatch(script, /Math\.floor\(Number\(v\)\|\|0\)/);
});

test("top-up retry key is persisted per renter and bound to the same amount", () => {
  for (const marker of [
    "function pendingTopupStorageKey()",
    "function readPendingTopupAttempt()",
    "function storePendingTopupAttempt(amount)",
    "function clearPendingTopupAttempt()",
    "secretSet(storageKey,JSON.stringify(attempt))",
    "restorePendingTopupAttempt()",
    "p_amount_rupiah:amount,p_idempotency_key:attempt.idempotencyKey"
  ]) assert.ok(script.includes(marker), "Missing top-up retry safeguard: " + marker);
  assert.ok(script.includes("attempt.amount!==amount"));
  const confirmStart = script.indexOf("async function confirmTopup()");
  const confirmEnd = script.indexOf("function contactSupport()", confirmStart);
  const confirm = script.slice(confirmStart, confirmEnd);
  assert.ok(confirm.indexOf("storePendingTopupAttempt(amount)") < confirm.indexOf("androiddb_v0_remote_coin_create_topup"));
  assert.ok(confirm.indexOf("order?.order_id") < confirm.indexOf("clearPendingTopupAttempt()"));
});

test("top-up failures are rendered persistently with diagnostic codes", () => {
  assert.ok(script.includes("function renderTopupError(error,attempt)"));
  assert.ok(script.includes("REMOTE_API_TIMEOUT:"));
  assert.ok(script.includes("NETLIFY_REMOTE_PROXY_UNREACHABLE:"));
  assert.match(script, /Jangan transfer ulang/i);
  assert.ok(html.includes("BUAT ORDER TOP-UP"));
  assert.ok(!html.includes("BUAT ORDER & KONFIRMASI WHATSAPP"));
});

test("top-up RPC remains mapped to the existing authenticated API and native Coin config", () => {
  assert.ok(ALLOWED_REMOTE_RPCS.includes("androiddb_v0_remote_coin_create_topup"));
  assert.ok(netlifyProxySource.includes('"androiddb_v0_remote_coin_create_topup"'));
  assert.ok(apiSource.includes('androiddb_v0_remote_coin_create_topup: { auth: "remote_client"'));
  assert.ok(apiSource.includes('p_amount_rupiah","p_idempotency_key'));
  assert.ok(nativeCoinMigration.includes("api.androiddb_v0_remote_coin_create_topup(text,bigint,text)"));
  assert.ok(nativeCoinMigration.includes("replace(v_rewritten,'unit_scale<>100','unit_scale<>1')"));
  assert.match(nativeCoinMigration, /SET coin_scale=1,coin_price_rupiah=10/);
  assert.match(html, /androiddb_v0_remote_coin_create_topup/);
  assert.match(html, /p_amount_rupiah:amount/);
});

test("server-derived PC readiness text is escaped before HTML insertion", () => {
  const start = script.indexOf("function renderPCs()");
  const end = script.indexOf("function validateInviteUrl(", start);
  assert.match(script.slice(start, end), /escapeHtml\(stateText\)/);
});


test("DB059 member referral registration is available on login and remains pending Admin approval", () => {
  for (const id of ["openRegisterModal","registerModal","memberRegisterForm","signupReferralCode","signupClientCode","signupClientName","signupPhone"]) {
    assert.ok(html.includes('id="' + id + '"'), "missing registration UI " + id);
  }
  assert.ok(script.includes('nativeRpc("androiddb_v0_partner_public_register_client"'));
  assert.ok(script.includes('result?.status!=="pending"'));
  assert.ok(ALLOWED_REMOTE_RPCS.includes("androiddb_v0_partner_public_register_client"));
});

test("Netlify proxy forwards public Partner registration without bearer authorization", async () => {
  const previousFetch = globalThis.fetch;
  let captured;
  globalThis.fetch = async (url, options) => {
    captured = { url: String(url), options };
    return new Response(JSON.stringify({ ok: true, status: "pending" }), { status: 200, headers: { "content-type": "application/json" } });
  };
  try {
    const request = new Request("https://example.netlify.app/.netlify/functions/remote-api", {
      method: "POST",
      headers: { "content-type": "application/json", authorization: "Bearer should-not-forward" },
      body: JSON.stringify({ rpc: "androiddb_v0_partner_public_register_client", payload: { p_referral_code: "PARTNER1", p_client_code: "MEMBER001" } })
    });
    const response = await remoteApiHandler(request);
    assert.equal(response.status, 200);
    assert.equal(captured.url, "https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/rest/v1/rpc/androiddb_v0_partner_public_register_client");
    assert.equal(captured.options.headers.get("authorization"), null);
  } finally { globalThis.fetch = previousFetch; }
});

test("DB060 PC inventory filters disabled, revoked and unpaired assignments but keeps valid offline PCs", () => {
  assert.ok(script.includes("function filterPublicPcInventory(rows)"));
  assert.ok(script.includes('new Set(["PC_DISABLED","AGENT_REVOKED","AGENT_NOT_PAIRED"])'));
  assert.ok(script.includes("state.hosts=filterPublicPcInventory("));
  assert.ok(script.includes("offlineGroupOpen"));
  assert.ok(script.includes("Buka untuk POWER ON"));
  const start = script.indexOf("function renderPCs()");
  const end = script.indexOf("function validateInviteUrl(", start);
  assert.match(script.slice(start, end), /escapeHtml\(stateText\)/);
});
