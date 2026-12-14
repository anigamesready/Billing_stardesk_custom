import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const root = new URL("../", import.meta.url);
const html = await readFile(new URL("android-client/app/src/main/assets/index.html", root), "utf8");
const gradle = await readFile(new URL("android-client/app/build.gradle", root), "utf8");
const manifest = await readFile(new URL("android-client/app/src/main/AndroidManifest.xml", root), "utf8");
const java = await readFile(new URL("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java", root), "utf8");

test("Remote PC action uses POWER ON label, not legacy Relay On", () => {
  assert.match(html, /POWER ON/);
  assert.doesNotMatch(html, /RELAY ON/i);
});

test("Power On progress clearly tells renters the PC is booting and keeps the card locked", () => {
  assert.match(html, /PC sedang booting/);
  assert.match(html, /BOOTING\.\.\./);
  assert.match(html, /pc-wol-progress/);
  assert.match(html, /pointer-events:none/);
  assert.match(html, /remoteWakeIsTerminal/);
  assert.match(html, /ANDROIDDB_V0_REMOTE_WOL_SESSION_BUSY/);
  assert.match(html, /setRemoteWakeServerBusy/);
  assert.match(html, /150000/);
});

test("First successful login shows a one-time renter rules dialog", () => {
  assert.match(html, /Aturan Bermain Remote Play/);
  assert.match(html, /remote_play_rules_ack_v1/);
  for (const phrase of [
    "Pastikan saldo Coin aktif",
    "Mulai sesi lewat tombol PLAY",
    "Perbarui link atau kode yang kedaluwarsa",
    "Minimalkan StarDesk setelah masuk",
    "Jangan tutup aplikasi StarDesk",
    "Jangan gunakan aplikasi remote lain",
    "Akhiri sesi dengan Disconnect"
  ]) assert.ok(html.includes(phrase), "missing renter rule: " + phrase);
  assert.match(html, /showFirstUseRules\(\);/);
  assert.match(html, /firstUseRulesAcknowledge/);
});

test("Candidate version is consistent across Android package metadata and native bridge", () => {
  assert.match(gradle, /versionCode 39/);
  assert.match(gradle, /versionName "1\.0\.2-remote-poweron-rules-preview"/);
  assert.match(manifest, /Ani Games Ready Remote 1\.0\.2 Power On Rules SAFE-TEST/);
  assert.match(java, /getAppVersion\(\)\{return "1\.0\.2-remote-poweron-rules-preview";\}/);
  assert.match(gradle, /applicationId "com\.anigamesready\.stardeskclient\.coinrp10"/);
  assert.match(gradle, /applicationIdSuffix "\.optimization"/);
});
