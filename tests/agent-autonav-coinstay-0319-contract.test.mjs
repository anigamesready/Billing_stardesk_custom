import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8").replace(/\r\n/g, "\n");
const detector = read("win-agent/Agent.Tray/FullscreenWindowDetector.cs");
const panel = read("win-agent/Agent.Tray/FloatingCoinPanelForm.cs");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
const ocr = read("win-agent/Agent.Tray/StarDeskScreenOcr.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const workflow = read(".github/workflows/build-windows-agent-desktop.yml");

test("FullscreenWindowDetector excludes Windows shell surfaces, Agent PID, hidden/minimized windows, and tool windows", () => {
  for (const token of [
    "GetShellWindow()",
    "GetDesktopWindow()",
    "CurrentProcessId",
    "WsExToolWindow",
    '"Progman"',
    '"WorkerW"',
    '"Shell_TrayWnd"',
    '"Shell_SecondaryTrayWnd"',
    '"#32768"',
    '"Windows.UI.Core.CoreWindow"',
    "IsWindowVisible(hwnd)",
    "IsIconic(hwnd)",
    "IsExplorerDesktopProcess"
  ]) {
    assert.ok(detector.includes(token), "Missing exclusion token: " + token);
  }
});

test("FloatingCoinPanelForm uses debounced fullscreen hide and non-activating HWND_TOPMOST raise", () => {
  const reqStart = panel.indexOf("private void RequestOverlayVisibility()");
  const reqEnd = panel.indexOf("private void ShowOverlayNow()", reqStart);
  assert.ok(reqStart >= 0 && reqEnd > reqStart);
  const reqBody = panel.slice(reqStart, reqEnd);
  assert.ok(reqBody.includes("FullscreenHideDelayMilliseconds"));
  assert.ok(reqBody.includes("fullscreenDetectedSinceTick64"));

  const showStart = reqEnd;
  const showEnd = panel.indexOf("public void ClearSessionData(", showStart);
  assert.ok(showEnd > showStart);
  const showBody = panel.slice(showStart, showEnd);
  assert.ok(showBody.includes("SetWindowPos(Handle, HwndTopMost"));
  assert.ok(showBody.includes("SwpNomove | SwpNosize | SwpNoactivate | SwpShowwindow"));
});

test("StarDeskUiCapture classifies Remote Access pages and runs 4-tier sidebar navigation with OCR fallback and backoff", () => {
  assert.ok(capture.includes("RemoteAccessWrongPage"));
  assert.ok(capture.includes("ClassifyPage("));
  assert.ok(capture.includes("SidebarMaxLeftRatio = 0.28"));
  assert.ok(capture.includes("IsNavigationInBackoff()"));
  assert.ok(capture.includes("StarDeskScreenOcr.FindSidebarLabelCenter(hwnd, label)"));
  assert.ok(capture.includes("staleRemoteAccessBannerBypass"));
  assert.ok(ocr.includes("SidebarOcrWidthRatio = 0.24"));
  assert.ok(ocr.includes("FindSidebarLabelCenter("));
});

test("AgentTrayForm bypasses stale Remote Access banners only when DB confirms idle and schedules 8s stale STOP retries", () => {
  assert.ok(tray.includes("observed.PageKind == StarDeskPageKind.RemoteAccessWrongPage"));
  assert.ok(tray.includes("CanBootstrapStartSessionDiscoveryAsync(cancellationToken)"));
  assert.ok(tray.includes("TryScheduleStaleStopRetry(context, sessionIdText)"));
  assert.ok(tray.includes("TimeSpan.FromSeconds(8)"));
  assert.ok(workflow.includes("fix/agent-autonav-coinstay-0319"));
});
