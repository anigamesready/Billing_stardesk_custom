import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, existsSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const html = read("android-client/app/src/main/assets/index.html");
const java = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java");
const tls = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/GatewayPinnedSocketFactory.java");
const gradle = read("android-client/app/build.gradle");
const manifest = read("android-client/app/src/main/AndroidManifest.xml");
const migration029 = read("backend/android-db/migrations/029_androiddb_v0_remote_userid_agent_inventory.sql");
const migration034 = read("backend/android-db/migrations/034_anicoin_rp10.sql");
const migration036 = read("backend/android-db/migrations/036_native_coin_rp10.sql");
const functionBody = (source, name) => {
  const start = source.indexOf("CREATE OR REPLACE FUNCTION api." + name);
  assert.notEqual(start, -1, "missing SQL function " + name);
  const end = source.indexOf("$function$;", start);
  assert.notEqual(end, -1, "unterminated SQL function " + name);
  return source.slice(start, end);
};
const assets = new URL("../android-client/app/src/main/assets/", import.meta.url);

test("Remote 0.9.3 package identity and native/UI version are consistent", () => {
  assert.match(gradle, /applicationId "com\.anigamesready\.stardeskclient\.coinrp10"/);
  assert.match(gradle, /versionCode 30/);
  assert.match(gradle, /versionName "0\.9\.3-responsive-logo"/);
  assert.ok(gradle.includes('applicationIdSuffix ".safetest"'));
  assert.ok(gradle.includes('versionNameSuffix "-SAFE-TEST"'));
  assert.match(manifest, /Ani Games Ready Remote 0\.9\.3/);
  assert.match(java, /getAppVersion\(\)\{return "0\.9\.3-responsive-logo";\}/);
});

test("Login uses the committed logo outside a box and the existing full-screen arena background", () => {
  const login = html.slice(html.indexOf('<section id="login"'), html.indexOf('<section id="dashboard"'));
  assert.ok(login.includes('<img class="brand-emblem" src="remote-login-emblem.svg"'));
  assert.match(html, /body\.login-screen \.brand-emblem\{[^}]*border:0!important[^}]*background:transparent!important/);
  assert.ok(html.includes('url("remote-login-arena-pro.svg")'));
  assert.equal((html.match(/<style>/g) || []).length, 1);
  assert.equal((html.match(/<\\/style>/g) || []).length, 1);
  assert.ok(html.indexOf("</style>") < html.indexOf("</head>"));
  assert.ok(existsSync(new URL("remote-login-emblem.svg", assets)));
  assert.ok(existsSync(new URL("remote-login-arena-pro.svg", assets)));
  assert.ok(existsSync(new URL("remote-login-arena.svg", assets)));
  assert.doesNotMatch(html, /remote-login-full-artwork\.webp/);
  for (const id of ["loginForm", "uid", "loginButton", "loginNotice", "supportWhatsApp"]) {
    assert.ok(login.includes('id="' + id + '"'), "missing login control " + id);
  }
  assert.doesNotMatch(login, /type=["']password["']/i);
  assert.match(html, /body\.login-screen\{height:100vh;height:100dvh;[^}]*overflow:hidden/);
});

test("Top-up packages follow the approved four presets plus manual amount", () => {
  const amounts = [...html.matchAll(/data-amount="(\d+)"/g)].map(match => Number(match[1]));
  assert.deepEqual(amounts, [5000, 10000, 15000, 20000]);
  assert.match(html, /id="manualAmount"[^>]+min="1000"[^>]+max="10000000"[^>]+step="1000"/);
});

test("User ID login, secure token storage and remote API routes remain wired", () => {
  for (const rpc of [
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
    "androiddb_v0_remote_cancel_session"
  ]) assert.ok(html.includes(rpc), "missing RPC " + rpc);
  assert.ok(java.includes("AndroidKeyStore"));
  assert.ok(java.includes("AES/GCM/NoPadding"));
  assert.ok(java.includes("saveSecretValue"));
  assert.ok(java.includes("readSecretValue"));
  assert.doesNotMatch(html, /localStorage\.(?:getItem|setItem)/);
  assert.match(html, /COIN_UNIT_SCALE=1/);
  assert.match(html, /COIN_PRICE_RUPIAH=10/);
  assert.match(html, /GTX 1050[^}]+coins:600/);
  assert.match(html, /RTX 3060[^}]+coins:700/);
  assert.match(html, /RTX 5060[^}]+coins:800/);
});

