import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration060 = readFileSync("backend/android-db/migrations/060_remote_pc_inventory_active_agent.sql", "utf8");
const migration062 = readFileSync("backend/android-db/migrations/062_partner_manual_rate_privacy.sql", "utf8");
const migration063 = readFileSync("backend/android-db/migrations/063_coin_expiry_policy_settings.sql", "utf8");
const updater = readFileSync("backend/android-db/termux/upgrade-stardesk-db-unified-058-062.sh", "utf8");
const updater063 = readFileSync("backend/android-db/termux/upgrade-stardesk-db063-coin-expiry.sh", "utf8");
const api = readFileSync("backend/android-db/server/server.mjs", "utf8");
const admin = readFileSync("admin-androiddb-v0/app/src/main/assets/index.html", "utf8");
const partner = readFileSync("reseller-android/app/src/main/assets/index.html", "utf8");
const remoteApk = readFileSync("android-client/app/src/main/assets/index.html", "utf8");
const webRemote = readFileSync("web-remote/index.html", "utf8");
const integration = readFileSync("tests/db-unified-059-061-integration.sql", "utf8");

test("DB060 returns one valid Agent only for Owner-enabled PCs", () => {
  assert.match(migration060, /JOIN LATERAL/);
  assert.match(migration060, /v_old_direct/);
  assert.match(migration060, /LEFT JOIN androiddb_v0\.agent_devices d/);
  assert.match(migration060, /v_old_lateral/);
  assert.match(migration060, /ad\.revoked_at IS NULL/);
  assert.match(migration060, /ad\.status IS DISTINCT FROM 'revoked'/);
  assert.match(migration060, /LIMIT 1/);
  assert.match(migration060, /ON pc\.enabled IS TRUE/);
  assert.match(migration060, /v_old_applied/);
  assert.match(migration060, /REMOTE_PC_INVENTORY_060/);
  assert.doesNotMatch(migration060, /DELETE FROM androiddb_v0\.(rental_pcs|agent_devices)/i);
});

test("Remote APK and web hide inactive PC records, deduplicate stable IDs and preserve offline WoL", () => {
  for (const html of [remoteApk,webRemote]) {
    assert.match(html,/function filterPublicPcInventory\(rows\)/);
    assert.match(html,/const seen=new Set\(\)/);
    assert.match(html,/p\.remote_play_enabled===false/);
    assert.match(html,/p\.host_permission_enabled===false/);
    assert.match(html,/PC_DISABLED/);
    assert.match(html,/AGENT_REVOKED/);
    assert.match(html,/AGENT_NOT_PAIRED/);
    assert.match(html,/offline-pc-group/);
    assert.match(html,/Buka untuk POWER ON/);
    assert.ok(
      /const nextHosts=filterPublicPcInventory[\s\S]*?state\.hosts=nextHosts/.test(html)
        || /state\.hosts=filterPublicPcInventory/.test(html),
      "PC inventory filtering must remain in place for Android and Web clients"
    );
  }
});

test("DB062 creates Partner-specific future-only rates and preserves historical commission snapshots", () => {
  assert.match(migration062, /ADD COLUMN IF NOT EXISTS commission_rate_percent numeric\(5,2\) NOT NULL DEFAULT 10/);
  assert.match(migration062, /androiddb_v0_admin_partner_set_commission_rate/);
  assert.match(migration062, /p_rate_percent<0 OR p_rate_percent>100/);
  assert.match(migration062, /effective_for_new_topups_only/);
  assert.match(migration062, /historical_ledger_unchanged/);
  assert.match(migration062, /v_commission:=round\(NEW\.amount_rupiah::numeric\*v_rate\/100\)::bigint/);
  assert.match(migration062, /NEW\.amount_rupiah,v_rate,v_commission/);
  assert.doesNotMatch(migration062, /UPDATE androiddb_v0\.partner_commission_ledger/i);
});

test("Partner portal never receives or renders aggregate turnover; per-member display is capped at five", () => {
  assert.match(migration062, /topup_volume_rp/);
  assert.ok(migration062.includes("least(5,count(*)::integer)"));
  assert.match(migration062, /c\.topup_no BETWEEN 1 AND 5/);
  assert.doesNotMatch(partner, /topup_volume_rp|statVolume|Omzet referral/i);
  assert.match(partner, /Math\.min\(5,number\(m\.approved_topup_count\)\)/);
});

test("Admin keeps the full top-up reporting query and can set each Partner's rate", () => {
  assert.match(migration062, /ranked_owner_partner_topups/);
  assert.match(migration062, /new_admin_all_topups/);
  assert.match(migration062, /androiddb_v0_admin_partner_reporting_summary/);
  assert.match(api, /androiddb_v0_admin_partner_set_commission_rate:/);
  assert.match(admin, /id="partnerCommissionRate"/);
  assert.match(admin, /savePartnerCommissionRate/);
  assert.match(admin, /effective for new top-ups|top-up berikutnya|Tarif baru hanya berlaku untuk top-up berikutnya/);
});

