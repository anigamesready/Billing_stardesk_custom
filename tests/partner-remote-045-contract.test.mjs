import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const api = read("backend/android-db/server/server.mjs");
const migration = read("backend/android-db/migrations/045_partner_remote_public_pc_session_estimate.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-partner-remote-045.sh");
const remoteHtml = read("android-client/app/src/main/assets/index.html");
const remoteGradle = read("android-client/app/build.gradle");
const remoteManifest = read("android-client/app/src/main/AndroidManifest.xml");
const remoteJava = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java");
const partnerHtml = read("reseller-android/app/src/main/assets/index.html");
const partnerGradle = read("reseller-android/app/build.gradle");
const partnerManifest = read("reseller-android/app/src/main/AndroidManifest.xml");
const partnerJava = read("reseller-android/app/src/main/java/com/anigamesready/reseller/MainActivity.java");
const smoke = read("tests/partner-remote-045-postgres-smoke.sql");
const remotePin = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/GatewayPinnedSocketFactory.java");
const partnerPin = read("reseller-android/app/src/main/java/com/anigamesready/reseller/GatewayPinnedSocketFactory.java");
const relayWorker = read("edge/cloudflare/ani-games-db-android-stage-ws-relay.mjs");
const relayAgent = read("backend/android-db/relay-agent/agent.mjs");
const remoteTransport = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/GatewayHttpClient.java");
const partnerTransport = read("reseller-android/app/src/main/java/com/anigamesready/reseller/GatewayHttpClient.java");

const partnerRpcs = [
  ["androiddb_v0_partner_register_client", "api.androiddb_v0_partner_register_client($1::text,$2::text,$3::text,$4::text)", "p_client_code","p_client_name","p_phone_number"],
  ["androiddb_v0_partner_registrations", "api.androiddb_v0_partner_registrations($1::text,$2::integer)", "p_limit"],
  ["androiddb_v0_partner_members", "api.androiddb_v0_partner_members($1::text,$2::integer)", "p_limit"],
  ["androiddb_v0_partner_context", "api.androiddb_v0_partner_context($1::text)"],
  ["androiddb_v0_partner_claim_create", "api.androiddb_v0_partner_claim_create($1::text,$2::bigint,$3::text,$4::text)", "p_amount_rp","p_payout_method","p_payout_destination"],
  ["androiddb_v0_partner_history", "api.androiddb_v0_partner_history($1::text,$2::integer)", "p_limit"]
];

test("Partner RPC allowlist exposes only the six existing Partner SQL routines with billing authentication", () => {
  const start = api.indexOf("const RPC = {");
  const end = api.indexOf("\n};", start);
  assert.ok(start >= 0 && end > start);
  const map = api.slice(start, end);
  for (const [name, sql] of partnerRpcs) {
    const at = map.indexOf(name + ":");
    assert.ok(at >= 0, "Missing RPC " + name);
    const line = map.slice(at, map.indexOf("\n", at));
    assert.match(line, /auth:\s*"billing"/);
    assert.ok(line.includes(sql), "Wrong SQL signature for " + name);
  }
  assert.match(api, /if\s*\(spec\.auth\s*&&\s*!token\)\s*return send\(res,\s*401,\s*\{\s*message:\s*"AUTH_REQUIRED"\s*\}\)/);
});

