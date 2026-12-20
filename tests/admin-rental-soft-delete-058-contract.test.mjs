import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/058_admin_rental_soft_delete.sql");
const api = read("backend/android-db/server/server.mjs");
const ui = read("admin-androiddb-v0/app/src/main/assets/index.html");
const updater = read("backend/android-db/termux/upgrade-stardesk-admin-rental-soft-delete-058.sh");
const gradle = read("admin-androiddb-v0/app/build.gradle");
const manifest = read("admin-androiddb-v0/app/src/main/AndroidManifest.xml");
const native = read("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java");

test("DB058 is additive to the exact DB056 source marker and requires DB057 reconciliation", () => {
  assert.match(migration, /ADMIN_RENTAL058_BASELINE_MISMATCH/);
  assert.match(migration, /androiddb_v0_048_agent_pulse_request_batch\|WOL_MULTI_PC_056/);
  assert.match(migration, /ADMIN_RENTAL058_DB057_RECONCILIATION_NOT_APPLIED/);
  assert.match(migration, /active_coin_session_id=s\.id/);
  assert.match(migration, /androiddb_v0_agent_stardesk_session_event_v2/);
  assert.match(migration, /ADMIN_RENTAL058_METADATA_CHANGED/);
  assert.match(migration, /COMMIT;/);
});

