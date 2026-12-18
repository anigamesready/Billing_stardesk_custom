import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const api = read("backend/android-db/server/server.mjs");
const migration = read("backend/android-db/migrations/044_admin_daily_rental_pc_schedule.sql");
const ui = read("admin-androiddb-v0/app/src/main/assets/index.html");
const gradle = read("admin-androiddb-v0/app/build.gradle");
const manifest = read("admin-androiddb-v0/app/src/main/AndroidManifest.xml");
const native = read("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java");
const smoke = read("tests/admin-daily-rental-044-postgres-smoke.sql");

test("044 migration is strictly additive to 043 native Coin and reuses the live Coin session table", () => {
  assert.match(migration, /STAR_DESK_044_REQUIRES_043_NATIVE_COIN/);
  assert.match(migration, /androiddb_v0_043_admin_reporting_agent_fallback/);
  assert.match(migration, /androiddb_v0_044_admin_daily_rental_pc_schedule/);
  assert.match(migration, /private\.androiddb_v0_coin_projected_end_at\(s\.id\)/);
  assert.match(migration, /FROM androiddb_v0\.coin_rental_sessions/);
  assert.match(migration, /FROM androiddb_v0\.coin_session_billing_events/);
  assert.match(migration, /AT TIME ZONE 'Asia\/Jakarta'/);
  assert.match(migration, /CREATE INDEX IF NOT EXISTS androiddb_v0_coin_sessions_org_requested_idx/);
  assert.match(migration, /CREATE INDEX IF NOT EXISTS androiddb_v0_coin_session_billing_events_created_idx/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION api\.androiddb_v0_admin_pc_schedule\(text\) TO stardesk_v0_runtime/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION api\.androiddb_v0_admin_daily_rental_report/);
  assert.doesNotMatch(migration, /CREATE TABLE\s+(?:IF NOT EXISTS\s+)?androiddb_v0\.(?:coin_rental_sessions|rental_accounts|rental_pcs)/i);
  assert.doesNotMatch(migration, /(?:INSERT|UPDATE|DELETE)\s+androiddb_v0\.(?:coin_wallets|coin_lots|coin_ledger|coin_rental_sessions)\b/i);
  assert.match(migration, /stardesk_session_state,'unknown'\)<>'idle'/);
  assert.match(migration, /coalesce\(max\(x\.total_count\),v_total\)/);
});

