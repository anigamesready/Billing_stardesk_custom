import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const root = new URL("../", import.meta.url);
const read = path => readFile(new URL(path, root), "utf8");
const html = await read("android-client/app/src/main/assets/index.html");
const webHtml = await read("web-remote/index.html");
const webScriptMatch = webHtml.match(/<script>([\s\S]*?)<\/script>/);
assert.ok(webScriptMatch, "Remote Web must contain one inline script");
const webScript = webScriptMatch[1];
const scriptMatch = html.match(/<script>([\s\S]*?)<\/script>/);
assert.ok(scriptMatch, "Remote Play must contain one inline script");
const script = scriptMatch[1];
const java = await read("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java");
const gradle = await read("android-client/app/build.gradle");
const manifest = await read("android-client/app/src/main/AndroidManifest.xml");

test("first successful login shows renter rules only when this User ID has not accepted locally", () => {
  assert.match(script, /const RENTER_POLICY_VERSION="renter-policy-apk-only-20261226-v1"/);
  assert.match(script, /function renterPolicyAckKey\(rentalCode\)/);
  assert.match(script, /function showRenterPolicyIfNeeded\(rentalCode\)/);
  assert.match(script, /showRenterPolicyIfNeeded\(rentalCode\)/);
  assert.ok(script.indexOf("showRenterPolicyIfNeeded(rentalCode)") < script.indexOf("startPublicPcEstimateTimers()"));
  assert.match(html, /id="firstUseRulesModal"/);
  assert.match(html, /id="firstUseRulesAcknowledge"/);
});

test("policy acceptance is stored in the APK secure local preferences, never sent to DB/API", () => {
  assert.match(script, /secretSet\(key,RENTER_POLICY_VERSION\)/);
  assert.match(script, /secretGet\(key\)!==RENTER_POLICY_VERSION/);
  assert.match(script, /function secretSet\(k,v\)/);
  assert.match(java, /AndroidKeyStore/);
  assert.match(java, /AES\/GCM\/NoPadding/);
  assert.doesNotMatch(script, /androiddb_v0_remote_policy_status/);
  assert.doesNotMatch(script, /androiddb_v0_remote_policy_acknowledge/);
  assert.doesNotMatch(script, /nativeRpc\([^)]*policy/i);
});

test("the renter popup contains all five requested rules", () => {
  for (const phrase of [
    "Dilarang menginstal atau menggunakan aplikasi remote desktop selain StarDesk",
    "akun diblokir oleh Admin",
    "tombol <b>PLAY</b>",
    "minimalkan jendela StarDesk dan jangan ditutup",
    "tombol <b>STOP</b>",
    "minimal <b>1.000 Coin</b>"
  ]) assert.ok(html.includes(phrase), "missing rule text: " + phrase);
  assert.match(html, /Persetujuan ini disimpan secara lokal di perangkat APK/);
  assert.match(script, /firstUseRulesAcknowledge/);
});

test("existing login and rental RPC names remain unchanged; no new policy RPCs are introduced", () => {
  for (const rpc of [
    "androiddb_v0_remote_login",
    "androiddb_v0_remote_refresh",
    "androiddb_v0_remote_dashboard",
    "androiddb_v0_remote_coin_wallet",
    "androiddb_v0_remote_coin_history",
    "androiddb_v0_remote_coin_create_topup",
    "androiddb_v0_remote_request_session",
    "androiddb_v0_remote_session_status",
    "androiddb_v0_remote_wol_power_on"
  ]) assert.ok(script.includes('nativeRpc("' + rpc + '"'), "existing RPC missing: " + rpc);
  assert.doesNotMatch(script, /androiddb_v0_remote_policy_/);
});

test("lot expiry remains a server value; this APK patch does not pretend to change DB expiry", () => {
  assert.match(script, /order\.expiry_days/);
  assert.ok(script.includes('" • Expired "+o.expiry_days+" hari"'));
  assert.match(gradle, /versionCode 42/);
  assert.match(gradle, /versionName "1\.0\.5-pc-inventory-cleanup"/);
  assert.match(java, /return "1\.0\.5-pc-inventory-cleanup";/);
  assert.match(manifest, /Ani Games Ready Remote 1\.0\.5 PC Inventory SAFE-TEST/);
  assert.match(manifest, /Ani Games Ready Remote 1\.0\.5 PC Inventory SAFE-TEST/);
  assert.match(java, /return "1\.0\.5-pc-inventory-cleanup";/);
});

test("Remote PC inventory excludes disabled/revoked/unpaired rows, deduplicates stable IDs and preserves WoL", () => {
  assert.match(script, /function filterPublicPcInventory\(rows\)/);
  assert.match(script, /PC_DISABLED/);
  assert.match(script, /AGENT_REVOKED/);
  assert.match(script, /AGENT_NOT_PAIRED/);
  assert.match(script, /state\.hosts=filterPublicPcInventory/);
  assert.match(script, /offline-pc-group/);
  assert.match(script, /Buka untuk POWER ON/);
});

test("offline PC panel stays open across automatic PC list rerenders on Android and Web", () => {
  for (const [label, source] of [["Android APK", script], ["Remote Web", webScript]]) {
    assert.match(source, /const existingOfflineGroup=\$\("pcList"\)\.querySelector\("\.offline-pc-group"\);/, label);
    assert.match(source, /const offlineGroupOpen=existingOfflineGroup\?existingOfflineGroup\.open:false;/, label);
    assert.match(source, /offlineGroupOpen\?\x27 open\x27:\x27\x27/, label);
    assert.ok(source.indexOf("const offlineGroupOpen=") < source.indexOf('$("pcList").innerHTML=main+offline;'), label + " must capture state before replacing the list");
    assert.doesNotThrow(() => new Function(source), label + " JavaScript must parse");
  }
});

test("Remote Play JavaScript parses", () => {
  assert.doesNotThrow(() => new Function(script));
});
