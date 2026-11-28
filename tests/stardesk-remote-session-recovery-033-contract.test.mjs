import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/033_remote_requested_session_cancel.sql");
const server = read("backend/android-db/server/server.mjs");
const updater = read("backend/android-db/termux/upgrade-stardesk-remote-recovery-033.sh");
const html = read("android-client/app/src/main/assets/index.html");
const java = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java");
const manifest = read("android-client/app/src/main/AndroidManifest.xml");
const gradle = read("android-client/app/build.gradle");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const shared = read("win-agent/Agent.Shared/AgentContracts.cs");
const trayProject = read("win-agent/Agent.Tray/Agent.Tray.csproj");
const serviceProject = read("win-agent/Agent.Service/Agent.Service.csproj");
const installer = read("win-agent/installer/AniGamesReady-StarDesk-Agent.iss");

test("033 cancellation is owner-scoped, only REQUESTED, and requires fresh confirmed host IDLE", () => {
  assert.match(migration, /private\.androiddb_v0_get_client\(p_session_token\)/);
  assert.match(migration, /id=p_session_id AND rental_account_id=c\.rental_account_id/);
  assert.match(migration, /WHERE id=s\.agent_device_id AND revoked_at IS NULL\s+FOR UPDATE/);
  assert.match(migration, /d\.status<>'online'/);
  assert.match(migration, /last_heartbeat_at<=clock_timestamp\(\)-interval '60 seconds'/);
  assert.match(migration, /last_ui_monitor_at<=clock_timestamp\(\)-interval '45 seconds'/);
  assert.match(migration, /stardesk_session_state,'unknown'\)<>'idle'/);
  assert.match(migration, /status='cancelled'/);
  assert.match(migration, /client_returned_before_stardesk_connected/);
  assert.match(migration, /IF s\.status='connected' THEN[\s\S]*?cancelled',false,'status','connected'/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION api\.androiddb_v0_remote_cancel_requested_session\(text,uuid\)/);
});

test("Authenticated Android DB RPC exposes cancellation but does not trust a client account ID", () => {
  assert.match(server, /androiddb_v0_remote_cancel_requested_session: \{ auth: "remote_client", sql: "SELECT api\.androiddb_v0_remote_cancel_requested_session\(\$1::text,\$2::uuid\) AS result", args: \["p_session_id"\] \}/);
  assert.match(server, /const args = spec\.auth \? \[token, \.\.\.spec\.args\.map\(k => val\(body,k\)\)\]/);
  assert.doesNotMatch(migration, /p_rental_account_id/);
});

test("Remote explains every readiness blocker and only paints confirmed ACTIVE as DIPAKAI", () => {
  assert.match(html, /function hostBlockReason\(p\)/);
  for (const reason of ["remote_play_enabled","host_agent_online","rate_configured","stardesk_linked","host_agent_ready","session_state"])
    assert.ok(html.includes(reason), "missing readiness field " + reason);
  assert.match(html, /if\(active\)stateText="DIPAKAI • STARDESK CONNECTED"/);
  assert.match(html, /MENUNGGU STARDESK CONNECTED • BELUM DITAGIH/);
  assert.match(html, /const available=!!p\.available&&!!state\.canStart&&sessionState==="idle"&&agentReady&&!active/);
  assert.match(html, /data-cancel-session=/);
});

test("Returning from StarDesk cancels only a still-REQUESTED reservation after a connection grace window", () => {
  assert.match(html, /androiddb_v0_remote_cancel_requested_session/);
  assert.match(html, /await new Promise\(resolve=>setTimeout\(resolve,6000\)\)/);
  assert.match(html, /String\(current\.status\|\|""\)\.toLowerCase\(\)==="requested"/);
  assert.match(html, /cancelPendingSession\(current\.id,true\)/);
  assert.match(html, /window\.onStarDeskLaunchFailed=async function/);
  assert.match(html, /BATALKAN RESERVASI/);
});

