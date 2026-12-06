import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/045_remote_public_pc_session_estimate.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-remote-public-pc-estimate-045.sh");
const html = read("android-client/app/src/main/assets/index.html");
const gradle = read("android-client/app/build.gradle");
const manifest = read("android-client/app/src/main/AndroidManifest.xml");
const java = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java");
const smoke = read("tests/remote-public-pc-estimate-045-postgres-smoke.sql");

test("045 is a DB-044-only additive Remote feature and preserves the Admin 044 schema marker", () => {
  assert.match(migration, /androiddb_v0_044_admin_daily_rental_pc_schedule/);
  assert.match(migration, /ADMIN_DAILY_RENTAL_PC_SCHEDULE_044/);
  assert.match(migration, /REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045/);
  assert.doesNotMatch(migration, /UPDATE\s+private\.stardesk_custom_install_meta\s+SET\s+schema_version/i);
  assert.match(migration, /private\.androiddb_v0_coin_projected_end_at\(s\.id\)/);
  assert.match(migration, /public_session_estimate/);
  assert.doesNotMatch(migration, /UPDATE androiddb_v0\.(coin_wallets|coin_lots|coin_ledger|coin_rental_sessions|rental_pcs)/i);
});

test("Public projection requires the mapped CONNECTED session and ACTIVE host", () => {
  assert.match(migration, /session_row\.status='connected'/);
  assert.match(migration, /d\.id=session_row\.agent_device_id/);
  assert.match(migration, /d\.rental_pc_id=pc\.id/);
  assert.match(migration, /d\.org_id=pc\.org_id/);
  assert.match(migration, /d\.stardesk_session_state,'unknown'\)='active'/);
  assert.match(migration, /l\.expires_at>v_now/);
  assert.match(migration, /session_row\.last_billed_at IS NOT NULL/);
});

test("Public object exposes exactly remaining Coin, seconds and finish timestamp", () => {
  const start = migration.indexOf("RETURN jsonb_build_object(");
  const end = migration.indexOf(");", start);
  const block = migration.slice(start, end);
  for (const field of ["remaining_coins", "remaining_seconds", "finish_at"]) assert.ok(block.includes("'" + field + "'"));
  assert.equal((block.match(/'remaining_coins'|'remaining_seconds'|'finish_at'/g)||[]).length, 3);
  assert.doesNotMatch(block, /user_id|renter|rental_account|client_session|session_id|agent_device|pc_id|name|code/i);
});

test("Dashboard injects the public projection and a matching server clock without changing other RPCs", () => {
  assert.match(migration, /api\.androiddb_v0_remote_dashboard\(text\)/);
  assert.match(migration, /v_public_estimate_now timestamptz := clock_timestamp\(\)/);
  assert.match(migration, /'server_time',v_public_estimate_now/);
  assert.match(migration, /position\\(\\s*'public_session_estimate' IN pg_get_functiondef/);
  assert.doesNotMatch(migration, /position\\(\\s*'public_session_estimate',/);
  assert.match(migration, /ALTER FUNCTION private\.androiddb_v0_public_pc_session_estimate/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION private\.androiddb_v0_coin_projected_end_at\(uuid\)/);
});

test("Remote shows anonymized estimate and polls only the existing authenticated dashboard RPC", () => {
  assert.match(html, /function publicSessionEstimateMarkup\(pc\)/);
  assert.match(html, /pc\?\.public_session_estimate/);
  assert.match(html, /estimate\.remaining_coins/);
  assert.match(html, /estimate\.remaining_seconds/);
  assert.match(html, /estimate\.finish_at/);
  assert.match(html, /Identitas penyewa dirahasiakan/);
  assert.match(html, /Sisa waktu ±/);
  assert.match(html, /Selesai ±/);
  assert.match(html, /nativeRpc\("androiddb_v0_remote_dashboard",\{\},token\)/);
  assert.match(html, /setInterval\(\(\)=>refreshPublicPcEstimates\(\),30000\)/);
  assert.match(html, /function stopPublicPcEstimateTimers\(\)/);
  assert.match(html, /startPublicPcEstimateTimers\(\)/);
  assert.match(html, /async function logout\(\)\{\s*stopPublicPcEstimateTimers\(\)/);
  assert.match(html, /publicPcEstimateClockOffsetMs/);
});

test("SAFE-TEST APK version is isolated from the installed Remote package", () => {
  assert.match(gradle, /versionCode 34/);
  assert.match(gradle, /versionName "0\.9\.7-public-session-estimate-db044"/);
  assert.match(gradle, /applicationIdSuffix "\.safetest"/);
  assert.match(gradle, /versionNameSuffix "-SAFE-TEST"/);
  assert.match(manifest, /0\.9\.7 SAFE-TEST/);
  assert.match(java, /getAppVersion\(\)\{return "0\.9\.7-public-session-estimate-db044";\}/);
});

test("Termux updater is isolated, pinned, backs up and never restarts services", () => {
  assert.match(updater, /DB_NAME="stardesk_custom_v0"/);
  assert.match(updater, /API_PORT="8789"/);
  assert.match(updater, /SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(updater, /MIGRATION_BLOB="[0-9a-f]{40}"/);
  assert.match(updater, /pg_dump/);
  assert.match(updater, /pg_restore --list/);
  assert.doesNotMatch(updater, /sv (restart|down|up) /);
  assert.doesNotMatch(updater, /pg_ctl|initdb|DROP DATABASE|TRUNCATE TABLE/i);
  assert.match(updater, /androiddb_v0_044_admin_daily_rental_pc_schedule/);
  assert.match(updater, /REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045/);
  assert.match(updater, /SERVICE_RUN_FILE/);
});

test("PostgreSQL cross-account fixture verifies privacy and session/host guards", () => {
  for(const token of [
    "REMOTE045_OTHER_RENTER_SEES_ESTIMATE",
    "REMOTE045_ONLY_THREE_PUBLIC_FIELDS",
    "REMOTE045_REQUESTED_SESSION_HAS_NO_ESTIMATE",
    "REMOTE045_UNKNOWN_HOST_HAS_NO_ESTIMATE",
    "PASS: DB 044 public Coin/time estimate privacy regression"
  ]) assert.ok(smoke.includes(token));
});


test("0.9.7 keeps the 0.9.6 login, session, top-up, tariff and history UX", () => {
  for (const token of [
    'id="login"',
    'id="sessionModal"',
    'id="tab-topup"',
    'id="tab-rates"',
    'id="tab-history"',
    "persistRememberedUserId",
    "androiddb_v0_remote_login",
    "androiddb_v0_remote_coin_create_topup",
    "androiddb_v0_remote_coin_history",
    "stopReservationCountdown",
    "remote-login-full-artwork.png"
  ]) assert.ok(html.includes(token), "Remote 0.9.6 baseline feature missing: " + token);
});

test("Displayed Coin remains server/FIFO authoritative while finish countdown follows server time", () => {
  const start=html.indexOf("function publicSessionEstimateMarkup(pc)");
  const end=html.indexOf("function clearSessionCredentials()",start);
  const renderer=html.slice(start,end);
  assert.ok(start>=0&&end>start);
  assert.match(renderer,/const remainingCoins=Number\(estimate\.remaining_coins\)/);
  assert.match(renderer,/finishAtMs-publicNow/);
  assert.match(renderer,/timeZone:"Asia\/Jakarta"/);
  assert.doesNotMatch(renderer,/hourlyCoins|elapsedHours/);
  assert.match(html,/publicPcEstimateGeneration/);
  assert.match(html,/generation!==publicPcEstimateGeneration/);
});
