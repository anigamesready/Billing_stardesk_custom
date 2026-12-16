import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../win-agent/Agent.Tray/AgentTrayForm.cs", import.meta.url), "utf8");

function body(start, end) {
  const a = source.indexOf(start);
  const b = source.indexOf(end, a);
  assert.ok(a >= 0 && b > a, "method not found: " + start);
  return source.slice(a, b);
}

test("Normal Agent Desktop Exit is blocked while a DB session/STOP is unresolved", () => {
  const guard = body("private bool IsSessionOrStopGuardActive()", "private void ExitAgentDesktop()");
  for (const token of [
    "previousSessionActive == true",
    "remoteSessionActive",
    "monitorLostSent",
    "pendingStopBusy",
    "Guid.TryParse(activeAuthorizedSessionId",
    "Guid.TryParse(pendingStopCommandId"
  ]) assert.ok(guard.includes(token), "missing exit guard evidence: " + token);

  const exit = body("private void ExitAgentDesktop()", "private void OnFormClosing");
  assert.ok(exit.includes("if (IsSessionOrStopGuardActive())"));
  assert.ok(exit.includes("EXIT DITAHAN"));
  assert.ok(exit.includes("Hide();"));
  const blocked = exit.slice(exit.indexOf("if (IsSessionOrStopGuardActive())"), exit.indexOf("var result = MessageBox.Show"));
  assert.ok(!blocked.includes("allowClose = true"));
});

test("Durable STOP id is retained until the database says confirmed", () => {
  assert.ok(source.includes('private string pendingStopCommandId = "";'));
  const stop = body("private async Task ExecutePendingStopAsync(AgentStopCommand command)", "private void OnStarDeskWindowChanged");
  const assign = stop.indexOf('pendingStopCommandId = command.CommandId.ToString("D")');
  const notConfirmed = stop.indexOf("if (!confirmed)");
  const clear = stop.indexOf('pendingStopCommandId = "";');
  assert.ok(assign >= 0 && notConfirmed > assign && clear > notConfirmed);
  assert.ok(stop.includes("if (string.Equals(pendingStopCommandId"));
});

test("X still hides the Agent window and keeps local monitor timers active", () => {
  const closing = body("private void OnFormClosing", "private void ShowWindow()");
  assert.ok(closing.includes("e.Cancel = true;"));
  assert.ok(closing.includes("HideWindow();"));
  assert.ok(!closing.includes("monitorHeartbeatTimer.Stop()"));
  assert.ok(!closing.includes("standbyGuardTimer.Stop()"));
});
