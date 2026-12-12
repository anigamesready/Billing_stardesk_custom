import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(path, "utf8");
const migration = read("backend/android-db/migrations/049_agent_hibernate_auto_power_policy.sql");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const admin = read("admin-androiddb-v0/app/src/main/assets/index.html");
const server = read("backend/android-db/server/server.mjs");
const serviceProject = read("win-agent/Agent.Service/Agent.Service.csproj");
const trayProject = read("win-agent/Agent.Tray/Agent.Tray.csproj");
const installer = read("win-agent/installer/AniGamesReady-StarDesk-Agent.iss");
const adminBuild = read("admin-androiddb-v0/app/build.gradle");
const ownerBuild = read("owner-android/app/build.gradle");

test("DB049 upgrades the existing Agent command constraint only", () => {
  for (const token of [
    "androiddb_v0_agent_commands_command_check",
    "CHECK (command IN ('message','logoff','restart','shutdown','sleep','hibernate','power_policy'))",
    "cmd NOT IN ('message','logoff','restart','shutdown','sleep','hibernate','power_policy')",
    "private.androiddb_v0_require_admin(p_session_token)",
    "ANDROIDDB_V0_AGENT_NOT_FOUND",
    "ANDROIDDB_V0_AGENT_OFFLINE",
    "ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION",
    "ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION",
    "s.status IN ('requested','connected')",
    "s.status IN ('starting','active')",
    "settled_at IS NULL",
    "interval '7 days'",
    "interval '3 minutes'"
  ]) assert.ok(migration.includes(token), "DB049 guard missing: " + token);
  assert.ok(migration.includes("BEGIN;") && migration.trimEnd().endsWith("COMMIT;"));
  assert.ok(migration.includes("AGENT_POWER_049_MIXED_OR_UNRECOGNIZED_FUNCTION_STATE"));
  assert.ok(migration.includes("AGENT_POWER_049_FUNCTION_POSTFLIGHT_FAILED"));
});

test("DB049 validates local idle timers and keeps Hibernate after Sleep semantics", () => {
  for (const token of [
    "sleep_after_minutes",
    "hibernate_after_minutes",
    "sleep_minutes NOT BETWEEN 0 AND 1440",
    "hibernate_minutes NOT BETWEEN 0 AND 10080",
    "(hibernate_minutes>0 AND sleep_minutes=0)",
    "jsonb_typeof(body) IS DISTINCT FROM 'object'",
    "'power_guard',v_power_guard",
    "remote_play.sessions"
  ]) assert.ok(migration.includes(token), "power policy validation missing: " + token);
  assert.ok(migration.includes("v_power_guard boolean:=true"));
  assert.ok(migration.includes("power_guard"));
});

test("Windows Agent 0.3.3 supports Sleep, Hibernate, persistent powercfg timers and fail-closed guard", () => {
  for (const token of [
    'private const string Version = "0.3.3";',
    '"sleep" => SleepWindows()',
    '"hibernate" => HibernateWindows()',
    '"power_policy" => await ApplyPowerPolicyAsync(envelope, cancellationToken)',
    "SetSuspendState(hibernate: false, forceCritical: false, disableWakeEvent: false)",
    "SetSuspendState(hibernate: true, forceCritical: false, disableWakeEvent: false)",
    '"/hibernate", "on"',
    '"standby-timeout-ac"',
    '"standby-timeout-dc"',
    '"hibernate-timeout-ac"',
    '"hibernate-timeout-dc"',
    "EsSystemRequired",
    "SetThreadExecutionState",
    "private void RunPowerGuard(CancellationToken stoppingToken)",
    "preventSleep = true;",
    "ANDROIDDB_V0_AGENT_POWER_GUARD_ACTIVE",
    "commandName is \"sleep\" or \"hibernate\"",
    "power_guard"
  ]) assert.ok(worker.includes(token), "Agent implementation missing: " + token);
  assert.ok(worker.includes("TimeSpan.FromSeconds(10)"));
  assert.ok(serviceProject.includes("<Version>0.3.3</Version>"));
  assert.ok(trayProject.includes("<Version>0.3.3</Version>"));
  assert.ok(installer.includes('#define AppVersion "0.3.3"'));
});

test("Admin provides guarded Hibernate and per-PC automatic power settings", () => {
  for (const token of [
    'data-command="hibernate"',
    "configureAgentPowerPolicy(this.dataset.agentId)",
    'sendAgentCommand(id,"power_policy"',
    "sleep_after_minutes:sleep",
    "hibernate_after_minutes:hibernate",
    "Hibernate Windows",
    "Auto Sleep/Hibernate Windows"
  ]) assert.ok(admin.includes(token), "Admin UI missing: " + token);
  assert.ok(adminBuild.includes("versionCode 29"));
  assert.ok(adminBuild.includes('versionName "0.5.6-admin-owner-agent-sleep-direct-pinned-preview"'));
  assert.ok(ownerBuild.includes("versionCode 3"));
  assert.ok(ownerBuild.includes('versionName "0.1.2-owner-pro-direct-pinned-preview"'));
});

test("power features reuse the existing protected RPC contract; no new API route is required", () => {
  assert.ok(server.includes("androiddb_v0_admin_agent_enqueue_command"));
  assert.ok(server.includes("androiddb_v0_agent_heartbeat"));
  assert.ok(!server.includes("androiddb_v0_agent_power_policy"));
  assert.ok(migration.includes("CREATE OR REPLACE FUNCTION api.androiddb_v0_admin_agent_enqueue_command("));
  assert.ok(migration.includes("CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_heartbeat("));
  assert.ok(migration.includes("has_function_privilege('stardesk_v0_runtime'"));
  assert.ok(migration.includes("has_function_privilege('stardesk_v0_login'"));
});
