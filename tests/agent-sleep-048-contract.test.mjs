import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/048_agent_sleep_command.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-agent-sleep-048.sh");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const admin = read("admin-androiddb-v0/app/src/main/assets/index.html");
const smoke = read("tests/owner-pro-046-postgres-smoke.sql");

test("DB048 requires the DB044/045 and existing Windows Agent baseline", () => {
  for (const token of [
    "androiddb_v0_044_admin_daily_rental_pc_schedule",
    "ADMIN_DAILY_RENTAL_PC_SCHEDULE_044",
    "REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045",
    "androiddb_v0.agent_commands",
    "androiddb_v0.agent_devices",
    "androiddb_v0.coin_rental_sessions",
    "remote_play.sessions"
  ]) assert.ok(migration.includes(token), "DB048 baseline guard missing " + token);
});

test("DB048 adds only Sleep to the Agent command allowlist with Owner and online guards", () => {
  assert.ok(migration.includes("CHECK (command IN ('message','logoff','restart','shutdown','sleep'))"));
  assert.ok(migration.includes("cmd NOT IN ('message','logoff','restart','shutdown','sleep')"));
  assert.ok(migration.includes("private.androiddb_v0_require_admin(p_session_token)"));
  assert.ok(migration.includes("ANDROIDDB_V0_AGENT_NOT_FOUND"));
  assert.ok(migration.includes("ANDROIDDB_V0_AGENT_OFFLINE"));
  assert.ok(migration.includes("ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION"));
  assert.ok(migration.includes("ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION"));
  assert.ok(migration.includes("s.status IN ('requested','connected')"));
  assert.ok(migration.includes("s.status IN ('starting','active')"));
  assert.ok(migration.includes("settled_at IS NULL"));
  assert.ok(migration.includes("agent_command_queued"));
  assert.ok(migration.includes("interval '7 days'"), "Sleep ACK must remain valid until the PC is resumed");
  assert.ok(migration.includes("interval '3 minutes'"), "other Agent commands retain their existing expiry");
  assert.ok(migration.includes("CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_enqueue_command("));
  assert.doesNotMatch(migration, /REVOKE ALL ON FUNCTION|GRANT EXECUTE ON ALL FUNCTIONS/);
  assert.match(updater, /has_function_privilege\([\s\S]*stardesk_v0_runtime[\s\S]*EXECUTE/);
});

test("Windows Agent handles Sleep natively and completes ACK after wake", () => {
  assert.ok(worker.includes('"sleep" => SleepWindows()'));
  assert.ok(worker.includes('[DllImport("PowrProf.dll", SetLastError = true)]'));
  assert.ok(worker.includes("SetSuspendState(hibernate: false, forceCritical: false, disableWakeEvent: false)"));
  assert.ok(worker.includes("private static string SleepWindows()"));
  assert.ok(worker.includes("Windows telah bangun kembali"));
  assert.ok(!worker.includes("shutdown.exe") || worker.includes('"shutdown" => await SchedulePowerActionAsync'));
});

test("Admin exposes Sleep action in the Agent PC menu", () => {
  assert.ok(admin.includes('data-command="sleep"'));
  assert.ok(admin.includes('sleep:"Sleep Windows"'));
  assert.ok(admin.includes("command===\"sleep\""));
});

test("Termux updater is pinned, backup-first, and does not restart live services", () => {
  for (const token of [
    'DB_NAME="stardesk_custom_v0"',
    'API_PORT="8789"',
    'SOURCE_REF="61a39cbd50a65c3a066008274f2d4547a4d74c27"',
    'EXPECTED_048_BLOB="ee5aa190e51fa47be10197c34f3693cf76588d2c"',
    'pg_dump -h "$PREFIX/tmp"',
    'pg_restore --list "$DB_BACKUP"',
    'psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION"',
    "awk",
    "Baseline DB044/045 dan Agent DB027 wajib sudah terpasang",
    "androiddb_v0.coin_rental_sessions"
  ]) assert.ok(updater.includes(token), "Termux updater missing " + token);
  assert.ok(updater.indexOf('pg_dump -h "$PREFIX/tmp"') < updater.indexOf('psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION"'));
  assert.doesNotMatch(updater, /sv" restart|restart postgres|pg_ctl/);
});

test("Isolated PostgreSQL smoke applies and validates DB048 after DB046/047", () => {
  assert.ok(smoke.includes("\\i backend/android-db/migrations/048_agent_sleep_command.sql"));
  assert.ok(smoke.includes("AGENT_SLEEP_048_POSTGRES_SMOKE_FAILED"));
  assert.ok(smoke.includes("interval ''7 days''"));
});
