import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const read = (path) => readFile(new URL("../" + path, import.meta.url), "utf8");

test("Admin contains both existing WoL Multi-Relay controls and Owner Pro portal", async () => {
  const html = await read("admin-androiddb-v0/app/src/main/assets/index.html");
  assert.match(html, /id="ownerpro"/);
  assert.match(html, /loadOwnerPro\(/);
  assert.match(html, /WoL Multi-Relay/);
  assert.match(html, /loadWolMultiRelayStatus/);
  assert.match(html, /remote:function\(\)\{return Promise\.all\(\[loadWolMultiRelayStatus\(\),loadWolStatus\(\),checkBlynk\(\)\]\);\}/);
});

test("Remote Play keeps direct PC-bound WoL Relay and a separate WhatsApp admin fallback", async () => {
  const html = await read("android-client/app/src/main/assets/index.html");
  const relayStart = html.indexOf("function requestRemoteWakeViaRelay(pcId){");
  const waStart = html.indexOf("function requestPowerOnPc(pcId){");
  const renderStart = html.indexOf("function renderPCs(){");
  assert.ok(relayStart >= 0 && waStart > relayStart && renderStart > waStart);
  const relayHandler = html.slice(relayStart, waStart);
  const waHandler = html.slice(waStart, renderStart);
  assert.match(relayHandler, /androiddb_v0_remote_wol_power_on/);
  assert.match(relayHandler, /androiddb_v0_remote_wol_power_status/);
  assert.match(relayHandler, /p_rental_pc_id/);
  assert.match(relayHandler, /1000/);
  assert.match(waHandler, /state\.rentalCode/);
  assert.match(waHandler, /pc\.device_name\|\|pc\.client_id/);
  assert.match(waHandler, /coinText\(state\.balance\)/);
  assert.match(waHandler, /openWhatsApp|wa\.me\//);
  assert.match(html, /data-wol-pc=/);
  assert.match(html, /data-poweron-pc=/);
  assert.match(html, /MIN\. 1\.000 COIN/);
});

test("Remote Power On server migration uses wallet lots and exact PC-bound relay without debit", async () => {
  const sql = await read("backend/android-db/migrations/052_remote_client_wol_power_on.sql");
  assert.match(sql, /private\.androiddb_v0_get_client\(p_session_token\)/);
  assert.match(sql, /private\.androiddb_v0_expire_wallet\(w\.id\)/);
  assert.match(sql, /balance<1000\*coalesce\(v_coin_scale,1\)/);
  assert.match(sql, /id=pc.wol_relay_id/);
  assert.match(sql, /last_seen_at>clock_timestamp\(\)-interval '90 seconds'/);
  assert.match(sql, /INSERT INTO androiddb_v0\.wol_relay_commands/);
  assert.match(sql, /coin_debited',0/);
  assert.doesNotMatch(sql, /INSERT INTO androiddb_v0\.coin_rental_sessions/);
  assert.doesNotMatch(sql, /UPDATE androiddb_v0\.(coin_wallets|coin_lots)/);
  assert.match(sql, /remote_wol_power_audit_events/);
  assert.match(sql, /d\.last_heartbeat_at>coalesce\(cmd\.packet_sent_at,q\.requested_at\)/);
  assert.match(sql, /d\.last_ui_monitor_at>clock_timestamp\(\)-interval '45 seconds'/);
  assert.match(sql, /d\.stardesk_session_state='idle'/);
  assert.match(sql, /next_status:='pc_ready'/);
});

test("Partner referral turnover and Owner report stop at the first five lifetime top-ups per client", async () => {
  const sql = await read("backend/android-db/migrations/053_partner_first_five_topups_turnover.sql");
  const html = await read("reseller-android/app/src/main/assets/index.html");
  assert.match(sql, /row_number\(\) OVER \([\s\S]*PARTITION BY o\.rental_account_id/);
  assert.match(sql, /topup_no<=5/);
  assert.match(sql, /ranked_partner_topups/);
  assert.match(sql, /ranked_owner_partner_topups/);
  assert.match(sql, /api\.androiddb_v0_admin_partner_reporting_summary\(text,timestamp with time zone,timestamp with time zone\)/);
  assert.match(sql, /PARTNER_5_TOPUP_CAP_053_CONTEXT_ANCHOR_MISSING/);
  assert.match(sql, /PARTNER_5_TOPUP_CAP_053_REPORTING_ANCHOR_MISSING/);
  assert.match(html, /Omzet referral \(maks\. 5 top-up\/client\)/);
  assert.match(html, /Top-up ke-6 dan seterusnya[\s\S]*tidak menambah omzet maupun komisi partner/);
  assert.doesNotMatch(sql, /UPDATE androiddb_v0\.(coin_wallets|coin_lots|coin_topup_orders)/);
});

test("Android Admin, Remote and Partner retain fixed-IP TLS SNI and certificate hostname verification", async () => {
  const roots = [
    ["admin-androiddb-v0", "com/anigamesready/adminandroiddbv0"],
    ["android-client", "com/anigamesready/stardeskclient"],
    ["reseller-android", "com/anigamesready/reseller"],
    ["owner-android", "com/anigamesready/owner"]
  ];
  for (const [project, packagePath] of roots) {
    const socket = await read(project + "/app/src/main/java/" + packagePath + "/GatewayPinnedSocketFactory.java");
    const client = await read(project + "/app/src/main/java/" + packagePath + "/GatewayHttpClient.java");
    assert.match(socket, /104\.18\.13\.15/);
    assert.match(socket, /104\.18\.12\.15/);
    assert.match(socket, /SNIHostName/);
    assert.match(socket, /setServerNames/);
    assert.match(client, /GATEWAY_HOST/);
    assert.match(client, /getDefaultHostnameVerifier\(\)/);
    assert.doesNotMatch(client, /trustAll|ALLOW_ALL_HOSTNAME_VERIFIER/);
  }
});

test("WoL Relay and Windows Agent use the same pinned Gateway with normal TLS validation", async () => {
  const relayTransport = await read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/GatewayTransport.java");
  assert.match(relayTransport, /104\.18\.13\.15/);
  assert.match(relayTransport, /104\.18\.12\.15/);
  assert.match(relayTransport, /SNIHostName/);
  assert.match(relayTransport, /setServerNames/);
  assert.match(relayTransport, /getDefaultHostnameVerifier\(\)/);
  assert.doesNotMatch(relayTransport, /trustAll|ALLOW_ALL_HOSTNAME_VERIFIER/);

  const agent = await read("win-agent/Agent.Shared/AgentContracts.cs");
  assert.match(agent, /104\.18\.13\.15/);
  assert.match(agent, /104\.18\.12\.15/);
  assert.match(agent, /UseProxy = false/);
  assert.match(agent, /ConnectCallback = ConnectGatewayAsync/);
  assert.match(agent, /GatewayHost/);
  assert.doesNotMatch(agent, /ServerCertificateCustomValidationCallback/);
});

test("Cloudflare Gateway and Agent relay route identities remain unchanged", async () => {
  const gateway = await read("edge/cloudflare/ani-games-db-android-stage-gateway.mjs");
  const relay = await read("edge/cloudflare/ani-games-db-android-stage-ws-relay.mjs");
  const runbook = await read(".agents/skills/stardesk-custom/references/android-gateway-connectivity-runbook.md");
  assert.match(gateway, /\/stardesk/);
  assert.match(relay, /redmi-stardesk-custom/);
  assert.match(runbook, /\/agent\/connect\/stardesk/);
  assert.match(runbook, /redmi-stardesk-custom/);
  assert.match(runbook, /104\.18\.13\.15/);
  assert.match(runbook, /104\.18\.12\.15/);
});

test("Windows Agent combines WoL, heartbeat batching, Sleep/Hibernate and fail-closed power guard", async () => {
  const worker = await read("win-agent/Agent.Service/AgentWorker.cs");
  const service = await read("win-agent/Agent.Service/Agent.Service.csproj");
  const tray = await read("win-agent/Agent.Tray/Agent.Tray.csproj");
  const iss = await read("win-agent/installer/AniGamesReady-StarDesk-Agent.iss");
  assert.match(worker, /Version = "0\.3\.4"/);
  assert.match(worker, /RefreshWolNetworkAsync/);
  assert.match(worker, /RefreshWolRelayStatusAsync/);
  assert.match(worker, /RunPowerGuard/);
  assert.match(worker, /power_guard/);
  assert.match(worker, /ANDROIDDB_V0_AGENT_POWER_GUARD_ACTIVE/);
  assert.match(worker, /SleepWindows/);
  assert.match(worker, /HibernateWindows/);
  assert.match(worker, /ApplyPowerPolicyAsync/);
  assert.match(service, /<Version>0\.3\.4<\/Version>/);
  assert.match(tray, /<Version>0\.3\.4<\/Version>/);
  assert.match(iss, /OutputBaseFilename=Ani-Games-Ready-StarDesk-Agent-Setup-0\.3\.4-win-x64/);
});

test("Release contains a collision-free sequential migration chain DB045-053", async () => {
  const paths = [
    "045_remote_public_pc_session_estimate.sql",
    "045_partner_remote_public_pc_session_estimate.sql",
    "046_owner_pro_pc_revenue_claims.sql",
    "047_coin_meter_total_lots_fifo_projection.sql",
    "048_agent_pulse_request_batch.sql",
    "049_androiddb_v0_wol_multirelay.sql",
    "050_agent_sleep_command.sql",
    "051_agent_hibernate_auto_power_policy.sql",
    "052_remote_client_wol_power_on.sql",
    "053_partner_first_five_topups_turnover.sql"
  ];
  for (const name of paths) {
    const sql = await read("backend/android-db/migrations/" + name);
    assert.ok(sql.length > 500, "missing/empty migration " + name);
  }
});

test("All Android packages have distinct SAFE-TEST preview version identities", async () => {
  const expected = [
    ["admin-androiddb-v0/app/build.gradle", "versionCode 30", "0.5.7-remote-wol-owner-preview"],
    ["android-client/app/build.gradle", "versionCode 37", "1.0.0-remote-wol-1000coin-preview"],
    ["reseller-android/app/build.gradle", "versionCode 8", "0.2.7-partner-5topup-direct-pinned-preview"],
    ["wol-relay-android/app/build.gradle", "versionCode 2", "1.0.1-stardesk-multirelay-preview"],
    ["owner-android/app/build.gradle", "versionCode 4", "0.1.3-owner-pro-pinned-preview"]
  ];
  for (const [path, code, name] of expected) {
    const gradle = await read(path);
    assert.ok(gradle.includes(code), path + " versionCode");
    assert.ok(gradle.includes(name), path + " versionName");
  }
});