test("Unified Termux updater is audit-first, pinned, backed up, and does not restart unrelated services", () => {
  for (const marker of [
    "--audit", "--apply", "--activate-api", "MIGRATION_060_BLOB", "MIGRATION_062_BLOB",
    "APPLY-DB-UNIFIED-058-062", "pg_dump", "pg_restore --list",
    "PC_INVENTORY_AUDIT", "same_windows_name_multi_pc", "API_PREVIOUS_058_061_BLOB",
    "stardesk-custom-v0-api"
  ]) assert.ok(updater.includes(marker), `missing updater guard: ${marker}`);
  assert.match(updater, /REMOTE_PC_060_APPLIED="\$\(\s*psql_admin[\s\S]*?FROM androiddb_v0\.agent_devices ad/);
  assert.match(updater, /OLD_PC_JOIN="\$\(\s*psql_admin[\s\S]*?LEFT JOIN androiddb_v0\.agent_devices d ON d\.rental_pc_id=pc\.id AND d\.org_id=pc\.org_id/);
  assert.match(updater, /SELECT\s+position\('public_session_estimate'/);
  assert.doesNotMatch(updater, /SELECT\s+AND\s+position\('JOIN LATERAL/);
  assert.ok(updater.includes('SOURCE_REF="59576ed34d4cccb86191b944272fe6c9ed7e1772"'));
  assert.ok(updater.includes('MIGRATION_060_BLOB="f7b693a2931bb97713c4abb7e69c050c223cd33c"'));
  assert.ok(updater.includes("same_display_name_multi_pc"));
  assert.ok(updater.includes('API_SOURCE_MODE="PRESERVE_CUSTOM"'));
  assert.ok(updater.includes("assert_custom_api_routes_match_pinned"));
  assert.ok(updater.includes('API_ACTIVATION_MODE="PRESERVE_CUSTOM"'));
  assert.ok(updater.includes("API custom lokal dipertahankan utuh"));
  assert.ok(updater.includes("PENDING_STOP_DETAIL"));
  assert.doesNotMatch(updater, /sv" restart postgresql|sv" restart ani-games-stardesk-relay-agent|sv" restart ani-games-wol-relay/);
});

test("PostgreSQL integration installs both new migrations after the complete DB058–061 bundle", () => {
  assert.match(integration, /060_remote_pc_inventory_active_agent\.sql/);
  assert.match(integration, /062_partner_manual_rate_privacy\.sql/);
  assert.match(integration, /DB060 PC inventory/);
  assert.match(integration, /DB062 per-Partner commission rate and Partner-only top-up privacy/);
});


test("DB063 exposes editable nominal-based Coin expiry tiers with a strict 28-day ceiling", () => {
  for (const token of [
    "day_5000 smallint NOT NULL DEFAULT 3",
    "day_10000 smallint NOT NULL DEFAULT 5",
    "day_20000 smallint NOT NULL DEFAULT 7",
    "day_30000 smallint NOT NULL DEFAULT 15",
    "day_40000 smallint NOT NULL DEFAULT 21",
    "day_over_40000 smallint NOT NULL DEFAULT 28",
    "max_days smallint NOT NULL DEFAULT 28",
    "COIN_EXPIRY_POLICY_INVALID_DAYS",
    "COIN_EXPIRY_POLICY_063_OWNER_SCHEMA_MISSING",
    "COIN_EXPIRY_POLICY_INVALID_ORDER",
    "existing_orders_and_lots_unchanged",
    "STAR_DESK_COIN_EXPIRY_POLICY_TOPUP_063",
    "'idempotent',NOT v_order_inserted",
  ]) assert.ok(migration063.includes(token), "DB063 contract missing: " + token);
  assert.match(migration063, /WHEN p_amount_rupiah<=5000 THEN p\.day_5000/);
  assert.match(migration063, /WHEN p_amount_rupiah<=10000 THEN p\.day_10000/);
  assert.match(migration063, /WHEN p_amount_rupiah<=20000 THEN p\.day_20000/);
  assert.match(migration063, /WHEN p_amount_rupiah<=30000 THEN p\.day_30000/);
  assert.match(migration063, /WHEN p_amount_rupiah<=40000 THEN p\.day_40000/);
  assert.match(migration063, /ELSE p\.day_over_40000/);
  assert.match(integration, /063_coin_expiry_policy_settings\.sql/);
  assert.match(integration, /coin-expiry-policy-063-postgres-smoke\.sql/);
});


test("DB063 standalone Termux updater is audit-first, pinned, stop-gated, backed up and API-scoped", () => {
  for (const token of [
    "--audit","--apply","--activate-api",
    "MIGRATION_BLOB=",
    "APPLY-DB063-COIN-EXPIRY",
    "pg_dump","pg_restore --list",
    "CONNECTED=$CONNECTED REQUESTED=$REQUESTED PENDING_STOP=$PENDING_STOP",
    "DB063_OBJECT_COUNT",
    "STAR_DESK_COIN_EXPIRY_POLICY_TOPUP_063",
    "db063-coin-expiry",
    "api.androiddb_v0_admin_coin_expiry_policy_get",
    "api.androiddb_v0_admin_coin_expiry_policy_set",
    "api.androiddb_v0_remote_coin_expiry_policy",
    "sv\" restart \"$SERVICE_NAME\"",
    "Backup API:"
  ]) assert.ok(updater063.includes(token), "DB063 Termux updater missing guard: " + token);
  assert.match(updater063, /\\[ "\\$CONNECTED" = "0" \\]/);
  assert.match(updater063, /\\[ "\\$REQUESTED" = "0" \\]/);
  assert.match(updater063, /\\[ "\\$PENDING_STOP" = "0" \\]/);
  assert.doesNotMatch(updater063, /sv" restart postgresql|sv" restart ani-games-stardesk-relay-agent|sv" restart ani-games-wol-relay/);
});
