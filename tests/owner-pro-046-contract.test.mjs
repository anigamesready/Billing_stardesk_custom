import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const api = read("backend/android-db/server/server.mjs");
const migration = read("backend/android-db/migrations/046_owner_pro_pc_revenue_claims.sql");
const meterMigration = read("backend/android-db/migrations/047_coin_meter_total_lots_fifo_projection.sql");
const partnerMigration = read("backend/android-db/migrations/041_partner_admin_reporting_recovery.sql");
const coinCharge = read("backend/android-db/migrations/031_stardesk_invite_coin_sessions.sql");
const ownerHtml = read("owner-android/app/src/main/assets/index.html");
const ownerGradle = read("owner-android/app/build.gradle");
const ownerManifest = read("owner-android/app/src/main/AndroidManifest.xml");
const ownerJava = read("owner-android/app/src/main/java/com/anigamesready/owner/MainActivity.java");
const ownerTransport = read("owner-android/app/src/main/java/com/anigamesready/owner/GatewayHttpClient.java");
const adminHtml = read("admin-androiddb-v0/app/src/main/assets/index.html");
const fifoSmoke = read("tests/owner-pro-046-postgres-smoke.sql");

const ownerRoutes = [
  ["androiddb_v0_owner_context", "api.androiddb_v0_owner_context($1::text)", "billing"],
  ["androiddb_v0_owner_pc_list", "api.androiddb_v0_owner_pc_list($1::text)", "billing"],
  ["androiddb_v0_owner_active_sessions", "api.androiddb_v0_owner_active_sessions($1::text)", "billing"],
  ["androiddb_v0_owner_reports", "api.androiddb_v0_owner_reports($1::text,$2::timestamptz,$3::timestamptz)", "billing"],
  ["androiddb_v0_owner_history", "api.androiddb_v0_owner_history($1::text,$2::integer)", "billing"],
  ["androiddb_v0_owner_claim_create", "api.androiddb_v0_owner_claim_create($1::text,$2::bigint,$3::text,$4::text)", "billing"]
];
const adminRoutes = [
  ["androiddb_v0_admin_owner_directory", "api.androiddb_v0_admin_owner_directory($1::text)"],
  ["androiddb_v0_admin_owner_fee_get", "api.androiddb_v0_admin_owner_fee_get($1::text)"],
  ["androiddb_v0_admin_owner_fee_set", "api.androiddb_v0_admin_owner_fee_set($1::text,$2::numeric,$3::numeric,$4::numeric,$5::bigint)"],
  ["androiddb_v0_admin_owner_assign_pc", "api.androiddb_v0_admin_owner_assign_pc($1::text,$2::uuid,$3::uuid,$4::text)"],
  ["androiddb_v0_admin_owner_unassign_pc", "api.androiddb_v0_admin_owner_unassign_pc($1::text,$2::uuid,$3::text)"],
  ["androiddb_v0_admin_owner_claims", "api.androiddb_v0_admin_owner_claims($1::text,$2::integer)"],
  ["androiddb_v0_admin_owner_claim_action", "api.androiddb_v0_admin_owner_claim_action($1::text,$2::uuid,$3::text,$4::text,$5::text)"]
];

test("Owner Pro migration is additive and requires the isolated native-Coin DB044/045 baseline", () => {
  assert.match(migration, /OWNER_PRO_046_REQUIRES_DB044_NATIVE_COIN/);
  assert.match(migration, /androiddb_v0_044_admin_daily_rental_pc_schedule/);
  assert.match(migration, /REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045/);
  assert.match(migration, /coin_scale\s*<>\s*1|v_scale<>1/);
  assert.match(migration, /v_price<>10/);
  assert.doesNotMatch(migration, /SET schema_version=/);
  const feeSeedStart = migration.indexOf("INSERT INTO androiddb_v0.owner_fee_policies(");
  const feeSeedEnd = migration.indexOf("CREATE TABLE IF NOT EXISTS androiddb_v0.owner_pc_revenue_ledger", feeSeedStart);
  const feeSeed = migration.slice(feeSeedStart, feeSeedEnd);
  assert.ok(feeSeed.includes("SELECT DISTINCT owner_org_id"));
  assert.ok(feeSeed.includes("now()"));
  assert.ok(feeSeed.includes("ON CONFLICT (owner_org_id) WHERE active_to IS NULL DO NOTHING"));
  assert.ok(fifoSmoke.includes("OWNER046_ONE_ACTIVE_FEE_POLICY_PER_OWNER_FAILED"));
  assert.doesNotMatch(migration, /(?:INSERT|UPDATE|DELETE)\s+androiddb_v0\.(?:coin_wallets|coin_lots|coin_ledger|coin_rental_sessions)\b/i);
  for (const table of ["owner_pc_assignments","owner_fee_policies","owner_pc_revenue_ledger","owner_claim_requests","owner_audit_events"])
    assert.match(migration, new RegExp("CREATE TABLE IF NOT EXISTS androiddb_v0\\."+table));
});

test("Owner claims and referral Partner claims are separate, and each billing event posts once", () => {
  assert.match(migration, /owner_claim_requests/);
  assert.match(partnerMigration, /CREATE TABLE IF NOT EXISTS androiddb_v0\.partner_claim_requests/);
  assert.match(migration, /source_billing_event_id uuid NOT NULL UNIQUE/);
  assert.match(migration, /AFTER INSERT ON androiddb_v0\.coin_session_billing_events/);
  assert.match(migration, /ON CONFLICT\(source_billing_event_id\) DO NOTHING/);
  assert.match(migration, /available_at/);
  assert.match(migration, /hold_hours/);
  assert.match(migration, /FOR UPDATE/);
});

