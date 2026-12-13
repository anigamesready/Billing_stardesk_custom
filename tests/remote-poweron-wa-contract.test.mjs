import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const html = read("android-client/app/src/main/assets/index.html");
const gradle = read("android-client/app/build.gradle");
const manifest = read("android-client/app/src/main/AndroidManifest.xml");
const java = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java");

test("Power On button is shown only for an inactive Agent PC", () => {
  const start = html.indexOf("function renderPCs(){");
  const end = html.indexOf("function validateInviteUrl(", start);
  const renderer = html.slice(start, end);
  assert.ok(start >= 0 && end > start);
  assert.match(renderer, /reason==="AGENT_OFFLINE"&&!agentOnline&&!connected&&!pending&&!hostActiveWithoutCoin/);
  assert.match(renderer, /data-poweron-pc=/);
  assert.match(renderer, /data-wol-pc=/);
  assert.match(renderer, /POWER ON/);
  assert.match(renderer, /data-play-pc=/);
});

test("WhatsApp request carries the logged-in User ID, selected PC and current wallet Coin", () => {
  const start = html.indexOf("function requestPowerOnPc(pcId){");
  const end = html.indexOf("function renderPCs(){", start);
  const handler = html.slice(start, end);
  assert.ok(start >= 0 && end > start);
  for (const token of [
    "state.rentalCode",
    "pc.device_name||pc.client_id",
    "coinText(state.balance)",
    '"User ID: "+userId',
    '"PC dipilih: "+pcName',
    '"Saldo AniCoin: "+coinText(state.balance)+" Coin"',
    '"Status PC: OFFLINE"',
    "PERMINTAAN POWER ON PC - ANI GAMES READY",
    "if(native?.openWhatsApp){native.openWhatsApp(message);return}",
    "wa.me/6282298316902",
    "encodeURIComponent(message)"
  ]) assert.ok(handler.includes(token), "Missing Power On message field/action: " + token);
  assert.doesNotMatch(handler, /nativeRpc\(/, "Power On must not call a new DB RPC");
});

test("PC list delegates Power On separately from the existing PLAY action", () => {
  assert.ok(html.includes('e.target.closest("[data-wol-pc]")'));
  assert.ok(html.includes("requestRemoteWakeViaRelay(relay.dataset.wolPc)"));
  assert.ok(html.includes('e.target.closest("[data-poweron-pc]")'));
  assert.ok(html.includes("requestPowerOnPc(power.dataset.poweronPc)"));
  assert.ok(html.includes('e.target.closest("[data-play-pc]")'));
  assert.ok(html.includes("startRemoteSession(b.dataset.playPc)"));
});

test("Feature reuses the existing native WhatsApp bridge and destination", () => {
  assert.ok(java.includes("openWhatsApp(String message)"));
  assert.ok(java.includes("https://wa.me/6282298316902?text="));
  assert.ok(html.includes("native?.openWhatsApp"));
  assert.ok(html.includes("native.openWhatsApp(message)"));
});

test("Remote SAFE-TEST identity is incremented without replacing the installed package", () => {
  assert.match(gradle, /applicationId "com\.anigamesready\.stardeskclient\.coinrp10"/);
  assert.match(gradle, /applicationIdSuffix "\.optimization"/);
  assert.match(gradle, /versionCode 37/);
  assert.match(gradle, /versionName "1\.0\.0-remote-wol-1000coin-preview"/);
  assert.match(manifest, /Ani Games Ready Remote 1\.0\.0 Remote WoL SAFE-TEST/);
  assert.match(java, /getAppVersion\(\)\{return "1\.0\.0-remote-wol-1000coin-preview";\}/);
});