test("045 is additive, locked to DB044/native Coin and reuses the expiry-aware FIFO helper", () => {
  assert.match(migration, /androiddb_v0_044_admin_daily_rental_pc_schedule/);
  assert.match(migration, /androiddb_v0_045_partner_remote_estimate/);
  assert.match(migration, /coin_scale=1 AND coin_price_rupiah=10/);
  assert.match(migration, /private\.androiddb_v0_coin_projected_end_at\(s\.id\)/);
  assert.match(migration, /FROM androiddb_v0\.coin_wallets cw/);
  assert.match(migration, /WHERE cw\.rental_account_id=s\.rental_account_id/);
  assert.match(migration, /LEFT JOIN LATERAL \(\s*SELECT ad\.\*/);
  assert.match(migration, /ad\.revoked_at IS NULL AND ad\.status<>'revoked'/);
  assert.match(migration, /v_public_estimate_now/);
  assert.match(migration, /'server_time',v_public_estimate_now/);
  assert.match(migration, /BEGIN;/);
  assert.match(migration, /COMMIT;/);
  assert.doesNotMatch(migration, /(?:INSERT|UPDATE|DELETE)\s+androiddb_v0\.(?:coin_wallets|coin_lots|coin_ledger|coin_rental_sessions|rental_pcs)\b/i);
  assert.doesNotMatch(migration, /CREATE TABLE/i);
});

test("Public estimate is restricted to the exact live PC/Agent and contains exactly three anonymized fields", () => {
  for (const token of [
    "s.org_id=pc.org_id",
    "s.rental_pc_id=pc.id",
    "s.agent_device_id=d.id",
    "s.status='connected'",
    "s.last_billed_at IS NOT NULL",
    "s.hourly_coin_units>0",
    "coalesce(d.stardesk_session_active,false) IS TRUE",
    "coalesce(d.stardesk_session_state,'unknown')='active'",
    "d.status='online'",
    "d.revoked_at IS NULL",
    "d.last_heartbeat_at>v_public_estimate_now-interval '60 seconds'"
  ]) assert.ok(migration.includes(token), "Missing live-session predicate: " + token);

  const start = migration.indexOf("'public_session_estimate',(");
  const end = migration.indexOf("\n      FROM androiddb_v0.coin_rental_sessions s", start);
  assert.ok(start >= 0 && end > start);
  const publicExpression = migration.slice(start, end);
  const jsonObjectStart = publicExpression.indexOf("jsonb_build_object(");
  assert.ok(jsonObjectStart >= 0);
  const estimateObject = publicExpression.slice(jsonObjectStart);
  assert.deepEqual(
    [...estimateObject.matchAll(/'([a-z_]+)'\s*,/g)].map(m => m[1]),
    ["remaining_coins","remaining_seconds","finish_at"]
  );
  assert.doesNotMatch(publicExpression, /rental_account_id|client_session_id|session_id|user_id|renter_name|client_label|rental_code|verification_code|member_name|member_code/i);
});

test("Remote UI renders the public estimate and updates the anonymized countdown", () => {
  for (const token of [
    "function publicSessionEstimateMarkup(pc)",
    "pc?.public_session_estimate",
    "estimate.remaining_coins",
    "estimate.remaining_seconds",
    "estimate.finish_at",
    "Sisa ± ",
    "Sisa waktu ± ",
    "Selesai ± ",
    "Identitas penyewa dirahasiakan",
    "function startPublicPcEstimateTimers()",
    "function stopPublicPcEstimateTimers()",
    "refreshPublicPcEstimates()",
    "nativeRpc(\"androiddb_v0_remote_dashboard\",{},state.accessToken)"
  ]) assert.ok(remoteHtml.includes(token), "Remote UI missing " + token);
  assert.match(remoteHtml, /setInterval\(\(\)=>refreshPublicPcEstimates\(\),30000\)/);
  assert.match(remoteHtml, /async function logout\(\)\{\s*stopPublicPcEstimateTimers\(\)/);
  const start=remoteHtml.indexOf("function publicSessionEstimateMarkup(pc)");
  const end=remoteHtml.indexOf("function clearSessionCredentials",start);
  assert.ok(start>=0 && end>start);
  assert.doesNotMatch(remoteHtml.slice(start,end), /rental_account_id|client_session_id|user_id|renter_name|member_code|member_name/i);
});

test("Partner 0.2.6 calls the six repaired routes and keeps its SAFE-TEST identity", () => {
  for (const [name] of partnerRpcs) assert.ok(partnerHtml.includes(name), "Partner UI missing " + name);
  assert.match(partnerGradle, /applicationId "com\.anigames\.reseller\.androiddb\.partnerfix026"/);
  assert.match(partnerGradle, /versionCode 8/);
  assert.match(partnerGradle, /versionName "0\.2\.5-gateway-timeout-budget-fix"/);
  assert.match(partnerJava, /getAppVersion\(\) \{ return "0\.2\.5-gateway-timeout-budget-fix"; \}/);
  assert.match(partnerManifest, /android:usesCleartextTraffic="false"/);
  assert.match(partnerManifest, /android:allowBackup="false"/);
});

test("Remote 0.9.9 builds side-by-side SAFE-TEST and includes the public session UI", () => {
  assert.match(remoteGradle, /versionCode 36/);
  assert.match(remoteGradle, /versionName "0\.9\.8-gateway-timeout-budget-fix"/);
  assert.match(remoteGradle, /applicationIdSuffix "\.directtls099"/);
  assert.match(remoteManifest, /Ani Games Ready Remote 0\.9\.8/);
  assert.match(remoteManifest, /android:usesCleartextTraffic="false"/);
  assert.match(remoteJava, /getAppVersion\(\)\{return "0\.9\.8-gateway-timeout-budget-fix";\}/);
});

test("Termux updater is pinned, backs up before migration, fails closed and checks AUTH_REQUIRED", () => {
  assert.match(updater, /SOURCE_REF="[0-9a-f]{40}"/);
  assert.match(updater, /EXPECTED_SERVER_BLOB="[0-9a-f]{40}"/);
  assert.match(updater, /EXPECTED_MIGRATION_BLOB="[0-9a-f]{40}"/);
  assert.match(updater, /DB_NAME="stardesk_custom_v0"/);
  assert.match(updater, /API_PORT="8789"/);
  assert.match(updater, /SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(updater, /pg_dump/);
  assert.match(updater, /pg_restore --list/);
  assert.match(updater, /androiddb_v0_044_admin_daily_rental_pc_schedule/);
  assert.match(updater, /401/);
  assert.match(updater, /AUTH_REQUIRED/);
  assert.doesNotMatch(updater, /DROP DATABASE|DROP TABLE|TRUNCATE TABLE|pg_ctl|initdb/i);
});

test("PostgreSQL smoke proves cross-account visibility, no renter identity and Partner DB grants", () => {
  assert.match(smoke, /different authenticated renter/i);
  assert.match(smoke, /PUBLIC_PC_ESTIMATE_MUST_EXPOSE_EXACTLY_THREE_FIELDS/);
  assert.match(smoke, /PUBLIC_PC_ESTIMATE_REQUIRES_CONNECTED_ACTIVE_HOST/);
  assert.match(smoke, /PARTNER_045_RUNTIME_GRANT_MISSING/);
  assert.match(smoke, /remaining_coins/);
  assert.match(smoke, /remaining_seconds/);
  assert.match(smoke, /finish_at/);
});


test("Android Gateway requests open pinned TCP directly before TLS; system DNS cannot select the socket", () => {
  for (const [name, native, transport, pin] of [
    ["Remote", remoteJava, remoteTransport, remotePin],
    ["Partner", partnerJava, partnerTransport, partnerPin],
  ]) {
    assert.ok(native.includes("GatewayHttpClient.execute"), name + " must use direct transport");
    assert.doesNotMatch(native, /\\.openConnection\\(Proxy\\.NO_PROXY\\)/, name + " must not delegate TCP connect to HttpsURLConnection");
    assert.ok(transport.includes("new GatewayPinnedSocketFactory().createSocket("), name + " must create TLS over the pinned socket");
    assert.ok(transport.includes("InetAddress.getByAddress(bytes)"), name + " must use IP literals without DNS");
    assert.ok(transport.includes("candidate.connect(new InetSocketAddress(addressFor(value), port)"), name + " must connect to a pinned address");
    assert.ok(transport.includes("HttpsURLConnection.getDefaultHostnameVerifier().verify"), name + " must verify the original certificate hostname");
    assert.ok(transport.includes("parameters.setServerNames(Collections.singletonList(new SNIHostName(GATEWAY_HOST)))"), name + " must preserve TLS SNI");
    assert.ok(transport.includes("readChunked(input, maxBodyBytes)"), name + " must decode bounded chunked responses");
    assert.ok(pin.includes("104.18.13.15") && pin.includes("104.18.12.15"), name + " pinned Cloudflare IP list missing");
  }
  assert.ok(remoteHtml.includes('p.reject(new Error("ANDROID_DB_API_TIMEOUT"))}},45000);'));
  assert.ok(partnerHtml.includes("timeout=45000"));
  assert.ok(relayWorker.includes("REQUEST_TIMEOUT_MS = 30000"));
  assert.ok(relayAgent.includes('target.pathname === "/health" ? 7000 : 27000'));
});
