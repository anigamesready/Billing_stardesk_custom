import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relative) => readFileSync(path.join(root, relative), "utf8");

const api = read("backend/android-db/server/server.mjs");
const migration = read("backend/android-db/migrations/041_partner_admin_reporting_recovery.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-admin-partner-041.sh");
const adminUi = read("admin-androiddb-v0/app/src/main/assets/index.html");
const partnerUi = read("reseller-android/app/src/main/assets/index.html");

const routes = [
  ["androiddb_v0_admin_partner_create", "admin"],
  ["androiddb_v0_admin_partner_account", "admin"],
  ["androiddb_v0_admin_partner_update", "admin"],
  ["androiddb_v0_admin_partner_profiles", "admin"],
  ["androiddb_v0_admin_partner_registrations", "admin"],
  ["androiddb_v0_admin_partner_registration_review", "admin"],
  ["androiddb_v0_admin_partner_claims", "admin"],
  ["androiddb_v0_admin_partner_claim_action", "admin"],
  ["androiddb_v0_admin_partner_reporting_summary", "admin"],
  ["androiddb_v0_admin_partner_reporting_rows", "admin"],
  ["androiddb_v0_partner_register_client", "billing"],
  ["androiddb_v0_partner_registrations", "billing"],
  ["androiddb_v0_partner_members", "billing"],
  ["androiddb_v0_partner_context", "billing"],
  ["androiddb_v0_partner_claim_create", "billing"],
  ["androiddb_v0_partner_history", "billing"]
];

test("all 16 Partner RPCs are allowlisted with role-appropriate authentication", () => {
  for (const [name, auth] of routes) {
    const route = new RegExp(
      "\\b" + name + ":\\s*\\{\\s*auth:\\s*\"" + auth +
      "\\",\\s*sql:\\s*\"SELECT api\\." + name + "\\("
    );
    assert.match(api, route, name + " must be explicitly allowlisted for " + auth);
    assert.match(migration, new RegExp("CREATE OR REPLACE FUNCTION api\\." + name + "\\s*\\("),
      name + " must have a matching SQL function");
  }
});

test("Partner UI calls are covered by the API allowlist", () => {
  const adminRoutes = routes.filter(([name]) => name.startsWith("androiddb_v0_admin_partner_"));
  const partnerRoutes = routes.filter(([name]) => name.startsWith("androiddb_v0_partner_"));
  for (const [name] of adminRoutes) assert.ok(adminUi.includes(name), "Admin UI must reference " + name);
  for (const [name] of partnerRoutes) assert.ok(partnerUi.includes(name), "Partner UI must reference " + name);
  assert.ok(api.includes('billing_context: { auth: "billing"'), "Partner session bootstrap still requires billing_context");
  assert.ok(api.includes('billing_login: { auth: undefined') || api.includes('billing_login: { auth: "billing"') || api.includes('if (name === "billing_login")'),
    "Partner login endpoint must remain implemented");
});

test("041 migration is additive against schema 040 and preserves native Coin Rp10", () => {
  assert.match(migration, /androiddb_v0_040_remote_coin_session_safety/);
  assert.match(migration, /androiddb_v0_041_partner_admin_reporting_recovery/);
  assert.match(migration, /coin_scale=1/);
  assert.match(migration, /coin_price_rupiah=10/);
  assert.match(migration, /ALTER TABLE androiddb_v0\\.partner_profiles ENABLE ROW LEVEL SECURITY/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION/);
  assert.doesNotMatch(migration, /CREATE TABLE IF NOT EXISTS androiddb_v0\\.reseller_(?:profiles|stock_|sales|commission|claim)/,
    "The recovery migration must not install legacy Reseller stock tables");
});

test("Termux updater backs up the DB, checks schema privileges, and only restarts API 8789", () => {
  assert.match(updater, /pg_dump .*--format=custom/s);
  assert.match(updater, /has_function_privilege/);
  assert.match(updater, /has_table_privilege/);
  assert.match(updater, /API_PORT="8789"/);
  assert.match(updater, /SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(updater, /API 8787/);
  assert.match(updater, /RPC_NOT_ALLOWED|AUTH_REQUIRED/);
  assert.doesNotMatch(updater, /dropdb|DROP DATABASE|TRUNCATE TABLE/i);
});
