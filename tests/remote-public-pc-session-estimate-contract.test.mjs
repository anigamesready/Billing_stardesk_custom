import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/037_public_pc_session_estimate.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-public-pc-session-estimate-037.sh");
const html = read("android-client/app/src/main/assets/index.html");
const gradle = read("android-client/app/build.gradle");
const manifest = read("android-client/app/src/main/AndroidManifest.xml");
const java = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java");
const smoke = read("tests/stardesk-e2e-037-public-pc-session-estimate-postgres-smoke.sql");

test("Migration is additive, locked to native Coin 036, and does not reprice or rebill", () => {
  assert.match(migration, /androiddb_v0_036_coin_native_rp10/);
  assert.match(migration, /coin_scale=1 AND coin_price_rupiah=10/);
  assert.match(migration, /CREATE OR REPLACE|pg_get_functiondef/);
  assert.match(migration, /EXECUTE v_rewritten/);
  assert.doesNotMatch(migration, /UPDATE androiddb_v0\.(coin_wallets|coin_lots|coin_ledger|coin_rental_sessions|rental_pcs)/);
  assert.match(migration, /BEGIN;/);
  assert.match(migration, /COMMIT;/);
});

test("Public estimate requires same-org PC, exact Agent, CONNECTED session and ACTIVE host", () => {
  assert.match(migration, /s\.org_id=pc\.org_id/);
  assert.match(migration, /s\.rental_pc_id=pc\.id/);
  assert.match(migration, /s\.agent_device_id=d\.id/);
  assert.match(migration, /s\.status='connected'/);
  assert.match(migration, /coalesce\(d\.stardesk_session_state,'unknown'\)='active'/);
  assert.match(migration, /l\.expires_at>v_public_estimate_now/);
  assert.match(migration, /s\.last_billed_at IS NOT NULL/);
});

test("The public estimate JSON object contains only Coin, seconds and finish time", () => {
  const start = migration.indexOf("'public_session_estimate',(");
  const end = migration.indexOf("\n      FROM androiddb_v0.coin_rental_sessions s", start);
  assert.ok(start >= 0 && end > start);
  const expression = migration.slice(start, end);
  for (const key of ["remaining_coins", "remaining_seconds", "finish_at"]) {
    assert.ok(expression.includes("'" + key + "'"), "missing public field: " + key);
  }
  assert.equal((expression.match(/'remaining_coins'|'remaining_seconds'|'finish_at'/g) || []).length, 3);
  assert.doesNotMatch(expression, /rental_account_id|client_session_id|session_id|user_id|renter_name|client_label|rental_code|verification_code/i);
});

test("Remote UI shows anonymized estimates on connected PC cards, not renter identities", () => {
  assert.match(html, /function publicSessionEstimateMarkup\(pc\)/);
  assert.match(html, /pc\?\.public_session_estimate/);
  assert.match(html, /estimate\.remaining_coins/);
  assert.match(html, /estimate\.remaining_seconds/);
  assert.match(html, /estimate\.finish_at/);
  assert.match(html, /Sisa ± .*AniCoin/);
  assert.match(html, /Sisa waktu ±/);
  assert.match(html, /Identitas penyewa dirahasiakan/);
  assert.match(html, /setInterval\(\(\)=>refreshPublicPcEstimates\(\),30000\)/);
  assert.match(html, /renderPCs\(\);\s*\},1000\)/);
  assert.match(html, /const estimate=connected/);
  assert.doesNotMatch(html.slice(html.indexOf("function publicSessionEstimateMarkup"), html.indexOf("function clearSessionCredentials")),
    /rental_account_id|rentalCode|client_label|renter_name|user_id/i);
});

test("Polling only reads the existing Remote dashboard and cleans up after logout", () => {
  assert.match(html, /nativeRpc\("androiddb_v0_remote_dashboard",\{\},state\.accessToken\)/);
  assert.match(html, /function startPublicPcEstimateTimers\(\)/);
  assert.match(html, /function stopPublicPcEstimateTimers\(\)/);
  assert.match(html, /startPublicPcEstimateTimers\(\)/);
  assert.match(html, /async function logout\(\)\{\s*stopPublicPcEstimateTimers\(\)/);
  assert.match(html, /publicPcEstimateServerTimeMs/);
  assert.match(html, /publicPcEstimateClockOffsetMs/);
});

test("Termux updater is pinned, backs up, fails closed, and leaves running services untouched", () => {
  assert.match(updater, /DB_NAME="stardesk_custom_v0"/);
  assert.match(updater, /API_PORT="8789"/);
  assert.match(updater, /SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(updater, /MIGRATION_BLOB="[0-9a-f]{40}"/);
  assert.match(updater, /pg_dump/);
  assert.match(updater, /pg_restore --list/);
  assert.match(updater, /androiddb_v0_036_coin_native_rp10/);
  assert.doesNotMatch(updater, /sv (restart|down|up) /);
  assert.doesNotMatch(updater, /pg_ctl|initdb|DROP DATABASE|TRUNCATE TABLE/i);
});

test("Public PC cross-account regression fixture checks privacy and suppresses unconfirmed sessions", () => {
  assert.match(smoke, /different authenticated renter/i);
  assert.match(smoke, /PUBLIC_PC_ESTIMATE_MUST_EXPOSE_EXACTLY_THREE_FIELDS/);
  assert.match(smoke, /PUBLIC_PC_ESTIMATE_SHOULD_NOT_APPEAR_FOR_REQUESTED_SESSION/);
  assert.match(smoke, /PUBLIC_PC_ESTIMATE_SHOULD_NOT_APPEAR_WHEN_HOST_STATE_UNKNOWN/);
});

test("Build identity is 0.9.6 SAFE-TEST with cleartext disabled", () => {
  assert.match(gradle, /versionCode 33/);
  assert.match(gradle, /versionName "0\.9\.6-public-pc-session-estimate"/);
  assert.match(gradle, /applicationIdSuffix "\.safetest"/);
  assert.match(manifest, /Ani Games Ready Remote 0\.9\.6/);
  assert.match(manifest, /android:usesCleartextTraffic="false"/);
  assert.match(java, /getAppVersion\(\)\{return "0\.9\.6-public-pc-session-estimate";\}/);
});