test("Rental deletion is soft-only, organization-scoped, confirmation-gated, and idempotent", () => {
  assert.match(migration, /CREATE OR REPLACE FUNCTION api\.androiddb_v0_admin_delete_rental\(\s*p_session_token text,\s*p_rental_account_id uuid,\s*p_confirmation_code text/s);
  assert.match(migration, /private\.androiddb_v0_require_admin\(p_session_token\)/);
  assert.match(migration, /WHERE id=p_rental_account_id AND org_id=a\.org_id\s+FOR UPDATE/);
  assert.match(migration, /ANDROIDDB_V0_RENTAL_DELETE_CONFIRMATION_MISMATCH/);
  assert.match(migration, /status='deleted'/);
  assert.match(migration, /idempotent',true/);
  assert.match(migration, /ANDROIDDB_V0_RENTAL_HAS_OPEN_COIN_SESSION/);
  assert.match(migration, /ANDROIDDB_V0_RENTAL_HAS_OPEN_SESSION/);
  assert.doesNotMatch(migration, /\bDELETE\s+FROM\s+androiddb_v0\.(?:rental_accounts|coin_wallets|coin_lots|coin_ledger|coin_topup_orders|coin_rental_sessions|agent_stop_commands)\b/i);
});

test("Delete revokes renter credentials, rejects pending orders, and preserves wallet/history/STOP", () => {
  assert.match(migration, /UPDATE androiddb_v0\.client_credentials[\s\S]*?revoked_at=coalesce/);
  assert.match(migration, /UPDATE androiddb_v0\.client_sessions[\s\S]*?revoked_at=coalesce/);
  assert.match(migration, /UPDATE androiddb_v0\.coin_topup_orders[\s\S]*?status='rejected'/);
  assert.match(migration, /Akun rental dihapus oleh Admin/);
  assert.match(migration, /financial_history_preserved',true/);
  assert.match(migration, /agent_stop_commands_preserved',true/);
  const deleteStart = migration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_delete_rental(");
  const deleteEnd = migration.indexOf("REVOKE ALL ON FUNCTION api.androiddb_v0_admin_set_rental_status", deleteStart);
  const deleteFunction = migration.slice(deleteStart, deleteEnd);
  assert.ok(deleteStart >= 0 && deleteEnd > deleteStart);
  assert.doesNotMatch(deleteFunction, /UPDATE androiddb_v0\\.(?:coin_wallets|coin_lots|coin_ledger|coin_rental_sessions|agent_stop_commands)\\b/i);
});

test("Deleted rentals cannot be reactivated, reissued credentials, remotely logged in, or top-up credited", () => {
  assert.match(migration, /ANDROIDDB_V0_RENTAL_ALREADY_DELETED/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION api\.androiddb_v0_admin_approve_topup/);
  assert.match(migration, /IF r\.status<>'active' THEN\s+RAISE EXCEPTION 'ANDROIDDB_V0_RENTAL_NOT_ACTIVE'/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION api\.androiddb_v0_admin_delete_rental\(text,uuid,text\) TO stardesk_v0_runtime/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION api\.androiddb_v0_admin_approve_topup\(text,uuid\) TO stardesk_v0_runtime/);
});

test("API exposes the typed delete RPC only through authenticated Admin allowlist", () => {
  const start = api.indexOf("const RPC = {");
  const end = api.indexOf("\n};", start);
  assert.ok(start >= 0 && end > start);
  const map = api.slice(start, end);
  assert.match(map, /androiddb_v0_admin_delete_rental:\s*\{\s*auth:\s*"admin"/);
  assert.match(map, /api\.androiddb_v0_admin_delete_rental\(\$1::text,\$2::uuid,\$3::text\)/);
  assert.match(map, /p_rental_account_id","p_confirmation_code/);
  const conflict = api.split("\n").find(line => line.includes(".test(m)) return 409;"));
  assert.ok(conflict);
  for (const code of [
    "ANDROIDDB_V0_RENTAL_NOT_ACTIVE",
    "ANDROIDDB_V0_RENTAL_ALREADY_DELETED",
    "ANDROIDDB_V0_RENTAL_HAS_OPEN_COIN_SESSION",
    "ANDROIDDB_V0_RENTAL_HAS_OPEN_SESSION",
    "ANDROIDDB_V0_RENTAL_DELETE_CONFIRMATION_REQUIRED",
    "ANDROIDDB_V0_RENTAL_DELETE_CONFIRMATION_MISMATCH"
  ]) assert.ok(conflict.includes(code), "HTTP 409 mapping missing " + code);
});

test("Admin UI requires typed confirmation, shows delete action, and filters deleted accounts", () => {
  assert.ok(ui.includes('>Hapus user</button>'));
  assert.match(ui, /async function deleteRental\(id,code\)/);
  assert.match(ui, /window\.prompt\(/);
  assert.match(ui, /window\.confirm\(/);
  assert.match(ui, /p_confirmation_code:typed\.trim\(\)/);
  assert.match(ui, /allRows\.filter\(function\(r\)\{return r\.status!==\"deleted\";\}\)/);
  assert.match(ui, /Arsip:[\s\S]*Riwayat keuangan dan sesi tetap tersimpan/);
  assert.match(ui, /Selesaikan STOP\/sesi terlebih dahulu/);
  const scripts = [...ui.matchAll(/<script>([\s\S]*?)<\/script>/g)];
  assert.equal(scripts.length, 1, "Admin must keep one inline script");
  assert.doesNotThrow(() => new Function(scripts[0][1]), "Admin JavaScript syntax");
  const handlers = [...ui.matchAll(/onclick="([^"]+)"/g)]
    .map(match => match[1].match(/^\s*([A-Za-z_$][A-Za-z0-9_$]*)\s*\(/)?.[1])
    .filter(Boolean);
  for (const handler of handlers)
    assert.match(scripts[0][1], new RegExp("function\\s+" + handler + "\\s*\\("), "Missing handler " + handler);
});

test("Admin 0.5.8 build identity is a side-by-side SAFE-TEST candidate", () => {
  assert.match(gradle, /applicationId "com\.anigames\.billingadmin\.coinrp10\.fix052"/);
  assert.match(gradle, /versionCode 31/);
  assert.match(gradle, /versionName "0\.5\.8-rental-soft-delete-preview"/);
  assert.match(manifest, /Ani Games Admin Coin \+ Owner Pro 0\.5\.8 SAFE-TEST/);
  assert.match(native, /return "0\.5\.8-rental-soft-delete-preview";/);
});

test("Termux updater is audit-first, exact-source-pinned, backup-verified, and scoped to StarDesk 8789", () => {
  for (const token of [
    'RUN_MODE="--audit"',
    'SOURCE_REF="6a7adee100638f20f5808ca73fe73d3790cd5bd4"',
    'EXPECTED_MIGRATION_BLOB="defd042b1774fda2db63a82db0ea1a812b0f0b84"',
    "DB057 reconciliation wajib aktif sebelum DB058",
    "APPLY-ADMIN-RENTAL-058",
    "pg_dump",
    "pg_restore --list",
    "git_blob_sha",
    'DB_NAME="stardesk_custom_v0"',
    'API_PORT="8789"',
    'SERVICE_NAME="stardesk-custom-v0-api"',
    "androiddb_v0_admin_delete_rental",
    'sv" restart "$SERVICE_NAME"',
    "wait_health"
  ]) assert.ok(updater.includes(token), "Updater missing " + token);
  assert.doesNotMatch(updater, /pg_ctl|initdb|ani-games-ready-api|:8788/);
  assert.doesNotMatch(updater, /DELETE FROM androiddb_v0\./i);
  const embedded = updater.match(/patch_api\(\)\{[\s\S]*?<<'NODE'\n([\s\S]*?)\nNODE/);
  assert.ok(embedded, "Embedded API patcher missing");
  assert.doesNotThrow(() => new Function(embedded[1]), "Embedded Node patcher syntax");
});
