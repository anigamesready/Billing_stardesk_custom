import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8").replace(/\r\n/g, "\n");

const monitor = read("win-agent/Agent.Service/StarDeskNetworkMonitor.cs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const pipe = read("win-agent/Agent.Tray/AgentCapturePipeClient.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const serviceProject = read("win-agent/Agent.Service/Agent.Service.csproj");
const workflow = read(".github/workflows/build-windows-agent-desktop.yml");

test("StarDesk Server network sampling is per-process ETW and includes TCP+UDP for IPv4+IPv6", () => {
  for (const token of [
    'new[] { "StarDeskServer", "StarDesk Server" }',
    "Process.GetProcessesByName(name)",
    "TraceEventSession",
    "KernelTraceEventParser.Keywords.NetworkTCPIP",
    "kernel.TcpIpSend",
    "kernel.TcpIpRecv",
    "kernel.TcpIpSendIPV6",
    "kernel.TcpIpRecvIPV6",
    "kernel.UdpIpSend",
    "kernel.UdpIpRecv",
    "kernel.UdpIpSendIPV6",
    "kernel.UdpIpRecvIPV6",
    "data.ProcessID",
    "LowTrafficThresholdBytesPerSecond"
  ]) assert.ok(monitor.includes(token), "Missing ETW/per-process guard: " + token);
  assert.ok(serviceProject.includes('Microsoft.Diagnostics.Tracing.TraceEvent" Version="4.0.2"'));
  assert.ok(monitor.includes("StopEtwAfterMissingMilliseconds = 10_000"));
});

test("ETW unavailable and process-discovery failures fail closed; low traffic is debounced", () => {
  assert.ok(monitor.includes('"UNKNOWN"'));
  assert.ok(monitor.includes('"NO_PROCESS"'));
  assert.ok(monitor.includes('"WARMUP"'));
  assert.ok(monitor.includes('"LOW"'));
  assert.ok(monitor.includes("LowTrafficConfirmMilliseconds = 30_000"));
  assert.ok(monitor.includes("Volatile.Write(ref etwAvailable, 0)"));
  assert.ok(monitor.includes("BufferSizeMB = 4"));
});

test("The Service shares local network snapshots over the existing monitor pipe, without DB polling", () => {
  assert.ok(worker.includes("starDeskNetworkMonitor.RunAsync(stoppingToken)"));
  for (const field of [
    "server_network_state",
    "server_network_etw_available",
    "server_process_running",
    "server_network_low_ms",
    "server_process_missing_ms",
    "server_network_rx_bps",
    "server_network_tx_bps"
  ]) assert.ok(worker.includes(field), "Missing local monitor field: " + field);
  assert.ok(pipe.includes("AgentMonitorHeartbeatResult"));
  assert.ok(pipe.includes("server_network_state"));
  assert.ok(pipe.includes("PendingStop"));
});

test("Observed Server traffic holds Auto Sleep but never authorizes or bills a rental", () => {
  assert.ok(worker.includes("latestStarDeskNetworkSnapshot"));
  assert.ok(worker.includes("STARDESK_SERVER_NETWORK_ACTIVE"));
  assert.ok(worker.includes('networkSnapshot.State is "ACTIVE" or "WARMUP"'));
  assert.ok(worker.includes("networkSnapshotTick <= 3_000"));
  assert.ok(!worker.includes('RpcAsync("androiddb_v0_agent_session_end"'));
});

test("Low network or missing Server process only accelerates the existing positive UIA/DB probe", () => {
  const start = tray.indexOf("private async Task ObserveServerNetworkAsync(");
  const end = tray.indexOf("private async Task ProbeStarDeskAsync(", start);
  assert.ok(start >= 0 && end > start, "Network observer must be a separate bounded method");
  const observer = tray.slice(start, end);
  assert.ok(observer.includes("previousSessionActive == true"));
  assert.ok(observer.includes("Guid.TryParse(activeAuthorizedSessionId"));
  assert.ok(observer.includes('state == "LOW"'));
  assert.ok(observer.includes("LowNetworkDurationMilliseconds >= 30_000"));
  assert.ok(observer.includes('state == "NO_PROCESS"'));
  assert.ok(observer.includes("ProcessMissingMilliseconds >= 15_000"));
  assert.ok(observer.includes("nextServerNetworkGuardProbeUtc"));
  assert.ok(observer.includes("await ProbeStarDeskAsync(null, CancellationToken.None)"));
  assert.ok(!observer.includes('SendSessionEventOnceAsync("ended"'));
  assert.ok(!/\\bClearLocalSessionPresentation\\s*\\(/.test(observer));
  assert.ok(!observer.includes("AgentApiClient.RpcAsync"));
});

test("The existing durable STOP and confirmed DB-clean END gates remain authoritative", () => {
  assert.ok(tray.includes("await ExecutePendingStopAsync(monitor.PendingStop)"));
  assert.ok(tray.includes("db_clean"));
  assert.ok(tray.includes("ClearLocalSessionPresentation("));
  assert.ok(workflow.includes("fix/agent-server-network-guard-0320-20261228"));
  assert.ok(workflow.includes("tests/agent-server-network-guard-0320-contract.test.mjs"));
});
