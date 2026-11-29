import fs from "node:fs";
import vm from "node:vm";
import assert from "node:assert/strict";

const files = {
  resellerHtml: "reseller-android/app/src/main/assets/index.html",
  adminHtml: "admin-androiddb-v0/app/src/main/assets/index.html",
  adminJava: "admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java",
  resellerJava: "reseller-android/app/src/main/java/com/anigamesready/reseller/MainActivity.java",
  server: "backend/android-db/server/server.mjs",
  migration: "backend/android-db/migrations/037_reseller_admin_reporting.sql",
  legacyAdminRpcs: "backend/android-db/migrations/009_admin_business_routines.sql",
  termuxInstaller: "backend/android-db/termux/install-stardesk-custom-v037-onecopy.sh"
};
const text = Object.fromEntries(Object.entries(files).map(([k,p]) => [k,fs.readFileSync(p,"utf8")]));

function checkInlineScripts(label, html) {
  const scripts = [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)];
  assert.ok(scripts.length > 0, label + ": no inline script found");
  for (let i=0;i<scripts.length;i++) {
    new vm.Script(scripts[i][1], { filename: label + "-inline-" + i + ".js" });
  }
}

checkInlineScripts("reseller", text.resellerHtml);
checkInlineScripts("admin", text.adminHtml);

for (const route of [
  "androiddb_v0_reseller_context",
  "androiddb_v0_reseller_create_member",
  "androiddb_v0_reseller_create_stock_order",
  "androiddb_v0_reseller_sell_coin",
  "androiddb_v0_reseller_claim_create",
  "create_reseller","dashboard_billing_user","dashboard_billing_users",
  "androiddb_v0_admin_reseller_profiles",
  "androiddb_v0_admin_reporting_summary",
  "androiddb_v0_admin_reporting_rows",
  "androiddb_v0_admin_report_export_audit"
]) {
  assert.ok(text.server.includes(route), "missing API route " + route);
assert.ok(text.server.includes("create_reseller:"));
assert.ok(text.server.includes("dashboard_billing_user:"));
assert.ok(text.legacyAdminRpcs.includes("FUNCTION api.create_reseller(p_session_token text,p_name text,p_slug text)"));
assert.ok(text.legacyAdminRpcs.includes("FUNCTION api.dashboard_billing_user(p_session_token text,p_action text,p_username text"));

}
assert.ok(text.resellerHtml.includes("billing_login"));
assert.ok(text.resellerJava.includes("AndroidKeyStore"));
assert.ok(text.resellerHtml.includes("androiddb_v0_reseller_sell_coin"));
assert.ok(text.adminHtml.includes("exportCoinReportXlsx"));
assert.ok(text.adminHtml.includes("Komisi Referral Reseller"));
assert.ok(text.adminHtml.includes("Rekonsiliasi"));
assert.ok(text.adminHtml.includes('id="billingUserOrg"'));
assert.ok(text.adminHtml.includes("loadBillingUserOrgOptions"));
assert.ok(text.adminHtml.includes("p_org_id:selectedOrg"));
assert.ok(text.adminHtml.includes("api(\"create_reseller\""));
assert.ok(text.adminHtml.includes('p_org_id:selectedOrg'));
assert.ok(text.adminHtml.includes("loadBillingUserOrgOptions"));

assert.ok(text.adminHtml.includes("data-kind=\"") && text.adminHtml.includes("kind:\"reseller\""));

assert.ok(text.migration.includes("p_sheet='reseller_commissions'"));
assert.ok(text.migration.includes("FILTER(WHERE payment_method='qris_static')"));
assert.ok(text.adminJava.includes("ACTION_CREATE_DOCUMENT"));
assert.ok(text.adminJava.includes("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"));
assert.ok(text.adminJava.includes("__adminV0ExportResult") || text.adminJava.includes("deliverExportResult"));
assert.ok(!text.migration.includes("REVOKE ALL ON ALL TABLES IN SCHEMA androiddb_v0"));
assert.ok(text.migration.includes("pg_advisory_xact_lock(hashtextextended(a.org_id::text,0))"));
assert.ok(text.migration.includes("payment_method='qris_static'"));
assert.ok(text.migration.includes("'reseller_stock'"));
assert.ok(text.migration.includes("p_offset integer DEFAULT 0"));
const installer = text.termuxInstaller;
assert.ok(installer.startsWith("#!/data/data/com.termux/files/usr/bin/bash"));
for (const marker of [
  "stardesk_custom_v0",
  "stardesk_v0_owner",
  "stardesk_v0_runtime",
  "stardesk_v0_login",
  "androiddb_v0_031_stardesk_coin_sessions",
  "androiddb_v0_036_coin_native_rp10",
  "androiddb_v0_037_reseller_admin_reporting",
  "032_stardesk_host_state_recovery.sql",
  "033_remote_session_reservation_recovery.sql",
  "034_anicoin_rp10.sql",
  "035_admin_unified_agent_tariff.sql",
  "036_native_coin_rp10.sql",
  "037_reseller_admin_reporting.sql",
  "pg_dump",
  "pg_restore --list",
  "androiddb_v0_admin_report_export_audit"
]) assert.ok(installer.includes(marker), "Termux installer missing contract: "+marker);
assert.ok(!/sv (?:up|down|restart) postgres/.test(installer), "installer must not control PostgreSQL service");
assert.ok(!installer.includes("ani_games_ready_stage"), "installer must not point at legacy database");
assert.ok(installer.includes("8789") && installer.includes("stardesk-custom-v0-api"));


console.log("PASS: Reseller/Admin UI scripts parse, API routes and XLSX native bridge are present, and migration safety contracts are present.");
