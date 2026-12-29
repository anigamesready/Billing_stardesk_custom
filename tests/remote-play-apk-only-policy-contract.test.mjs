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
  assert.match(script, /const RENTER_POLICY_VERSION="renter-policy-apk-only-20261229-v2"/);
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
  assert.doesNotMatch(script, /androiddb_v0_remote_policy_status|androiddb_v0_remote_policy_acknowledge/);
  assert.match(script, /nativeRpc\("androiddb_v0_remote_coin_expiry_policy"/);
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
  assert.match(gradle, /versionCode 43/);
  assert.match(gradle, /versionName "1\.0\.6-expiry-policy-pc-notifications"/);
  assert.match(java, /return "1\.0\.6-expiry-policy-pc-notifications";/);
  assert.match(manifest, /Ani Games Ready Remote 1\.0\.6 Expiry \+ PC Notifications SAFE-TEST/);
  assert.match(manifest, /Ani Games Ready Remote 1\.0\.6 Expiry \+ PC Notifications SAFE-TEST/);
  assert.match(java, /return "1\.0\.6-expiry-policy-pc-notifications";/);
});

test("Remote PC inventory excludes disabled/revoked/unpaired rows, deduplicates stable IDs and preserves WoL", () => {
  assert.match(script, /function filterPublicPcInventory\(rows\)/);
  assert.match(script, /PC_DISABLED/);
  assert.match(script, /AGENT_REVOKED/);
  assert.match(script, /AGENT_NOT_PAIRED/);
  assert.match(script, /const nextHosts=filterPublicPcInventory/);
  assert.match(script, /state\.hosts=nextHosts/);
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


test("DB063 Coin expiry policy is server-read, amount-based, capped at 28 days, and top-up is fail-closed until synchronized", () => {
  assert.match(script, /nativeRpc\("androiddb_v0_remote_coin_expiry_policy"/);
  assert.match(script, /policy_version==="coin-expiry-policy-063"/);
  assert.match(script, /function expiryDays\(amount\)/);
  for (const token of [
    "value<=5000","value<=10000","value<=20000","value<=30000","value<=40000",
    "day_5000","day_10000","day_20000","day_30000","day_40000","return 28",
    'expiry_policy_version!=="coin-expiry-policy-063"',
    "state.expiryPolicyReady"
  ]) assert.ok(script.includes(token), "missing DB-backed expiry policy behavior: " + token);
  assert.match(script, /Top-up ditahan: kebijakan expired DB063 belum tersinkron/);
  assert.match(script, /Masa berlaku dihitung dari nominal top-up ini dan dikonfirmasi server/);
  assert.match(script, /order\.idempotent!==true/);
});

test("PC state notifications are transition-only, in-app, and preserve existing inventory actions", () => {
  assert.match(html, /id="pcStatusNotifications"/);
  assert.match(html, /id="pcStatusEventList"/);
  assert.match(script, /function pcNotificationStatus\(host\)/);
  assert.match(script, /function notifyPcStatusChanges\(hosts\)/);
  assert.match(script, /state\.pcStatusPrimed&&previous&&previous\.key!==status\.key/);
  assert.match(script, /state\.pcStatusEvents=state\.pcStatusEvents\.slice\(0,8\)/);
  for (const token of ["IN_USE","CONNECTING","VERIFYING","OFFLINE","READY"]) {
    assert.ok(script.includes(token), "missing PC status state: " + token);
  }
  assert.match(script, /notifyPcStatusChanges\(nextHosts\)/);
  assert.match(script, /function renderPCs\(\)/);
  assert.match(script, /data-play-pc=/);
  assert.match(script, /data-wol-pc=/);
  assert.doesNotMatch(manifest, /POST_NOTIFICATIONS/);
});

test("new first-login rule explains per-top-up expiry and keeps local acknowledgement", () => {
  assert.match(script, /renter-policy-apk-only-20261229-v2/);
  assert.ok(html.includes("Setiap top-up memiliki masa berlaku sendiri sesuai nominal."));
  assert.match(script, /secretSet\(key,RENTER_POLICY_VERSION\)/);
  assert.match(java, /AndroidKeyStore/);
});
