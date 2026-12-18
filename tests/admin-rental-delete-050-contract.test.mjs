import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const root = new URL("../", import.meta.url);
const read = path => readFileSync(new URL(path, root), "utf8");
const migration = read("backend/android-db/migrations/050_admin_rental_soft_delete.sql");
const server = read("backend/android-db/server/server.mjs");
const admin = read("admin-androiddb-v0/app/src/main/assets/index.html");
const gradle = read("admin-androiddb-v0/app/build.gradle");
const manifest = read("admin-androiddb-v0/app/src/main/AndroidManifest.xml");
const workflow = read(".github/workflows/build-owner-pro-046.yml");

test("DB050 deletion is Owner-scoped, serialized, guarded and non-destructive", () => {
  const fn = migration.match(/CREATE OR REPLACE FUNCTION api\.androiddb_v0_admin_delete_rental[\s\S]*?\$function\$;/)?.[0];
  assert.ok(fn, "Admin rental delete function must exist");
  assert.match(fn, /androiddb_v0_require_admin/);
  assert.match(fn, /org_id=a\.org_id/);
  assert.match(fn, /FOR UPDATE/);
  assert.match(fn, /coin_rental_sessions[\s\S]*status IN \('requested','connected'\)/);
  assert.match(fn, /ANDROIDDB_V0_RENTAL_SESSION_ACTIVE/);
  assert.match(fn, /androiddb_v0\\.sessions[\\s\\S]*status IN \\(\\'requested\\',\\'connecting\\',\\'connected\\'\\)[\\s\\S]*settled_at IS NULL/);
  assert.match(fn, /status='deleted'/);
  assert.match(fn, /client_credentials[\s\S]*revoked_at/);
  assert.match(fn, /client_sessions[\s\S]*revoked_at/);
  assert.match(fn, /rental_deleted/);
  assert.match(fn, /financial_history_preserved/);
  assert.doesNotMatch(fn, /\bDELETE\s+FROM\b|\bTRUNCATE\b/i);
  assert.match(migration, /ANDROIDDB_V0_RENTAL_ALREADY_DELETED/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION api\.androiddb_v0_admin_delete_rental\(text,uuid\)[\s\S]*TO stardesk_v0_runtime,stardesk_v0_login/);
});

test("Admin RPC allowlist and Data User Coin UI expose the guarded delete action", () => {
  assert.match(server, /androiddb_v0_admin_delete_rental:\s*\{\s*auth:\s*"admin",\s*sql:\s*"SELECT api\.androiddb_v0_admin_delete_rental/);
  assert.match(admin, /function deleteRental\(id\)/);
  assert.match(admin, /api\("androiddb_v0_admin_delete_rental"/);
  assert.match(admin, /Hapus user/);
  assert.match(admin, /rows=allRows\.filter\(function\(r\)\{return r\.status!=="deleted";\}\)/);
  assert.match(admin, /\[ARSIP DIHAPUS\]/);
  assert.match(admin, /ANDROIDDB_V0_RENTAL_SESSION_ACTIVE/);
  assert.match(admin, /Saldo, wallet, top-up, dan riwayat keuangan tetap tersimpan/);
});

test("Admin 0.5.7 candidate has a separate SAFE-TEST package identity", () => {
  assert.match(gradle, /applicationIdSuffix "\.rentaldelete050test"/);
  assert.match(gradle, /versionCode 30/);
  assert.match(gradle, /versionName "0\.5\.7-admin-rental-delete-direct-pinned-preview"/);
  assert.match(manifest, /Ani Games Admin Coin \+ Owner Pro 0\.5\.7 Rental Delete SAFE-TEST/);
  assert.match(workflow, /tests\/admin-rental-delete-050-contract\.test\.mjs/);
  assert.match(workflow, /tests\/admin-rental-delete-050-postgres-smoke\.sql/);
});
