import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const pipe = read("win-agent/Agent.Tray/AgentCapturePipeClient.cs");
const sql = read("backend/android-db/migrations/058_agent_idle_power_policy.sql");
const api = read("backend/android-db/server/server.mjs");
const updater = read("backend/android-db/termux/upgrade-stardesk-agent-idle-power-058.sh");
const shared = read("win-agent/Agent.Shared/AgentContracts.cs");
const serviceProject = read("win-agent/Agent.Service/Agent.Service.csproj");
const trayProject = read("win-agent/Agent.Tray/Agent.Tray.csproj");
const installer = read("win-agent/installer/AniGamesReady-StarDesk-Agent.iss");
const workflow = read(".github/workflows/build-windows-agent-desktop.yml");

test("Agent-owned idle countdown uses existing direct Windows suspend API, not Windows automatic standby", () => {
  assert.ok(worker.includes("TryExecuteIdlePowerCountdown"));
  assert.ok(worker.includes("WindowsCommandExecutor.RequestIdleSleep()"));
  assert.ok(worker.includes("SetSuspendState(hibernate: false, forceCritical: false, disableWakeEvent: false)"));
  assert.ok(worker.includes('"standby-timeout-ac", "0"'));
  assert.ok(worker.includes('"standby-timeout-dc", "0"'));
  assert.ok(worker.includes('"hibernate-timeout-ac"'));
  assert.ok(worker.includes('"hibernate-timeout-dc"'));
  assert.ok(worker.includes('"HIBERNATEIDLE"'));
  assert.ok(worker.includes("Target DB: Agent-owned Sleep setelah {sleepMinutes} menit idle; Hibernate {hibernateMinutes} menit setelah Windows masuk Sleep."));
  assert.ok(!worker.includes("forceCritical: true"));
});

test("Sleep stays fail-closed until DB guard, persisted policy, Windows apply, fresh Tray, input and IDLE proof are valid", () => {
  assert.ok(worker.includes("preventSleep || !powerGuardKnown || !powerPolicyKnown || !powerPolicyAppliedKnown"));
  assert.ok(worker.includes("POWER_POLICY_UNKNOWN_OR_STALE"));
  assert.ok(worker.includes("WINDOWS_POWER_POLICY_NOT_APPLIED"));
  assert.ok(worker.includes("TRAY_MONITOR_STALE"));
  assert.ok(worker.includes("STARDESK_NOT_CONFIRMED_IDLE"));
  assert.ok(worker.includes("WINDOWS_LAST_INPUT_UNAVAILABLE"));
  assert.ok(worker.includes("DB_SESSION_CONTEXT_NOT_CLEAN_OR_STALE"));
  assert.ok(worker.includes("active_coin_session"));
  assert.ok(worker.includes("stop_session_required"));
  assert.ok(worker.includes("remote_play_active"));
  assert.ok(worker.includes("host_state"), "final DB check includes host state");
  assert.ok(worker.includes("powerSuspendCooldownUntilTick64"));
  assert.ok(worker.includes("powerPolicyAppliedKnown = false"));
});

test("DB058 persists the existing Admin power_policy and returns it via heartbeat and final context", () => {
  assert.ok(sql.includes("androiddb_v0.agent_power_policies"));
  assert.ok(sql.includes("ON CONFLICT (agent_device_id) DO UPDATE"));
  assert.ok(sql.includes("'sleep_after_minutes',p.sleep_after_minutes"));
  assert.ok(sql.includes("'hibernate_after_minutes',p.hibernate_after_minutes"));
  assert.ok(sql.includes("api.androiddb_v0_agent_power_context"));
  assert.ok(sql.includes("api.androiddb_v0_agent_session_context(p_agent_token)"));
  assert.ok(sql.includes("remote_play.sessions"));
  assert.ok(sql.includes("androiddb_v0.agent_stop_commands"));
  assert.ok(sql.includes("WOL_MULTI_PC_056"));
  assert.ok(sql.includes("STOP057_CONTEXT_RECOVER_CONNECTED_ROW") || sql.includes("agent_session_context(text)"));
  assert.ok(sql.includes("REVOKE ALL ON TABLE androiddb_v0.agent_power_policies"));
  assert.ok(sql.includes("GRANT EXECUTE ON FUNCTION api.androiddb_v0_agent_power_context(text)"));
});

test("Agent restores the DB-owned power policy after restart and retries failed Windows application", () => {
  assert.ok(worker.includes("EnsurePowerPolicyAppliedAsync"));
  assert.ok(worker.includes("MarkPowerPolicyApplied"));
  assert.ok(worker.includes("powerPolicyAppliedKnown"));
  assert.ok(worker.includes("WINDOWS_POWER_POLICY_NOT_APPLIED"));
  assert.ok(worker.includes("Persistent DB power policy restored on Windows"));
});

