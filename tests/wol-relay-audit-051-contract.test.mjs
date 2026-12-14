import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const sourceMigration = read("backend/android-db/migrations/049_androiddb_v0_wol_multirelay.sql");
const repairMigration = read("backend/android-db/migrations/051_wol_relay_agent_audit_actor.sql");
const fixture = read("backend/android-db/tests/wol-multirelay-fixture.sql");
const workflow = read(".github/workflows/test-wol-relay-audit-051.yml");
const termuxUpdater = read("backend/android-db/termux/upgrade-stardesk-wol-relay-audit-051.sh");

test("regression fixture reproduces the DB025 actor_family constraint", () => {
  assert.match(fixture, /actor_family text NOT NULL CHECK\s*\(actor_family IN \('admin','client','host','system'\)\)/);
});

test("WoL pair and unpair use the authenticated Agent actor", () => {
  assert.match(sourceMigration, /VALUES\(d\.org_id,pc\.id,v_previous,r\.id,'agent',d\.id::text,v_event/);
  assert.match(sourceMigration, /VALUES\(d\.org_id,pc\.id,v_previous,NULL,'agent',d\.id::text,'unpaired'/);
  assert.match(sourceMigration, /VALUES\(d\.org_id,'agent',d\.id::text,'pc_wol_relay_paired'/);
  assert.match(sourceMigration, /VALUES\(d\.org_id,'agent',d\.id::text,'pc_wol_relay_unpaired'/);
});

test("DB051 extends only the known audit allowlist and preserves existing actor families", () => {
  for (const family of ["admin", "client", "host", "system", "agent"]) {
    assert.ok(repairMigration.includes("'" + family + "'"));
  }
  assert.match(repairMigration, /WOL_RELAY_AUDIT_051_UNRECOGNIZED_ACTOR_FAMILY_CONSTRAINT/);
  assert.match(repairMigration, /WOL_RELAY_AUDIT_051_POSTCHECK_FAILED/);
  assert.match(repairMigration, /actor_family IN \('admin','client','host','system','agent'\)/);
  assert.doesNotMatch(repairMigration, /DROP TABLE|TRUNCATE|DELETE FROM|UPDATE androiddb_v0\.(rental_pcs|wol_relays|wol_relay_pair_codes)/i);
});

test("Termux updater is pinned, backs up the isolated DB and avoids service restarts", () => {
  assert.ok(termuxUpdater.includes('DB_NAME="stardesk_custom_v0"'));
  assert.ok(termuxUpdater.includes('API_PORT="8789"'));
  assert.ok(termuxUpdater.includes('EXPECTED_MIGRATION_BLOB="eb878329168e7566c2c3c6e89f3772e63360aef9"'));
  assert.ok(termuxUpdater.includes("pg_dump"));
  assert.ok(termuxUpdater.includes("pg_restore --list"));
  assert.ok(termuxUpdater.includes("ROLLBACK;"));
  assert.ok(termuxUpdater.includes('"${PREFIX:-}"'));
  assert.ok(termuxUpdater.includes('"${TMP_DIR:-}"'));
  assert.ok(!termuxUpdater.includes('\\${'));
  assert.ok(!termuxUpdater.includes('sv" restart'));
  assert.ok(!termuxUpdater.includes("wrangler"));
});

test("PostgreSQL CI applies the repair between WoL migration and live-function smoke test", () => {
  const fix = workflow.indexOf("051_wol_relay_agent_audit_actor.sql");
  const smoke = workflow.indexOf("wol-multirelay-smoke.sql");
  assert.ok(workflow.includes("bash -n backend/android-db/termux/upgrade-stardesk-wol-relay-audit-051.sh"));
  assert.ok(fix >= 0, "DB051 must be applied by CI");
  assert.ok(smoke > fix, "pair/unpair smoke must execute after DB051");
});
