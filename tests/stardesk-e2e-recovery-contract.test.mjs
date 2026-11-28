import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const hostMigration = read("backend/android-db/migrations/032_stardesk_host_state_recovery.sql");
const termux = read("backend/android-db/termux/upgrade-stardesk-host-state-032.sh");
const capture = read("win-agent/Agent.Tray/StarDeskUiCapture.cs");
const ocr = read("win-agent/Agent.Tray/StarDeskScreenOcr.cs");
const pipeClient = read("win-agent/Agent.Tray/AgentCapturePipeClient.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const html = read("android-client/app/src/main/assets/index.html");
const java = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java");
const gradle = read("android-client/app/build.gradle");
const manifest = read("android-client/app/src/main/AndroidManifest.xml");

test("032 adds isolated tri-state host session state and clears stale active booleans to UNKNOWN", () => {
  assert.match(hostMigration, /ADD COLUMN IF NOT EXISTS stardesk_session_state text NOT NULL DEFAULT 'unknown'/);
  assert.match(hostMigration, /CHECK \(stardesk_session_state IN \('unknown','idle','active'\)\)/);
  assert.match(hostMigration, /SET stardesk_session_active=false,[\s\S]*stardesk_session_state='unknown'[\s\S]*WHERE stardesk_session_active IS TRUE/);
  assert.match(hostMigration, /androiddb_v0\.agent_devices/);
  assert.doesNotMatch(hostMigration, /public\.devices|ani_games_ready/i);
});

test("Confirmed session events set ACTIVE/IDLE, while monitor loss and stale meter set UNKNOWN", () => {
  const eventStart=hostMigration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_stardesk_session_event");
  const tickStart=hostMigration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_stardesk_session_tick",eventStart);
  const event=hostMigration.slice(eventStart,tickStart);
  const tickEnd=hostMigration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_session_status",tickStart);
  const tick=hostMigration.slice(tickStart,tickEnd);
  assert.match(event,/stardesk_session_state='active'/);
  assert.match(event,/stardesk_session_state='idle'/);
  assert.match(event,/stardesk_session_state='unknown'/);
  assert.match(tick,/stardesk_session_state,'unknown'\)<>\x27active\x27/);
  assert.match(tick,/end_reason=coalesce\(end_reason,'agent_state_unconfirmed'\)/);
  assert.match(tick,/stardesk_session_state='unknown'/);
});

