import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const adminJava = read("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java");
const adminTransport = read("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/GatewayHttpClient.java");
const adminHtml = read("admin-androiddb-v0/app/src/main/assets/index.html");
const ownerJava = read("owner-android/app/src/main/java/com/anigamesready/owner/MainActivity.java");
const ownerTransport = read("owner-android/app/src/main/java/com/anigamesready/owner/GatewayHttpClient.java");
const ownerFactory = read("owner-android/app/src/main/java/com/anigamesready/owner/GatewayPinnedSocketFactory.java");
const ownerHtml = read("owner-android/app/src/main/assets/index.html");
const partnerTransport = read("reseller-android/app/src/main/java/com/anigamesready/reseller/GatewayHttpClient.java");
const remoteTransport = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/GatewayHttpClient.java");
const masterAdminLogin = read("tests/fixtures/admin-v0-0.5.5-login.js").trim();

function extractLogin(source) {
  const start = source.indexOf("async function login(){");
  assert.ok(start >= 0, "Master login() must remain present");
  let i = source.indexOf("{", start), depth = 0, quote = null, escaped = false;
  for (; i < source.length; i++) {
    const c = source[i];
    if (quote) {
      if (escaped) escaped = false;
      else if (c === "\\") escaped = true;
      else if (c === quote) quote = null;
      continue;
    }
    if (c === "'" || c === '"') { quote = c; continue; }
    if (c === "{") depth++;
    else if (c === "}" && --depth === 0) return source.slice(start, i + 1);
  }
  throw new Error("Unterminated login()");
}

test("Admin login remains exactly equal to the uploaded 0.5.5 master function", () => {
  assert.equal(extractLogin(adminHtml), masterAdminLogin);
  assert.match(adminJava, /GatewayHttpClient\.execute\(/);
  assert.doesNotMatch(adminJava, /new URL\(API_BASE \+ path\)\.openConnection/);
  assert.match(adminTransport, /new GatewayPinnedSocketFactory\(\)\.createSocket\(/);
  assert.match(adminTransport, /getDefaultHostnameVerifier\(\)\.verify\(/);
});

test("Owner authenticates the existing Partner User ID and keeps its role guard", () => {
  assert.match(ownerHtml, /USER ID PARTNER/);
  assert.match(ownerHtml, /callApi\("billing_login",\{p_username:username,p_password:password\},"",30000\)/);
  assert.match(ownerHtml, /auth\.role!=="PARTNER_ADMIN"/);
  assert.match(ownerHtml, /callApi\("androiddb_v0_owner_context",\{\},accessToken\)/);
  assert.match(ownerHtml, /callApi\("__billing_refresh",\{refresh_token:refreshToken\}/);
  assert.match(ownerJava, /GatewayHttpClient\.execute\(/);
  assert.doesNotMatch(ownerJava, /new URL\(API_BASE \+ path\)\.openConnection/);
  assert.match(ownerTransport, /new GatewayPinnedSocketFactory\(\)\.createSocket\(/);
  assert.match(ownerTransport, /getDefaultHostnameVerifier\(\)\.verify\(/);
  assert.match(ownerFactory, /InetAddress\.getByAddress\(bytes\)/);
  assert.match(ownerFactory, /SNIHostName\(GATEWAY_HOST\)/);
});

test("Partner and Remote keep their direct-pinned TLS transport", () => {
  for (const source of [partnerTransport, remoteTransport]) {
    assert.match(source, /new GatewayPinnedSocketFactory\(\)\.createSocket\(/);
    assert.match(source, /getDefaultHostnameVerifier\(\)\.verify\(/);
    assert.doesNotMatch(source, /InetAddress\.getByName\(/);
  }
});

test("Admin keeps Owner Pro, Partner Pro, Agent Sleep and Hibernate additions", () => {
  assert.match(adminHtml, /Owner Pro • PC & Pendapatan/);
  assert.match(adminHtml, /Partner Pro • Claim Pendapatan PC/);
  assert.match(adminHtml, /Auto Sleep\/Hibernate/);
  assert.match(adminHtml, /data-command="sleep"/);
  assert.match(adminHtml, /data-command="hibernate"/);
});
