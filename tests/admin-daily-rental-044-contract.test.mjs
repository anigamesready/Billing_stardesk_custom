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
const transport = read("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/GatewayHttpClient.java");
const pin = read("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/GatewayPinnedSocketFactory.java");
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

test("Daily rental view shows WIB summary and a compact current-day PC availability table", () => {
  for (const token of [
    'id="dailyRentalSummaryTable"',
    'id="dailyRentalSessionTable"',
    'id="dailyRentalMoreButton"',
    'id="dailyPcStatusMeta"',
    'id="dailyPcCoinPerformanceTable"',
    'id="dailyPcCoinPerformanceMeta"',
    "api(\"androiddb_v0_admin_daily_rental_report\"",
    "function loadTodayPcStatusAndRevenue",
    "function renderTodayPcStatus",
    "function renderDailyPcCoinPerformance",
    "function isoWibDate",
    "period_coin_charged",
    "estimated_finish_at",
    "dailyRentalState.rows"
  ]) assert.ok(ui.includes(token), "Daily report UI missing " + token);
  assert.match(ui, /\["Jam","Nama PC","User ID","Coin","Estimasi selesai","Ketersediaan"\]/);
});

test("Current-day public PC status table does not display renter names or identity labels", () => {
  const match = ui.match(/function renderTodayPcStatus\(data\)\{([\s\S]*?)\n\}/);
  assert.ok(match, "current-day PC status renderer missing");
  assert.match(match[1], /pc\.member_code/);
  assert.doesNotMatch(match[1], /member_name|client_label|Nama Member/);
});

test("All long report tables use bounded internal scrolling and unbroken cell labels", () => {
  assert.match(ui, /\.report-table-wrap\{[^}]*max-height:280px[^}]*overflow:auto/s);
  assert.match(ui, /white-space:nowrap;overflow-wrap:normal;word-break:normal/);
  assert.match(ui, /#dailyRentalSessionTable \.report-table\{min-width:650px\}/);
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

test("Admin 0.5.5 direct-pinned-TLS preview keeps daily PC status and uses a side-by-side package", () => {
  assert.ok(gradle.includes('applicationId "com.anigames.billingadmin.coinrp10.fix055"'));
  assert.ok(gradle.includes("versionCode 28"));
  assert.ok(gradle.includes('versionName "0.5.5-direct-pinned-gateway-preview"'));
  assert.ok(manifest.includes('Ani Games Admin Coin + Partner 0.5.5 Direct TLS Preview'));
  assert.match(native, /ani-games-db-android-stage-gateway\.anigamesready\.workers\.dev\/stardesk/);
  assert.ok(native.includes("GatewayHttpClient.execute"));
  assert.ok(!native.includes("openConnection(Proxy.NO_PROXY)"));
  assert.ok(transport.includes("new GatewayPinnedSocketFactory().createSocket("));
  assert.ok(transport.includes("InetAddress.getByAddress(bytes)"));
  assert.ok(transport.includes("candidate.connect(new InetSocketAddress(addressFor(value), port)"));
  assert.ok(transport.includes("HttpsURLConnection.getDefaultHostnameVerifier().verify"));
  assert.ok(transport.includes("parameters.setServerNames(Collections.singletonList(new SNIHostName(GATEWAY_HOST)))"));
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
