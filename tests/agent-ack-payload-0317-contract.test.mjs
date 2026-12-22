import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8").replace(/\\r\\n/g, "\\n");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");

test("Agent success and failure ACK payloads stay below the DB 1,000-character contract", () => {
  assert.ok(worker.includes("private const int MaxAgentAckResultChars = 900;"));
  assert.ok(worker.includes("private static string LimitAckResult(string? value)"));
  assert.match(worker, /p_result = LimitAckResult\\(result\\)/);
  assert.match(worker, /p_result = LimitAckResult\\(ex\\.Message\\)/);
  const helperStart = worker.indexOf("private static string LimitAckResult");
  const helperEnd = worker.indexOf("private async Task ExecuteCommandAsync", helperStart);
  assert.ok(helperStart >= 0 && helperEnd > helperStart);
  const helper = worker.slice(helperStart, helperEnd);
  assert.ok(helper.includes("compact.Length <= MaxAgentAckResultChars"));
  assert.ok(helper.includes("compact[..keep] + suffix"));
});

test("Agent-owned idle countdown does not wait for or call command ACK", () => {
  const start = worker.indexOf("private void TryExecuteIdlePowerCountdown");
  const end = worker.indexOf("[DllImport(\"kernel32.dll\", SetLastError = true)]", start);
  assert.ok(start >= 0 && end > start);
  const countdown = worker.slice(start, end);
  assert.ok(!countdown.includes("androiddb_v0_agent_ack"));
  assert.ok(countdown.includes("androiddb_v0_agent_power_context"));
  assert.ok(countdown.includes("WindowsCommandExecutor.RequestIdleSleep()"));
});

test("Service loop owns the one-second idle counter and retains the rental hold-awake guard", () => {
  const start = worker.indexOf("private void RunPowerGuard");
  const end = worker.indexOf("private async Task EnsurePowerPolicyAppliedAsync", start);
  assert.ok(start >= 0 && end > start);
  const loop = worker.slice(start, end);
  assert.ok(loop.includes("TimeSpan.FromSeconds(1)"));
  assert.ok(loop.includes("if (!holdAwake)"));
  assert.ok(loop.includes("TryExecuteIdlePowerCountdown(stoppingToken)"));
  assert.ok(loop.includes("ResetPowerEligibility()"));
});