test("Remote uses the installed StarDesk package deep-link contract and copies the code as fallback", () => {
  assert.match(java, /\.scheme\("stardesk"\)\.authority\("external"\)/);
  assert.match(java, /\.appendPath\("device"\)\.appendPath\("control"\)/);
  assert.match(java, /appendQueryParameter\("id",deviceId\)/);
  assert.match(java, /intent\.setPackage\("com\.stardesk"\)/);
  assert.match(java, /setPrimaryClip\(ClipData\.newPlainText\("StarDesk Verification Code",code\)\)/);
  assert.match(java, /KEY_PENDING_STARDESK_RETURN/);
  assert.match(manifest, /<package android:name="com\.stardesk"\s*\/>/);
  assert.match(java, /"window\.onRemoteAppResume&&window\.onRemoteAppResume\("\+argument\+"\);"/);
  // StarDesk 1.6.1's inspected APK has no documented verification-code deep-link parameter;
  // do not claim the code is injected into the StarDesk UI.
  assert.doesNotMatch(java, /appendQueryParameter\("(verificationCode|verification_code|code)"/);
  assert.match(gradle, /versionCode 16/);
  assert.match(gradle, /versionName "0\.7\.0-coin-session-deeplink"/);
});

test("Agent sends monitor heartbeat only after a positively verified host probe", () => {
  const start=tray.indexOf("private async Task SendMonitorHeartbeatAsync()");
  const end=tray.indexOf("private void OnStarDeskWindowChanged",start);
  const method=tray.slice(start,end);
  assert.ok(start>=0&&end>start);
  assert.match(method,/ProbeStarDeskAsync\([\s\S]*?allowCredentialSync: false\)/);
  assert.match(method,/if \(!stateVerified\)[\s\S]*?return;/);
  assert.ok(method.indexOf("ProbeStarDeskAsync")<method.indexOf("await AgentCapturePipeClient.SendMonitorHeartbeatAsync()"));
  assert.match(tray,/monitorHeartbeatTimer\.Interval = 15000/);
  assert.match(tray,/ProbeStarDeskAsync\(null, CancellationToken\.None, allowCredentialSync: true\)/);
});

test("Unknown host does not refresh billing monitor lease; a closed StarDesk process reconciles to IDLE", () => {
  const start=tray.indexOf("private async Task<bool> ProbeStarDeskAsync");
  const end=tray.indexOf("private async Task SendSessionEventOnceAsync",start);
  const probe=tray.slice(start,end);
  assert.ok(start>=0&&end>start);
  assert.match(probe,/if \(!observed\.RemoteSessionStateKnown\)/);
  assert.match(probe,/GetProcessesByName\("StarDesk"\)\.Length == 0/);
  assert.match(probe,/SendSessionEventOnceAsync\("ended"/);
  assert.match(probe,/remoteSessionStateKnown = true;[\s\S]*?remoteSessionActive = false/);
  assert.match(probe,/return false;/);
  assert.match(probe,/unknownDuration >= TimeSpan\.FromSeconds\(45\)/);
  assert.match(probe,/if \(observed\.RemoteSessionActive\)[\s\S]*?MinimizeForRemoteSession/);
  assert.match(probe,/RestoreWindowForSessionEnd/);
});

test("Incomplete credential capture stays pending and waits for a UI event instead of a timer copy loop", () => {
  const start=tray.indexOf("private async Task<bool> ProbeStarDeskAsync");
  const end=tray.indexOf("private async Task SendSessionEventOnceAsync",start);
  const probe=tray.slice(start,end);
  assert.match(probe,/ReadPartial\(forceCopy: true\)/);
  assert.match(probe,/pendingSyncAfterIdle = true;[\s\S]*?Capture belum lengkap/);
  assert.match(probe,/ReadPartial\(allowCopy: false\)/);
  const heartbeatStart=tray.indexOf("private async Task SendMonitorHeartbeatAsync()");
  const heartbeatEnd=tray.indexOf("private void OnStarDeskWindowChanged",heartbeatStart);
  assert.match(tray.slice(heartbeatStart,heartbeatEnd),/allowCredentialSync: false/);
  assert.match(tray,/StarDeskWindowEventWatcher/);
  assert.match(tray,/QueueStarDeskProbe/);
  assert.match(worker,/androiddb_v0_agent_stardesk_session_tick/);
  assert.match(shared,/AgentVersion \{ get; set; \} = "0\.3\.0"/);
  assert.match(worker,/Version = "0\.3\.0"/);
  assert.match(trayProject,/<Version>0\.3\.0<\/Version>/);
  assert.match(serviceProject,/<Version>0\.3\.0<\/Version>/);
  assert.match(installer,/AppVersion "0\.3\.0"/);
});

test("033 updater is guarded to StarDesk Custom DB/API, supports baseline 032, and takes a backup", () => {
  assert.match(updater,/DB_NAME="stardesk_custom_v0"/);
  assert.match(updater,/API_PORT="8789"/);
  assert.match(updater,/SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(updater,/androiddb_v0_032_stardesk_host_state_recovery/);
  assert.match(updater,/androiddb_v0_033_remote_requested_session_cancel/);
  assert.match(updater,/pg_dump/);
  assert.match(updater,/server\.mjs\.before-remote-recovery-033/);
  assert.match(updater,/androiddb_v0_remote_cancel_requested_session/);
  assert.doesNotMatch(updater,/sv (restart|down|up) (ani-games-ready-api|postgres)/);
});