test("044 Admin RPCs are allowlisted with authenticated Owner routes and typed arguments", () => {
  const start = api.indexOf("const RPC = {");
  const end = api.indexOf("\n};", start);
  assert.ok(start >= 0 && end > start);
  const map = api.slice(start, end);
  assert.match(map, /androiddb_v0_admin_pc_schedule:\s*\{\s*auth:\s*"admin"/);
  assert.match(map, /api\.androiddb_v0_admin_pc_schedule\(\$1::text\)/);
  assert.match(map, /androiddb_v0_admin_daily_rental_report:\s*\{\s*auth:\s*"admin"/);
  assert.match(map, /api\.androiddb_v0_admin_daily_rental_report\(\$1::text,\$2::date,\$3::date,\$4::integer,\$5::integer\)/);
});

test("Admin dashboard renders every PC status and estimated finish without replacing existing dashboard RPC", () => {
  for (const token of [
    'id="pcScheduleTable"',
    'id="pcScheduleReady"',
    'id="pcScheduleRented"',
    'id="pcScheduleConnecting"',
    'api("androiddb_v0_admin_pc_schedule"',
    "estimated_finish_at",
    "startAdminScheduleTimers",
    "setInterval(function()",
    "updatePcScheduleCountdowns",
    "loadPcSchedule()"
  ]) assert.ok(ui.includes(token), "UI missing " + token);
  assert.match(ui, /api\("androiddb_v0_admin_dashboard"/);
  assert.match(ui, /function scheduleStatusLabel/);
  assert.match(ui, /CHECK_REQUIRED/);
});

test("Daily rental view supports WIB day summary, full session details and pagination", () => {
  for (const token of [
    'id="dailyRentalSummaryTable"',
    'id="dailyRentalSessionTable"',
    'id="dailyRentalMoreButton"',
    "api(\"androiddb_v0_admin_daily_rental_report\"",
    "function loadMoreDailyRentals",
    "period_coin_charged",
    "estimated_finish_at",
    "termination_status",
    "dailyRentalState.rows"
  ]) assert.ok(ui.includes(token), "Daily report UI missing " + token);
});

test("XLSX export includes daily report and PC schedule sheets and keeps export audit", () => {
  for (const token of [
    'name:"Rental Harian"',
    'name:"Detail Sesi Rental"',
    'name:"Jadwal PC"',
    "androiddb_v0_admin_report_export_audit",
    "all_coin_partner_legacy_daily_rental_and_pc_schedule"
  ]) assert.ok(ui.includes(token), "XLSX export missing " + token);
});

test("Admin 0.5.7 rental-delete SAFE-TEST preserves the established Admin release identity", () => {
  assert.ok(gradle.includes('applicationId "com.anigames.billingadmin.coinrp10.fix055"'));
  assert.ok(gradle.includes("versionCode 30"));
  assert.ok(gradle.includes('applicationIdSuffix ".rentaldelete050test"'));
  assert.ok(gradle.includes('versionName "0.5.7-admin-rental-delete-direct-pinned-preview"'));
  assert.ok(manifest.includes('Ani Games Admin Coin + Owner Pro 0.5.7 Rental Delete SAFE-TEST'));
  assert.match(native, /ani-games-db-android-stage-gateway\.anigamesready\.workers\.dev\/stardesk/);
});

test("PostgreSQL smoke covers midnight split, paging, running PC ETA and runtime grants", () => {
  for (const marker of [
    "ADMIN044_DAILY_REPORT_PAGING_FAILED",
    "ADMIN044_CROSS_MIDNIGHT_DAILY_AGGREGATION_FAILED",
    "ADMIN044_PC_SCHEDULE_SUMMARY_FAILED",
    "ADMIN044_PC_SCHEDULE_ESTIMATED_FINISH_FAILED",
    "ADMIN044_RUNTIME_RPC_GRANT_MISSING",
    "PASS: DB044 additive migration"
  ]) assert.ok(smoke.includes(marker), "Smoke test missing " + marker);
});

test("Today's rental status is compact, privacy-safe and backed by the live PC schedule", () => {
  for (const token of [
    'id="dailyRentalPcAvailabilityTable"',
    'id="dailyPcReady"',
    'id="dailyPcRented"',
    'id="dailyPcConnecting"',
    'id="dailyPcUnavailable"',
    'id="dailyPcCoinPerformanceTable"',
    '["Jam Mulai (WIB)","Nama PC","User ID","Coin","Estimasi Selesai (WIB)"]',
    'String(pc.session_status||"").toLowerCase()==="connected"',
    'pc.member_code||"—"',
    "period_coin_charged",
    'formatWibDateInput(new Date())',
    'timeZone:"Asia/Jakarta"'
  ]) assert.ok(ui.includes(token), "Today's rental status UI missing " + token);
  assert.match(ui, /max-height:min\(34vh,310px\)/);
  const start = ui.indexOf("function renderTodayPcRentalStatus");
  const end = ui.indexOf("async function loadTodayPcCoinPerformance", start);
  const activeRenderer = ui.slice(start, end);
  assert.ok(start >= 0 && end > start);
  assert.ok(activeRenderer.includes("pc.member_code"));
  assert.ok(!activeRenderer.includes("pc.member_name"), "Public active-session table must not expose renter names");
  assert.ok(activeRenderer.includes("pc.pc_state"));
});

test("Daily per-PC revenue uses actual daily meter events, not projected coin balance", () => {
  const start = ui.indexOf("async function loadTodayPcCoinPerformance");
  const end = ui.indexOf("function renderDailyRentalReport", start);
  const fn = ui.slice(start, end);
  assert.ok(start >= 0 && end > start);
  assert.ok(fn.includes("androiddb_v0_admin_daily_rental_report"));
  assert.ok(fn.includes("p_from:today,p_to:today"));
  assert.ok(fn.includes("session.period_coin_charged"));
  assert.ok(fn.includes("session.period_seconds"));
  assert.ok(fn.includes("dailyPcCoinPerformanceTable"));
});