test("Remote dashboard does not label UNKNOWN as DIPAKAI or permit a new reservation", () => {
  const dashboardStart=hostMigration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_dashboard");
  const dashboardEnd=hostMigration.indexOf("REVOKE ALL ON FUNCTION",dashboardStart);
  const dashboard=hostMigration.slice(dashboardStart,dashboardEnd);
  const requestStart=hostMigration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_request_session");
  const requestEnd=hostMigration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_stardesk_session_event",requestStart);
  const request=hostMigration.slice(requestStart,requestEnd);
  assert.match(dashboard,/'session_state',coalesce\(d\.stardesk_session_state,'unknown'\)/);
  assert.match(dashboard,/coalesce\(d\.stardesk_session_state,'unknown'\)='idle'/);
  assert.match(dashboard,/'active_session',coalesce\(d\.stardesk_session_state,'unknown'\)='active'/);
  assert.doesNotMatch(dashboard,/'active_session',[\s\S]{0,180}EXISTS\(SELECT 1 FROM androiddb_v0\.coin_rental_sessions/);
  assert.match(request,/ANDROIDDB_V0_STARDESK_SESSION_STATE_UNKNOWN/);
  assert.match(request,/d\.stardesk_session_state='active' OR d\.stardesk_session_active/);
});

test("Remote session status expires a stale reservation and marks a connected session unconfirmed if host state is UNKNOWN", () => {
  const start=hostMigration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_session_status");
  const end=hostMigration.indexOf("CREATE OR REPLACE FUNCTION api.androiddb_v0_remote_dashboard",start);
  const body=hostMigration.slice(start,end);
  assert.match(body,/request_expires_at<=clock_timestamp\(\)/);
  assert.match(body,/status='failed'/);
  assert.match(body,/THEN 'unconfirmed' ELSE s\.status END/);
  assert.match(body,/host_state/);
});

test("Idle Remote Support signature from the supplied Windows screen is recognized in UIA and OCR", () => {
  for(const src of [capture,ocr]){
    assert.match(src,/remotesupport/);
    assert.match(src,/thisdevice|thisdev/);
    assert.match(src,/deviceid/);
    assert.match(src,/verificationmethod/);
    assert.match(src,/controlpartnersdevice|partnerdeviceid/);
  }
});

test("Verification Method code can be read on the same row as its label and from the next value row", () => {
  assert.match(capture,/ScoreBesideOrBelowLabel/);
  assert.match(capture,/candidate\.Left < label\.Right/);
  assert.match(ocr,/verification\\s\*method/);
  assert.match(ocr,/offset <= 1/);
  assert.match(ocr,/if \(IsIconic\(hwnd\)\)/);
  assert.match(ocr,/GetWindowPlacement/);
  assert.match(ocr,/PrintWindow/);
});

test("Agent minimizes only after ACTIVE and restores once after confirmed ACTIVE-to-IDLE", () => {
  const probeStart=tray.indexOf("private async Task ProbeStarDeskAsync");
  const probeEnd=tray.indexOf("private async Task SendSessionEventOnceAsync",probeStart);
  const probe=tray.slice(probeStart,probeEnd);
  assert.ok(probeStart>=0&&probeEnd>probeStart);
  const active=probe.indexOf("if (observed.RemoteSessionActive)");
  const ended=probe.indexOf("if (sessionJustEnded || unknownReconciliation || appJustOpened)");
  assert.ok(active>=0&&ended>active);
  assert.match(probe.slice(active,ended),/MinimizeForRemoteSession/);
  assert.match(probe.slice(ended),/RestoreWindowForSessionEnd/);
  assert.match(tray,/ProbeStarDeskAsync\(null, CancellationToken\.None\)/);
  assert.match(tray,/monitorHeartbeatTimer\.Interval = 15000/);
  assert.match(tray,/unknownDuration >= TimeSpan\.FromSeconds\(45\)/);
  assert.match(tray,/SendSessionEventOnceAsync\("monitor_lost"/);
  assert.match(pipeClient,/normalized is not \(\"connected\" or \"ended\" or \"monitor_lost\"\)/);
  assert.match(capture,/if \(wasHiddenOrMinimized\)[\s\S]*?passive-read-only/);
});

test("PLAY automatically opens only the official StarDesk invitation after reservation", () => {
  const start=html.indexOf("async function startRemoteSession(");
  const end=html.indexOf("function ",start+20);
  const play=html.slice(start,end>0?end:html.length);
  assert.match(play,/androiddb_v0_remote_request_session/);
  assert.match(play,/showSessionPopup\(result/);
  assert.match(play,/openSessionInvite\(\)/);
  assert.match(html,/function openSessionInvite\(\)/);
  assert.match(java,/isAllowedStarDeskInvite\(uri\)/);
  assert.match(java,/i\.setPackage\("com\.stardesk"\)/);
  assert.match(java,/https/);
});

test("Remote rechecks host/session state when returning from StarDesk and after session ends", () => {
  assert.match(java,/onResume\(\)/);
  assert.match(java,/window\.onRemoteAppResume/);
  assert.match(html,/window\.onRemoteAppResume=async function/);
  assert.match(html,/await refreshData\(\)/);
  assert.match(html,/STATUS HOST PERLU DIKONFIRMASI/);
});

test("Remote APK version 0.7.0 is isolated and keeps its existing package identity", () => {
  assert.match(gradle,/applicationId "com\.anigamesready\.stardeskclient\.coinx100preview\\.recoverytest"/);
  assert.match(gradle,/versionCode 16/);
  assert.match(gradle,/versionName "0\.7\.0-session-reservation-recovery"/);
  assert.match(manifest,/Ani Games Ready Remote Coin Session 0\.7\.0/);
  assert.match(java,/return "0\.7\.0-session-reservation-recovery"/);
});

test("032 Termux updater is only for the StarDesk Custom DB/API and never reruns 031", () => {
  assert.match(termux,/DB_NAME="stardesk_custom_v0"/);
  assert.match(termux,/API_PORT="8789"/);
  assert.match(termux,/SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(termux,/androiddb_v0_031_stardesk_coin_sessions/);
  assert.match(termux,/androiddb_v0_032_stardesk_host_state_recovery/);
  assert.doesNotMatch(termux,/upgrade-stardesk-coin-031\.sh|031_stardesk_invite_coin_sessions\.sql/);
  assert.doesNotMatch(termux,/sv (restart|down|up) (ani-games-ready-api|postgres)/);
});
