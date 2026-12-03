import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relative) => readFileSync(path.join(root, relative), "utf8");

const api = read("backend/android-db/server/server.mjs");
const migration = read("backend/android-db/migrations/041_partner_admin_reporting_recovery.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-admin-partner-041.sh");
const repairer = read("backend/android-db/termux/repair-admin-v0-rpc-allowlist-8789.sh");
const adminUi = read("admin-androiddb-v0/app/src/main/assets/index.html");
const mainActivity = read("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java");
const migrationDir = path.join(root, "backend/android-db/migrations");
const migrationSql = readdirSync(migrationDir).filter((name) => name.endsWith(".sql"))
  .map((name) => readFileSync(path.join(migrationDir, name), "utf8")).join("\n");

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
    const routeFragment = `${name}: { auth: "${auth}", sql: "SELECT api.${name}(`;
    assert.ok(api.includes(routeFragment), name + " must be explicitly allowlisted for " + auth);
    assert.match(migration, new RegExp("CREATE OR REPLACE FUNCTION api\\." + name + "\\s*\\("),
      name + " must have a matching SQL function");
  }
});

test("Partner login bootstrap RPCs remain available", () => {
  assert.ok(api.includes('billing_context: { auth: "billing"'), "Partner session bootstrap still requires billing_context");
  assert.ok(api.includes('if (name === "billing_login")'), "Partner login endpoint must remain implemented");
  assert.ok(api.includes('if (name === "billing_refresh")') || api.includes('if (name === "billing_refresh_token")') ||
    api.includes('billing_refresh'), "Partner refresh flow handler must remain available");
});

test("041 migration is additive against schema 040 and preserves native Coin Rp10", () => {
  assert.match(migration, /androiddb_v0_040_remote_coin_session_safety/);
  assert.match(migration, /androiddb_v0_041_partner_admin_reporting_recovery/);
  assert.match(migration, /scale_value <> 1/);
  assert.match(migration, /price_value <> 10/);
  assert.match(migration, /ALTER TABLE androiddb_v0\.partner_profiles ENABLE ROW LEVEL SECURITY/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION/);
  assert.doesNotMatch(migration, /CREATE TABLE IF NOT EXISTS androiddb_v0\.reseller_(?:profiles|stock_|sales|commission|claim)/,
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


test("all Admin v0 UI RPC calls are allowlisted and backed by SQL functions", () => {
  const staticRoutes = [...new Set([...adminUi.matchAll(/\bapi\(\s*["']([a-z0-9_]+)["']/g)]
    .map((match) => match[1]))];
  const dynamicPolicyRoutes = [...adminUi.matchAll(
    /\bapi\(\s*type==="free"\s*\?\s*"([a-z0-9_]+)"\s*:\s*"([a-z0-9_]+)"/g
  )].flatMap((match) => [match[1], match[2]]);
  const uiRoutes = [...new Set([...staticRoutes, ...dynamicPolicyRoutes])].sort();
  assert.equal(uiRoutes.length, 44, "The current Admin v0 UI must expose 44 known RPC routes");

  const sqlFunctions = new Set();
  for (const route of uiRoutes) {
    const routeLine = api.split("\n").find((line) =>
      new RegExp("^\\s*" + route + ":\\s*\\{").test(line)
    );
    assert.ok(routeLine, route + " is called by Admin UI but missing from the API RPC allowlist");
    assert.match(routeLine, /auth:\s*"admin"/, route + " must require the Admin session");

    const sqlMatch = routeLine.match(/sql:\s*"((?:[^"\\]|\\.)*)"/);
    assert.ok(sqlMatch, route + " must have an explicit SQL handler");
    const sql = sqlMatch[1];
    const placeholderIndexes = [...sql.matchAll(/\$(\d+)::[a-z0-9_]+/gi)].map((match) => Number(match[1]));
    const highestPlaceholder = placeholderIndexes.length ? Math.max(...placeholderIndexes) : 0;
    const argsMatch = routeLine.match(/args:\s*\[([^\]]*)\]/);
    assert.ok(argsMatch, route + " must declare an argument mapping");
    const mappedArgs = [...argsMatch[1].matchAll(/["']p_[a-z0-9_]+["']/gi)].length;
    assert.equal(highestPlaceholder, mappedArgs + 1,
      route + " SQL placeholder count must match the mapped args plus session token");

    for (const match of sql.matchAll(/\bapi\.([a-z0-9_]+)\s*\(/gi)) {
      sqlFunctions.add(match[1]);
    }
  }

  assert.equal(sqlFunctions.size, 45, "The 44 Admin RPCs should resolve to 45 SQL callees including the response wrapper");
  for (const functionName of sqlFunctions) {
    const declaration = new RegExp(
      "CREATE(?: OR REPLACE)? FUNCTION\\s+api\\." + functionName + "\\s*\\(",
      "i"
    );
    assert.match(migrationSql, declaration,
      "API allowlist references api." + functionName + " but no migration defines that SQL function");
  }
});

test("Admin Android bridge sends table RPCs through the isolated StarDesk Gateway", () => {
  assert.match(mainActivity, /API_BASE[\s\S]{0,180}\/stardesk/,
    "Admin must use the isolated StarDesk /stardesk Gateway route");
  assert.match(mainActivity, /path = "\/rest\/v1\/rpc\/" \+ route/,
    "Generic Admin RPC calls must target the Node API RPC dispatcher");
  assert.match(api, /const spec = RPC\[name\];[\s\S]{0,100}RPC_NOT_ALLOWED/,
    "RPC_NOT_ALLOWED must come only from the backend allowlist miss");
});


test("Admin RPC repairer is isolated to API 8789 and does not migrate or rebuild data", () => {
  assert.match(repairer, /DB_NAME="stardesk_custom_v0"/);
  assert.match(repairer, /API_PORT="8789"/);
  assert.match(repairer, /SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(repairer, /DATABASE_URL/);
  assert.match(repairer, /has_function_privilege/);
  assert.match(repairer, /ADMIN_UI_RPCS/);
  assert.match(repairer, /ADMIN_SQL_FUNCTIONS/);
  assert.match(repairer, /API_BACKUP/);
  assert.match(repairer, /RPC_NOT_ALLOWED|AUTH_REQUIRED/);
  assert.doesNotMatch(repairer, /DROP DATABASE|ALTER TABLE|CREATE TABLE|TRUNCATE TABLE|pg_dump/i,
    "The API-only RPC repair must not mutate or export the database");
  assert.doesNotMatch(repairer, /ani-games-ready-api|billing_legacy/i,
    "The isolated repair must not target the legacy Billing service");
});
