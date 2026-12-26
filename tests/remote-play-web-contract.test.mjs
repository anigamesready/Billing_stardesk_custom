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
const partnerMigration = await readFile(new URL("../backend/android-db/migrations/059_partner_public_referral_registration.sql", import.meta.url), "utf8");

test("web client inline JavaScript parses", () => {
  assert.doesNotThrow(() => new Function(script));
});

test("API errors are defined and normalized for Safari, login and token refresh", () => {
  const helperStart = script.indexOf("function apiError(");
  const requestStart = script.indexOf("async function requestBrowserRpc(");
  assert.ok(helperStart >= 0, "apiError helper is defined before network requests");
  assert.ok(requestStart > helperStart, "apiError helper is available before requestBrowserRpc");
  const helperSource = script.slice(helperStart, requestStart).trim();
  const makeApiError = new Function("return (" + helperSource + ");");
  const createApiError = makeApiError();

  const limited = createApiError("LOGIN_RATE_LIMITED", 429, 37);
  assert.ok(limited instanceof Error);
  assert.equal(limited.name, "RemoteApiError");
  assert.equal(limited.message, "LOGIN_RATE_LIMITED");
  assert.equal(limited.code, "LOGIN_RATE_LIMITED");
  assert.equal(limited.status, 429);
  assert.equal(limited.retryAfterSeconds, 37);

  const network = createApiError("NETLIFY_REMOTE_PROXY_UNREACHABLE", 0, -4);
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
  assert.equal(ALLOWED_REMOTE_RPCS.length, 16);
});

test("frontend uses same-origin Netlify proxy and does not persist auth tokens", () => {
  assert.ok(script.includes('const ONLINE_API_BASE="/.netlify/functions/remote-api";'));
  assert.ok(!script.includes("ani-games-db-android-stage-gateway"));
  assert.ok(!script.includes('secretSet("remote_access_token"'));
  assert.ok(!script.includes('secretSet("remote_refresh_token"'));
  assert.ok(!script.includes('secretSet("remote_rental_code"'));
  assert.ok(script.includes("getBrowserClientInstallId()"));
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

test("web client enforces the same first-login renter rules as the APK", () => {
  for (const token of [
    "RENTER_POLICY_VERSION",
    "firstUseRulesModal",
    "androiddb_v0_remote_policy_status",
    "androiddb_v0_remote_policy_acknowledge",
    "Dilarang memasang atau menggunakan aplikasi remote desktop selain StarDesk",
    "Counter Coin",
    "1.000 AniCoin"
  ]) assert.ok(script.includes(token) || html.includes(token), "Missing web policy control: " + token);
  assert.ok(script.includes("function expiryDays"));
  assert.ok(script.includes("coins<=1000"));
  assert.ok(script.includes("coins<=7000"));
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


test("member registration uses the existing referral request schema", () => {
  assert.ok(html.includes('id="openRegisterModal"'));
  assert.ok(html.includes('id="memberRegisterForm"'));
  assert.ok(html.includes('id="signupClientCode"'));
  assert.ok(html.includes('id="signupClientName"'));
  assert.ok(html.includes('id="signupPhone"'));
  assert.ok(html.includes('id="signupReferralCode"'));
  assert.ok(script.includes('nativeRpc("androiddb_v0_partner_public_register_client"'));
  assert.ok(apiSource.includes('androiddb_v0_partner_public_register_client: { auth: null'));
  assert.ok(apiSource.includes('consumePartnerPublicRegistrationRate(referralKey)') && apiSource.includes('consumePartnerPublicRegistrationGlobalRate(globalKey)'));
  assert.ok(partnerMigration.includes("CREATE OR REPLACE FUNCTION api.androiddb_v0_partner_public_register_client"));
  assert.ok(partnerMigration.includes("androiddb_v0.partner_registration_requests"));
  assert.ok(partnerMigration.includes("created_by_billing_account_id"));
  assert.ok(partnerMigration.includes("GRANT EXECUTE ON FUNCTION"));
  assert.doesNotMatch(partnerMigration, /CREATE\s+TABLE|ALTER\s+TABLE|ADD\s+COLUMN|DROP\s+TABLE/i);
  assert.doesNotMatch(partnerMigration, /INSERT\s+INTO\s+androiddb_v0\.(?:coin_wallets|coin_lots|coin_ledger)/i);
});

test("proxy blocks unsupported HTTP methods", async () => {
  const response = await remoteApiHandler(new Request("https://example.netlify.app/.netlify/functions/remote-api", { method: "GET" }));
  assert.equal(response.status, 405);
});

test("proxy rejects cross-origin requests before making an upstream call", async () => {
  const previousFetch = globalThis.fetch;
  let called = false;
  globalThis.fetch = async () => { called = true; return new Response("{}"); };
  try {
    const request = new Request("https://example.netlify.app/.netlify/functions/remote-api", {
      method: "POST",
      headers: { "content-type": "application/json", origin: "https://evil.example" },
      body: JSON.stringify({ rpc: "androiddb_v0_remote_login", payload: {} })
    });
    const response = await remoteApiHandler(request);
    assert.equal(response.status, 403);
    assert.equal(called, false);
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


test("proxy allows only the public referral registration RPC without a bearer token", async () => {
  const previousFetch = globalThis.fetch;
  let captured;
  globalThis.fetch = async (url, options) => {
    captured = { url: String(url), options };
    return new Response(JSON.stringify({
      ok: true, status: "pending", request_id: "registration-test", partner_name: "Partner Test"
    }), { status: 200, headers: { "content-type": "application/json" } });
  };
  try {
    const request = new Request("https://example.netlify.app/.netlify/functions/remote-api", {
      method: "POST",
      headers: { "content-type": "application/json", origin: "https://example.netlify.app" },
      body: JSON.stringify({
        rpc: "androiddb_v0_partner_public_register_client",
        payload: {
          p_referral_code: "PARTNER01",
          p_client_code: "MEMBER001",
          p_client_name: "Member Test",
          p_phone_number: "081234567890"
        }
      })
    });
    const response = await remoteApiHandler(request);
    const data = await response.json();
    assert.equal(response.status, 200);
    assert.equal(data.status, "pending");
    assert.ok(captured.url.endsWith("/androiddb_v0_partner_public_register_client"));
    assert.equal(captured.options.headers.get("authorization"), null);
    assert.equal(captured.options.headers.get("origin"), null);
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