test("Expired Coin blocks PC start but does not block User ID login", () => {
  const login = functionBody(migration029, "androiddb_v0_remote_login");
  const dashboard = functionBody(migration034, "androiddb_v0_remote_dashboard");
  const request = functionBody(migration034, "androiddb_v0_remote_request_session");
  assert.ok(login.includes("r.status<>'active'"));
  assert.ok(login.includes("UPDATE androiddb_v0.client_sessions"));
  assert.ok(login.includes("SET revoked_at=coalesce(revoked_at,now())"));
  assert.ok(!login.includes("coin_wallets"));
  assert.ok(!login.includes("expire_wallet"));
  assert.ok(dashboard.includes("private.androiddb_v0_expire_wallet(w.id)"));
  assert.ok(dashboard.includes("r.status='active' AND bal>0"));
  assert.ok(request.includes("private.androiddb_v0_expire_wallet(w.id)"));
  assert.ok(request.includes("IF bal<=0 THEN RAISE EXCEPTION 'ANDROIDDB_V0_COIN_BALANCE_EMPTY'"));
  assert.ok(migration036.includes("replace(v_rewritten,'unit_scale<>100','unit_scale<>1')"));
  assert.ok(migration036.includes("replace(v_rewritten,'/100','')"));
});

test("PLAY requires a server reservation and only opens a validated StarDesk invite", () => {
  assert.match(html, /async function startRemoteSession\(rentalPcId\)/);
  assert.match(html, /nativeRpc\("androiddb_v0_remote_request_session"/);
  assert.match(html, /openSessionInvite\(\)/);
  assert.match(html, /function validateInviteUrl\(value\)/);
  assert.match(html, /url\.hostname==="app\.stardesk\.net"/);
  assert.match(html, /androiddb_v0_remote_session_status/);
  assert.match(html, /androiddb_v0_remote_cancel_session/);
  assert.match(html, /CONNECTED • COUNTER COIN AKTIF/);
});

test("Native gateway remains fixed HTTPS with pinned Cloudflare IP and platform TLS validation", () => {
  const base = "https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk";
  assert.ok(java.includes('ONLINE_API_BASE = "' + base + '"'));
  assert.ok(html.includes('const ONLINE_API_BASE="' + base + '"'));
  assert.ok(java.includes("ONLINE_API_BASE.equals(value.trim())"));
  assert.ok(java.includes("setSSLSocketFactory(new GatewayPinnedSocketFactory())"));
  assert.ok(java.includes("getDefaultHostnameVerifier().verify"));
  for (const token of ["104.18.13.15", "104.18.12.15", "SNIHostName(GATEWAY_HOST)", "delegate.createSocket(raw, GATEWAY_HOST, port, autoClose)"]) {
    assert.ok(tls.includes(token), "missing TLS pin control " + token);
  }
  for (const forbidden of ["X509TrustManager", "checkServerTrusted", "trustAll", "ALLOW_ALL"]) {
    assert.ok(!tls.includes(forbidden), "forbidden TLS bypass " + forbidden);
  }
  assert.ok(java.includes("setAllowContentAccess(false)"));
  assert.ok(java.includes("MIXED_CONTENT_NEVER_ALLOW"));
  assert.ok(manifest.includes('android:usesCleartextTraffic="false"'));
});

test("No abandoned dual-database or Supabase UI remains in Remote", () => {
  const source = html + "\n" + java;
  assert.doesNotMatch(source, /supabase|DB1|DB2|dual database/i);
});
