import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const sleepMigration = read("backend/android-db/migrations/050_agent_sleep_command.sql");
const migration = read("backend/android-db/migrations/051_agent_hibernate_auto_power_policy.sql");
const pulse = read("backend/android-db/migrations/055_session_safety_restore.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-agent-auto-power-051.sh");
const admin = read("admin-androiddb-v0/app/src/main/assets/index.html");

test("Auto Sleep/Hibernate writes all AC/DC values and reads back the active Windows plan", () => {
  assert.ok(worker.includes('"standby-timeout-ac"'));
  assert.ok(worker.includes('"standby-timeout-dc"'));
  assert.ok(worker.includes('"hibernate-timeout-ac"'));
  assert.ok(worker.includes('"hibernate-timeout-dc"'));
  assert.ok(worker.includes('"STANDBYIDLE"'));
  assert.ok(worker.includes('"HIBERNATEIDLE"'));
  assert.ok(worker.includes('CapturePowerCfgAsync("/requests")'));
});

test("Windows power guard stays fail-closed and the power-policy ACK tells Admin why sleep is blocked", () => {
  assert.ok(worker.includes("private volatile bool powerGuardKnown;"));
  assert.ok(worker.includes("powerGuardKnown = true;"));
  assert.ok(worker.includes("powerGuardKnown = false;"));
  assert.ok(worker.includes("preventSleep = true;"));
  assert.ok(worker.includes("server power_guard is missing (fail closed)"));
  assert.ok(worker.includes("BLOCKED: server masih mengunci Sleep/Hibernate"));
  assert.ok(worker.includes("RELEASED: server mengizinkan Windows"));
});

test("DB051 permits policy configuration, preserves rental guards, and returns power_guard", () => {
  assert.ok(sleepMigration.includes("'WOL_MULTI_PC_056'"));
  assert.ok(migration.includes("'sleep','hibernate','power_policy'"));
  assert.ok(migration.includes("ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION"));
  assert.ok(migration.includes("ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION"));
  assert.ok(migration.includes("'power_guard',v_power_guard"));
  assert.ok(pulse.includes("v_heartbeat:=api.androiddb_v0_agent_heartbeat("));
  assert.ok(pulse.includes("RETURN v_heartbeat || jsonb_build_object("));
});

test("Admin Auto Sleep/Hibernate continues to use the existing Agent command RPC", () => {
  assert.ok(admin.includes("configureAgentPowerPolicy"));
  assert.ok(admin.includes('sendAgentCommand(id,"power_policy"'));
  assert.ok(admin.includes("sleep_after_minutes"));
  assert.ok(admin.includes("hibernate_after_minutes"));
});

test("DB051 Termux updater is pinned, guarded to DB056/057, and backs up before applying", () => {
  assert.ok(updater.includes("androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056"));
  assert.ok(updater.includes("2690c0625b9da2b642c0a53040b99eb4e8b8b1cd"));
  assert.ok(updater.includes("51cbfd33c9e90cb0d49daa5c79840ecffe8199ac"));
  assert.ok(updater.indexOf('cat "$sleep_migration_file"') < updater.indexOf('cat "$migration_file"'));
  assert.ok(updater.includes("pg_dump"));
  assert.ok(updater.includes("pg_restore --list"));
  assert.ok(updater.includes("APPLY-AGENT-POWER-051"));
  assert.ok(updater.includes("SET ROLE"));
  assert.ok(updater.includes("POWER_AFTER"));
  assert.ok(updater.includes("Tidak ada PostgreSQL/API restart"));
  assert.ok(!updater.includes("DELETE FROM androiddb_v0.coin_rental_sessions"));
});