test("Tray reports interactive-session LastInputInfo and recent StarDesk observation through the existing local pipe", () => {
  assert.ok(tray.includes("GetLastInputInfo"));
  assert.ok(tray.includes("GetInteractiveSessionIdleMilliseconds"));
  assert.ok(tray.includes("FullscreenWindowDetector.IsForegroundWindowFullscreen()"));
  assert.ok(tray.includes("GetPowerSessionObservation()"));
  assert.ok(worker.includes("fullscreen_foreground"));
  assert.ok(worker.includes("remote_session_state_age_ms"));
  assert.ok(pipe.includes("idle_ms = idleMilliseconds"));
  assert.ok(pipe.includes("remote_session_state = remoteSessionState"));
  assert.ok(pipe.includes("fullscreen_foreground = fullscreenForeground"));
  assert.ok(!worker.includes("GetLastInputInfo"), "LastInputInfo must be read from the interactive Tray session, not LocalSystem Service");
});

test("Unknown disconnect after an authorized session triggers bounded UIA/OCR recovery, never clipboard copy", () => {
  assert.ok(tray.includes("disconnectRecoveryTimer.Interval = 2_000"));
  assert.ok(tray.includes("unknownSinceUtc.Value >= TimeSpan.FromSeconds(5)"));
  assert.ok(tray.includes("allowCopy: false,\n                            allowOcr: true"));
  assert.ok(tray.includes("awaitingIdleConfirmation"));
  assert.ok(tray.includes("pendingIdleSamples > 0"));
  assert.ok(tray.includes("SetPowerSessionObservation(\"UNKNOWN\")"));
  assert.ok(tray.includes("SetPowerSessionObservation(\"ACTIVE\")"));
  assert.ok(tray.includes("SetPowerSessionObservation(\"IDLE\")"));
  assert.ok(tray.includes("SendSessionEventOnceAsync(\"ended\""));
  assert.ok(tray.includes("db_clean"));
  assert.ok(tray.includes("requiredSamples = source switch"));
  assert.ok(tray.includes('"ocr" => 3'));
  assert.ok(tray.includes('"uia" => 2'));
});

test("Final power-context RPC is authenticated and included in the existing Agent rate limiter", () => {
  assert.ok(api.includes('androiddb_v0_agent_power_context: { auth: "agent"'));
  assert.ok(api.includes('"androiddb_v0_agent_power_context"'));
  assert.ok(api.includes("api.androiddb_v0_agent_power_context($1::text)"));
});

test("Termux DB058 updater defaults to audit, verifies DB056/057, backs up database and API, and restarts API only", () => {
  assert.ok(updater.includes('RUN_MODE="--audit"'));
  assert.ok(updater.includes("WOL_MULTI_PC_056"));
  assert.ok(updater.includes("STOP057_CONTEXT_RECOVER_CONNECTED_ROW"));
  assert.ok(updater.includes("db3650ee14b6a454568815ace4817cfb19a431d5"));
  assert.ok(updater.includes("pg_dump"));
  assert.ok(updater.includes("pg_restore --list"));
  assert.ok(updater.includes("APPLY-AGENT-IDLE-POWER-058"));
  assert.ok(updater.includes("server.mjs"));
  assert.ok(updater.includes('"$PREFIX/bin/sv" restart "$SERVICE_NAME"'));
  assert.ok(!updater.includes("pg_ctl restart"));
  assert.ok(!updater.includes("systemctl restart postgresql"));
  assert.ok(!updater.includes("DELETE FROM androiddb_v0.coin_rental_sessions"));
});

test("All established Agent subsystems remain in the 0.3.15 source package", () => {
  assert.ok(tray.includes("ApplyVerifiedSessionUiAsync"));
  assert.ok(tray.includes("StopSessionFromPanelAsync"));
  assert.ok(tray.includes("SyncStarDeskAsync"));
  assert.ok(tray.includes("PairWolRelayAsync"));
  assert.ok(tray.includes("ResetRevokedIdentityAsync"));
  assert.ok(tray.includes("FloatingCoinPanelForm"));
  assert.ok(tray.includes("FullscreenWindowDetector"));
  assert.ok(tray.includes("SendSessionEventOnceAsync"));
  assert.ok(worker.includes("HeartbeatAndRunCommandsAsync"));
  assert.ok(worker.includes("RefreshWolRelayStatusAsync"));
  assert.ok(worker.includes("BeginPairingRecovery"));
  assert.ok(worker.includes("RunStarDeskCapturePipeAsync"));
});

test("Service, Tray, shared contract, installer and workflow agree on Agent 0.3.15", () => {
  assert.ok(worker.includes('private const string Version = "0.3.15";'));
  assert.ok(shared.includes('AgentVersion { get; set; } = "0.3.15";'));
  assert.ok(serviceProject.includes("<Version>0.3.15</Version>"));
  assert.ok(trayProject.includes("<Version>0.3.15</Version>"));
  assert.ok(installer.includes('#define AppVersion "0.3.15"'));
  assert.ok(installer.includes("Ani-Games-Ready-StarDesk-Agent-Setup-0.3.15-win-x64"));
  assert.ok(workflow.includes("Agent Desktop 0.3.15"));
});