test("Owner APIs authenticate as Partner and Admin Owner APIs authenticate as Admin", () => {
  const start=api.indexOf("const RPC = {");
  const end=api.indexOf("\n};",start);
  assert.ok(start>=0 && end>start);
  const map=api.slice(start,end);
  for(const [name,sql,auth] of ownerRoutes){
    const at=map.indexOf(name+":");
    assert.ok(at>=0,"Missing "+name);
    const line=map.slice(at,map.indexOf("\n",at));
    assert.match(line,new RegExp('auth:\\s*"'+auth+'"'));
    assert.ok(line.includes(sql),"Wrong signature for "+name);
  }
  for(const [name,sql] of adminRoutes){
    const at=map.indexOf(name+":");
    assert.ok(at>=0,"Missing "+name);
    const line=map.slice(at,map.indexOf("\n",at));
    assert.match(line,/auth:\s*"admin"/);
    assert.ok(line.includes(sql),"Wrong signature for "+name);
  }
});

test("Admin Owner Pro menu has Partner selection, PC assignment, fee config and separate Partner Pro claim queue", () => {
  for(const token of [
    'data-tab="ownerpro"',
    'id="ownerPartnerSelect"',
    'id="ownerPcSelect"',
    'id="ownerFeeTotal"',
    'id="ownerFeePartner"',
    'id="ownerFeeAdmin"',
    'id="ownerClaimsList"',
    'androiddb_v0_admin_owner_assign_pc',
    'androiddb_v0_admin_owner_fee_set',
    'androiddb_v0_admin_owner_claim_action',
    "ownerpro:loadOwnerPro"
  ]) assert.ok(adminHtml.includes(token),"Admin UI missing "+token);
  assert.match(adminHtml,/Partner Pro • Claim Pendapatan PC/);
  assert.match(adminHtml,/Partner & Referral/);
});

test("Owner app uses the existing Partner login but only exposes scoped Owner Pro UI/RPCs", () => {
  for(const token of [
    'callApi("billing_login"',
    'callApi("billing_context"',
    'auth.role!=="PARTNER_ADMIN"',
    'callApi("androiddb_v0_owner_context"',
    'androiddb_v0_owner_pc_list',
    'androiddb_v0_owner_active_sessions',
    'androiddb_v0_owner_reports',
    'androiddb_v0_owner_history',
    'androiddb_v0_owner_claim_create',
    'id="nav-home"',
    'id="nav-pcs"',
    'id="nav-live"',
    'id="nav-report"',
    'id="nav-claim"',
    'id="nav-account"',
    "top_pcs",
    "top_users",
    "masked_user",
    "available_claim_rp"
  ]) assert.ok(ownerHtml.includes(token),"Owner app missing "+token);
  assert.doesNotMatch(ownerHtml,/androiddb_v0_partner_claim_create|androiddb_v0_partner_register_client/);
  assert.match(ownerHtml,/Fee total .*Partner .*% \+ Admin .*%/);
  assert.match(ownerHtml,/OWNER PORTAL • PARTNER PRO/);
});

test("Owner build is a separate side-by-side secure APK identity", () => {
  assert.match(ownerGradle,/applicationId "com\.anigames\.owner\.androiddb\.ownerpro"/);
  assert.match(ownerGradle,/applicationIdSuffix "\.power049test"/);
  assert.match(ownerGradle,/versionCode 3/);
  assert.match(ownerGradle,/versionName "0\.1\.2-owner-pro-direct-pinned-preview"/);
  assert.match(ownerManifest,/android:usesCleartextTraffic="false"/);
  assert.match(ownerManifest,/android:allowBackup="false"/);
  assert.match(ownerJava,/ani_ownerpro_androiddb_tokens_v1/);
  assert.match(ownerJava,/GatewayHttpClient\.execute/);
  assert.match(ownerTransport,/new GatewayPinnedSocketFactory\(\)\.createSocket\(/);
  assert.match(ownerJava,/AniOwner/);
});

test("FIFO regression covers combined 500 + 2000 Coin ETA and oldest-first debit", () => {
  for(const token of [
    "original_coins=500",
    "2000,2000",
    "2500/700",
    "OWNER046_MULTI_LOT_TOTAL_ETA_FAILED",
    "OWNER046_FIFO_DEBIT_FAILED",
    "v_first_remaining<>0",
    "v_second_remaining-1800",
    "OWNER046_REVENUE_SPLIT_OR_HOLD_FAILED",
    "OWNER046_CLAIM_DOMAIN_NOT_SEPARATE"
  ]) assert.ok(fifoSmoke.includes(token),"FIFO smoke missing "+token);
  assert.match(fifoSmoke,/charged_coin_units/);
  assert.match(coinCharge,/ORDER BY expires_at,created_at,id/);
  assert.match(coinCharge,/v_left:=v_charge/);
  assert.match(coinCharge,/v_taken:=least\(lot_row\.remaining_coins,v_left\)/);
});


test("DB047 continues ETA through every valid lot while preserving expiry-aware FIFO", () => {
  const start=meterMigration.indexOf("CREATE OR REPLACE FUNCTION private.androiddb_v0_coin_projected_end_at");
  const end=meterMigration.indexOf("$function$;",start);
  const helper=meterMigration.slice(start,end);
  assert.ok(start>=0 && end>start);
  assert.match(helper,/sum\(l\.remaining_coins\)/);
  assert.match(helper,/ORDER BY l\.expires_at,l\.created_at,l\.id/);
  assert.match(helper,/v_cursor:=v_cursor\+/);
  assert.match(helper,/CONTINUE into the next lot/);
  assert.doesNotMatch(helper,/RETURN v_cursor\+/);
  assert.match(meterMigration,/COIN_METER_047_POSTFLIGHT_FAILED/);
});
