import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8").replace(/\\r\\n/g, "\\n");
const updater = read("backend/android-db/termux/upgrade-stardesk-agent-power-context-059.sh");

test("DB059 updater defaults to audit and is pinned to the reviewed immutable SQL blob", () => {
  assert.ok(updater.includes('RUN_MODE="--audit"'));
  assert.ok(updater.includes('SOURCE_REF="a01aede43ff5f7734ff1bccf804a14c0f189f54e"'));
  assert.ok(updater.includes('EXPECTED_SQL_BLOB="fe9b701263aa23c272a672fa0f2e542b678a07c6"'));
  assert.ok(updater.includes("APPLY-AGENT-POWER-CONTEXT-059"));
  assert.ok(updater.includes("pg_dump"));
  assert.ok(updater.includes("pg_restore --list"));
  assert.ok(updater.includes("power-context-before-agent-power-context-059"));
  assert.ok(updater.includes("pg_get_functiondef('api.androiddb_v0_agent_power_context(text)'::regprocedure)"));
});

test("DB059 updater does not restart API or PostgreSQL and preserves active renter state", () => {
  assert.ok(updater.includes("ACTIVE_COIN"));
  assert.ok(updater.includes("ACTIVE_REMOTE"));
  assert.ok(updater.includes('status IN (\'requested\',\'connected\')'));
  assert.ok(updater.includes("API /health port 8789: OK"));
  assert.ok(!updater.includes('sv" restart "$SERVICE_NAME"'));
  assert.ok(!updater.includes("pg_ctl restart"));
  assert.ok(!updater.includes("systemctl restart postgresql"));
  assert.ok(!updater.includes("DROP TABLE"));
  assert.ok(!updater.includes("DELETE FROM androiddb_v0.coin_rental_sessions"));
});
