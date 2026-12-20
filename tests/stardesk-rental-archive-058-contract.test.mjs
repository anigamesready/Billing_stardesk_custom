import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/058_admin_rental_archive_safe_delete.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-admin-rental-archive-058.sh");
const server = read("backend/android-db/server/server.mjs");
const html = read("admin-androiddb-v0/app/src/main/assets/index.html");
const gradle = read("admin-androiddb-v0/app/build.gradle");
const manifest = read("admin-androiddb-v0/app/src/main/AndroidManifest.xml");
const smoke = read("tests/stardesk-rental-archive-058-postgres-smoke.sql");

test("DB058 only soft-archives and retains Coin and rental history", () => {
  assert.match(migration, /SET status='deleted'/);
  assert.match(migration, /financial_history_preserved/);
  assert.match(migration, /deletion_mode','soft_delete'/);
  assert.doesNotMatch(migration, /client_credentials/);
  assert.match(migration, /androiddb_v0\.client_sessions/);
  assert.doesNotMatch(smoke, /client_credentials/);
  assert.doesNotMatch(migration, /\bDELETE\s+FROM\b|\bTRUNCATE\b|\bDROP\s+TABLE\b/i);
  for (const table of ["coin_wallets", "coin_lots", "coin_ledger", "coin_topup_orders", "coin_rental_sessions"]) {
    assert.doesNotMatch(migration, new RegExp("(DELETE|TRUNCATE)[\\s\\S]{0,120}" + table, "i"));
  }
});

test("DB058 refuses connected/reserved rentals and pending Agent STOP", () => {
  assert.ok(migration.includes("AND s.status IN ('requested','connected')"));
  assert.match(migration, /ANDROIDDB_V0_RENTAL_OPEN_SESSION/);
  assert.match(migration, /ANDROIDDB_V0_RENTAL_PENDING_STOP/);
  assert.match(migration, /JOIN androiddb_v0\.agent_stop_commands/);
  assert.match(migration, /FOR UPDATE/);
  assert.match(smoke, /ARCHIVE058_CONNECTED_RENTAL_WAS_CHANGED/);
  assert.match(smoke, /ARCHIVE058_PENDING_STOP_WAS_NOT_BLOCKED/);
});

test("archived account cannot be reactivated through the ordinary status RPC", () => {
  assert.match(migration, /ANDROIDDB_V0_RENTAL_DELETED/);
  assert.match(migration, /status='deleted'/);
  assert.match(smoke, /ARCHIVE058_DELETED_RENTAL_WAS_REACTIVATED/);
  assert.match(smoke, /ARCHIVE058_IDEMPOTENT_DELETE_FAILED/);
});

test("Admin API allowlist exposes only the authenticated archive RPC", () => {
  assert.match(server, /androiddb_v0_admin_delete_rental:\s*\{\s*auth:\s*"admin"/);
  assert.match(server, /api\.androiddb_v0_admin_delete_rental\(\$1::text,\$2::uuid\)/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION api\.androiddb_v0_admin_delete_rental\(text,uuid\) TO stardesk_v0_runtime/);
});

test("Admin UI displays archived rentals and keeps their wallet/history reachable", () => {
  assert.ok(html.includes("function archiveRental(id,code)"));
  assert.match(html, /androiddb_v0_admin_delete_rental/);
  assert.match(html, /DIARSIPKAN/);
  assert.match(html, /Lihat Wallet \/ Riwayat/);
  assert.match(html, /ANDROIDDB_V0_RENTAL_OPEN_SESSION/);
  assert.match(html, /ANDROIDDB_V0_RENTAL_PENDING_STOP/);
});

test("Termux updater is audit-first, split-phase, pinned, and refuses API restart while rentals run", () => {
  assert.match(updater, /RUN_MODE="--audit"/);
  assert.match(updater, /MIGRATION_SOURCE_REF="e71aef8165fdad1376a62231eb68392cee7e9b5b"/);
  assert.match(updater, /MIGRATION_BLOB_SHA="5bb484fae448ddfac19c38693e82dfb80ed2e3e2"/);
  assert.match(updater, /API_BLOB_SHA="8e762a6b3fa74d7ad1570c4286b025061f02d7ad"/);
  assert.match(updater, /--apply\|--activate-api/);
  assert.match(updater, /CONNECTED=0/);
  assert.match(updater, /REQUESTED=0/);
  assert.equal(updater.split('[ "$PENDING_STOP" = "0" ]').length - 1, 2);
  assert.match(updater, /APPLY-ADMIN-RENTAL-ARCHIVE-058/);
  assert.match(updater, /ACTIVATE-ADMIN-RENTAL-ARCHIVE-058/);
  assert.match(updater, /pg_dump/);
  assert.match(updater, /pg_restore --list/);
  assert.doesNotMatch(updater, /sv" (down|up) postgres|pg_ctl|initdb/i);
});

test("Admin APK candidate increments version and identifies the archive feature", () => {
  assert.ok(html.includes("v0.5.8 SAFE-TEST"));
  assert.match(gradle, /versionCode 31/);
  assert.match(gradle, /versionName "0\.5\.8-rental-archive-safe"/);
  assert.match(manifest, /Ani Games Admin Coin \+ Owner Pro 0\.5\.8 SAFE-TEST/);
});
