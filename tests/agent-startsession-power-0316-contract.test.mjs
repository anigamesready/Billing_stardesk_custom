import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8").replace(/\r\n/g, "\n");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const migration = read("backend/android-db/migrations/058_agent_idle_power_policy.sql");
const migration057 = read("backend/android-db/migrations/057_agent_stop_session_reconciliation.sql");
const updater = read("backend/android-db/termux/upgrade-stardesk-agent-idle-power-058.sh");

test("Start Session is navigated from any page, not only from Remote Support", () => {
  assert.ok(capture.includes("if (!IsStartSessionPage(root, nodes))"));
  assert.ok(capture.includes("NavigateToStartSession(window.Handle, root, nodes"));
  assert.ok(!capture.includes("if (IsRemoteSupportPage(nodes))\n                    {"));
});

test("idle countdown is not restarted on every tick", () => {
  const body = worker.slice(worker.indexOf("private void TryExecuteIdlePowerCountdown"));
  const tail = body.slice(body.indexOf("finally"), body.indexOf("SetThreadExecutionState(uint"));
  assert.ok(!tail.includes("powerSuspendCooldownUntilTick64"));
  assert.ok(!tail.includes("ResetPowerEligibility"));
});

test("one suspend per idle cycle", () => {
  assert.match(worker, /LatchPowerCycle\(\);\s+var outcome = WindowsCommandExecutor\.RequestIdleSleep\(\);/);
  assert.ok(worker.includes("if (IsPowerCycleLatched())"));
  assert.ok(worker.includes("WAITING_FOR_NEW_ACTIVITY_AFTER_SLEEP"));
  assert.ok(worker.includes("powerSuspendCooldownUntilTick64"));
});

test("clean boot can be reported IDLE", () => {
  assert.ok(tray.includes("idleSessionContextChecked && previousSessionActive != true &&"));
});

test("Admin suspend command cannot linger for days", () => {
  assert.ok(!migration.includes("7 days"));
});

test("DB058 updater looks for DB057 code that exists inside the function body", () => {
  const body = migration057.slice(migration057.indexOf("AS $function$"), migration057.indexOf("$function$;"));
  assert.ok(body.includes("active_coin_session_id=s.id"));
  assert.ok(body.includes("stardesk_session_state='idle'"));
  assert.ok(!updater.includes("STOP057_CONTEXT_RECOVER_CONNECTED_ROW"));
});
