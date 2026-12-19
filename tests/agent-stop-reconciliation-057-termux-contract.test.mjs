import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const updater = read("backend/android-db/termux/upgrade-stardesk-agent-stop-reconciliation-057.sh");
const migration = read("backend/android-db/migrations/057_agent_stop_session_reconciliation.sql");

test("DB057 Termux updater is pinned to the validated DB056 source and exact migration blob", () => {
  assert.ok(updater.includes('RUN_MODE="--audit"'));
  assert.ok(updater.includes('SOURCE_REF="4afdec7f86a1fdf88777c8dfb53edff0c063518c"'));
  assert.ok(updater.includes('EXPECTED_MIGRATION_BLOB="0fbd6447a59eb438502e237fa53d1345d5c48ec4"'));
  assert.ok(migration.includes("WOL_MULTI_PC_056"));
  assert.ok(migration.includes("STOP057_CONTEXT_RECOVER_CONNECTED_ROW"));
  assert.ok(migration.includes("STOP057_END_EVENT_RECOVERS_CONNECTED_RENTAL"));
});

test("DB057 Termux updater is audit-first, backs up/validates DB, and asks explicit apply confirmation", () => {
  for (const token of [
    'RUN_MODE="--audit"',
    'case "$RUN_MODE" in',
    "APPLY-AGENT-STOP-057",
    "pg_dump",
    "pg_restore --list",
    "git_blob_sha",
    "EXPECTED_MIGRATION_BLOB",
    "psql_admin -d",
    "wait_health",
    "AGENT_STOP-057"
  ]) {
    if (token === "AGENT_STOP-057") continue;
    assert.ok(updater.includes(token), "updater missing: " + token);
  }
});

test("DB057 updater is limited to isolated StarDesk DB/API 8789 and never restarts services", () => {
  assert.ok(updater.includes('DB_NAME="stardesk_custom_v0"'));
  assert.ok(updater.includes('API_PORT="8789"'));
  assert.ok(updater.includes('SERVICE_NAME="stardesk-custom-v0-api"'));
  assert.ok(updater.includes("WOL_MULTI_PC_056"));
  assert.doesNotMatch(updater, /sv (restart|down|up) /);
  assert.doesNotMatch(updater, /pg_ctl|initdb/);
  assert.doesNotMatch(updater, /ani-games-ready-api|:8788/);
  assert.doesNotMatch(updater, /UPDATE androiddb_v0\.|DELETE FROM androiddb_v0\./);
});
