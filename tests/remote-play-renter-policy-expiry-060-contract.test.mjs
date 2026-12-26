import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const root = new URL("../", import.meta.url);
const read = async path => readFile(new URL(path, root), "utf8");
const html = await read("android-client/app/src/main/assets/index.html");
const scriptMatch = html.match(/<script>([\s\S]*?)<\/script>/);
assert.ok(scriptMatch, "Remote Play has one inline JavaScript block");
const script = scriptMatch[1];
const migration = await read("backend/android-db/migrations/060_remote_renter_policy_and_coin_expiry.sql");
const api = await read("backend/android-db/server/server.mjs");
const gradle = await read("android-client/app/build.gradle");
const manifest = await read("android-client/app/src/main/AndroidManifest.xml");
const java = await read("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java");

test("Remote Play expiry preview follows the agreed Coin tiers", () => {
  const start = script.indexOf("function expiryDays(");
  const end = script.indexOf("\n}", start);
  assert.ok(start >= 0 && end > start, "expiryDays helper exists");
  const expiryDays = new Function(script.slice(start, end + 2) + "; return expiryDays;")();
  const cases = [
    [0,3],[500,3],[1000,3],[1000.01,5],[2000,5],[2000.01,7],
    [3000,7],[3000.01,15],[4000,15],[4000.01,19],
    [5000,19],[5000.01,23],[6000,23],[6000.01,27],
    [7000,27],[7000.01,30],[100000,30]
  ];
  for (const [coins, expected] of cases) {
    assert.equal(expiryDays(coins), expected, "expiry tier for " + coins + " Coin");
  }
});

test("DB060 enforces expiry tiers at the authoritative top-up RPC", () => {
  for (const tier of [
    "projected<=1000*unit_scale",
    "projected<=2000*unit_scale",
    "projected<=3000*unit_scale",
    "projected<=4000*unit_scale",
    "projected<=5000*unit_scale",
    "projected<=6000*unit_scale",
    "projected<=7000*unit_scale"
  ]) assert.ok(migration.includes(tier), "missing SQL tier " + tier);
  assert.match(migration, /REMOTE_COIN_EXPIRY_POLICY060_POSTCHECK_FAILED/);
  assert.match(migration, /STAR_DESK_REMOTE_COIN_EXPIRY_POLICY_060/);
  assert.doesNotMatch(migration, /UPDATE\s+androiddb_v0\.(?:coin_lots|coin_wallets|coin_topup_orders)/i);
});

test("coin-lot expiry remains independent and existing lots are not extended", () => {
  assert.match(migration, /Each approved top-up still receives its own lot/);
  assert.match(migration, /already-created lots are never extended/);
  assert.match(migration, /private\.androiddb_v0_get_client/);
  assert.match(migration, /private\.androiddb_v0_expire_wallet/);
  assert.match(migration, /projected:=current_balance\+coins/);
});

test("login policy is displayed before renter starts and acceptance is server-recorded", () => {
  for (const phrase of [
    "Dilarang memasang atau menggunakan aplikasi remote desktop selain StarDesk",
    "dapat menyebabkan akun diblokir (ban)",
    "Tekan tombol <b>PLAY</b>",
    "minimalkan jendela StarDesk dan jangan ditutup",
    "menu <b>Counter Coin</b> di PC lalu tekan <b>STOP</b>",
    "saldo minimal <b>1.000 AniCoin</b>"
  ]) assert.ok(html.includes(phrase), "missing rules popup text: " + phrase);
  assert.ok(script.includes('nativeRpc("androiddb_v0_remote_policy_status"'));
  assert.ok(script.includes('nativeRpc("androiddb_v0_remote_policy_acknowledge"'));
  assert.ok(script.includes('if(!policyStatus?.accepted)$("firstUseRulesModal").classList.remove("hidden")'));
  assert.ok(script.includes('$("firstUseRulesAcknowledge").addEventListener("click",acknowledgeFirstUseRules)'));
  assert.match(migration, /UNIQUE \(rental_account_id,policy_version\)/);
  assert.match(migration, /remote_renter_policy_acknowledged/);
  assert.match(api, /androiddb_v0_remote_policy_status:/);
  assert.match(api, /androiddb_v0_remote_policy_acknowledge:/);
});

test("DB060 blocks PLAY and POWER ON until policy acknowledgement is stored", () => {
  assert.match(migration, /private\.androiddb_v0_require_remote_policy_ack/);
  assert.match(migration, /api\.androiddb_v0_remote_request_session\(text,uuid,text\)/);
  assert.match(migration, /api\.androiddb_v0_remote_wol_power_on\(text,uuid,text\)/);
  assert.match(migration, /REMOTE_RENTER_POLICY_ACK_REQUIRED/);
  assert.match(migration, /REMOTE_RENTER_POLICY060_ENFORCEMENT_POSTCHECK_FAILED/);
});

test("Power On minimum is already enforced in API and DB, not only in the popup", async () => {
  const wol = await read("backend/android-db/migrations/052_remote_client_wol_power_on.sql");
  assert.match(wol, /balance<1000\*coalesce\(v_coin_scale,1\)/);
  assert.match(wol, /'coin_debited',0/);
  assert.doesNotMatch(wol, /UPDATE\s+androiddb_v0\.(?:coin_wallets|coin_lots)/i);
});

test("APK version metadata is consistent across Gradle, Android label and native bridge", () => {
  assert.match(gradle, /versionCode 41/);
  assert.match(gradle, /versionName "1\.0\.4-remote-renter-policy-expiry"/);
  assert.match(manifest, /Ani Games Ready Remote 1\.0\.4 Renter Policy SAFE-TEST/);
  assert.match(java, /return "1\.0\.4-remote-renter-policy-expiry";/);
});

test("Remote Play JavaScript parses", () => {
  assert.doesNotThrow(() => new Function(script));
});
