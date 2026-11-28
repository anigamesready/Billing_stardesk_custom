import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/034_anicoin_value_x1000.sql");
const server = read("backend/android-db/server/server.mjs");
const remote = read("android-client/app/src/main/assets/index.html");
const remoteJava = read("android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java");
const remoteGradle = read("android-client/app/build.gradle");
const remoteManifest = read("android-client/app/src/main/AndroidManifest.xml");
const admin = read("admin-androiddb-v0/app/src/main/assets/index.html");
const adminJava = read("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java");
const adminGradle = read("admin-androiddb-v0/app/build.gradle");
const adminManifest = read("admin-androiddb-v0/app/src/main/AndroidManifest.xml");
const upgrader = read("backend/android-db/termux/upgrade-stardesk-coin-x1000-034.sh");

test("Denomination x1000 is independent of x100 precision and is idempotent", () => {
  assert.match(migration, /ADD COLUMN IF NOT EXISTS coin_value_multiplier integer NOT NULL DEFAULT 1/);
  assert.match(migration, /coin_value_multiplier IN \(1,1000\)/);
  assert.match(migration, /IF current_scale<>100/);
  assert.match(migration, /IF current_multiplier=1000 THEN/);
  assert.match(migration, /IF current_multiplier<>1 THEN/);
  assert.match(migration, /SET coin_value_multiplier=1000/);
  assert.match(migration, /LOCK TABLE[\s\S]*IN ACCESS EXCLUSIVE MODE/);
});

test("Every stored Coin domain is redenominated exactly once while Rupiah/expiry fields stay unchanged", () => {
  for (const table of [
    "coin_wallets", "coin_topup_orders", "coin_lots", "coin_ledger",
    "pc_coin_rates", "sessions", "rental_pcs", "coin_rental_sessions",
    "coin_session_billing_events"
  ]) assert.match(migration, new RegExp("UPDATE androiddb_v0\\." + table));
  for (const column of [
    "balance=balance\\*1000",
    "coin_amount=coin_amount\\*1000",
    "original_coins=original_coins\\*1000",
    "remaining_coins=remaining_coins\\*1000",
    "amount_coins=amount_coins\\*1000",
    "balance_after=balance_after\\*1000",
    "hourly_coins=hourly_coins\\*1000",
    "reserved_coins=reserved_coins\\*1000",
    "debited_coins=debited_coins\\*1000",
    "hourly_coin_units=hourly_coin_units\\*1000",
    "debited_coin_units=debited_coin_units\\*1000",
    "charged_coin_units=charged_coin_units\\*1000"
  ]) assert.match(migration, new RegExp(column));
  assert.doesNotMatch(migration, /UPDATE androiddb_v0\\.coin_topup_orders[^;]*amount_rupiah\\s*=/);
  assert.doesNotMatch(migration, /UPDATE androiddb_v0\\.coin_lots[^;]*expires_at\\s*=/);
  assert.doesNotMatch(migration, /UPDATE androiddb_v0\\.coin_topup_orders[^;]*expires_at\\s*=/);
});

test("Top-up formula produces 37,500 Coin for Rp5,000 and expiry uses the same multiplier", () => {
  assert.match(migration, /coins:=round\(p_amount_rupiah::numeric\*60\*unit_scale\*value_multiplier\/8000,8\)/);
  assert.match(migration, /projected<300\*unit_scale\*value_multiplier/);
  assert.match(migration, /projected<600\*unit_scale\*value_multiplier/);
  assert.match(migration, /projected<900\*unit_scale\*value_multiplier/);
  assert.match(migration, /projected<1200\*unit_scale\*value_multiplier/);
});

test("Default GPU tariffs preserve Rupiah and display the new x1000 Coin values", () => {
  assert.match(migration, /GTX 1050' THEN rupiah:=6000; coins:=45\*unit_scale\*value_multiplier/);
  assert.match(migration, /GTX 1660' THEN rupiah:=6000; coins:=45\*unit_scale\*value_multiplier/);
  assert.match(migration, /RTX 3060' THEN rupiah:=7000; coins:=52\.5\*unit_scale\*value_multiplier/);
  assert.match(migration, /RTX 5060' THEN rupiah:=8000; coins:=60\*unit_scale\*value_multiplier/);
  assert.match(migration, /'hourly_coins',coins\/unit_scale/);
  assert.match(migration, /hourly_coin_units=hourly_coin_units\*1000/);
});

test("Legacy tariff clients cannot silently write the old x100 values", () => {
  assert.match(migration, /ANDROIDDB_V0_HOURLY_COIN_X1000_REQUIRED/);
  assert.match(migration, /p_hourly_coin_units NOT BETWEEN 100000 AND 100000000/);
  assert.match(migration, /coin_units:=4500000/);
  assert.match(migration, /coin_units:=5250000/);
  assert.match(migration, /coin_units:=6000000/);
  assert.match(migration, /androiddb_v0_admin_agent_pair_manual_x100_legacy/);
  assert.match(migration, /androiddb_v0_admin_agent_update_pc_manual_x100_legacy/);
});

test("API decorates Admin and Remote Coin responses with one denomination contract", () => {
  assert.match(migration, /CREATE OR REPLACE FUNCTION api\.androiddb_v0_coin_response_metadata/);
  assert.match(migration, /'coin_unit_scale',c\.coin_scale/);
  assert.match(migration, /'coin_value_multiplier',c\.coin_value_multiplier/);
  for (const name of [
    "androiddb_v0_admin_dashboard", "androiddb_v0_admin_wallet",
    "androiddb_v0_admin_agent_list", "androiddb_v0_admin_agent_pair",
    "androiddb_v0_admin_agent_update_pc", "androiddb_v0_remote_dashboard",
    "androiddb_v0_remote_session_status", "androiddb_v0_remote_coin_wallet",
    "androiddb_v0_remote_coin_history", "androiddb_v0_remote_coin_create_topup"
  ]) assert.match(server, new RegExp(name + "[\\s\\S]{0,240}androiddb_v0_coin_response_metadata"));
  const requestStart=server.indexOf('if (name === "androiddb_v0_remote_request_session")');
  const requestEnd=server.indexOf('if (name === "androiddb_v0_admin_agent_pair"',requestStart);
  const requestRoute=server.slice(requestStart,requestEnd);
  assert.match(requestRoute,/androiddb_v0_coin_response_metadata\(api\.androiddb_v0_remote_request_session/);
});

test("Remote calculates and displays x1000 nominal Coin with x100 fractional precision", () => {
  assert.match(remote, /const COIN_UNIT_SCALE=100/);
  assert.match(remote, /const COIN_VALUE_MULTIPLIER=1000/);
  assert.match(remote, /function coinFor\(n\)[\s\S]*60\/8000[\s\S]*COIN_UNIT_SCALE\*COIN_VALUE_MULTIPLIER/);
  assert.match(remote, /function coinText\(units\)\{return dec\(\(Number\(units\)\|\|0\)\/COIN_UNIT_SCALE\)\}/);
  assert.match(remote, /const multipliers=\[dashboard\.coin_value_multiplier,wallet\.coin_value_multiplier,history\.coin_value_multiplier\]/);
  assert.match(remote, /multipliers\.every\(value=>value===COIN_VALUE_MULTIPLIER\)/);
  assert.match(remote, /SALDO AniCoin ×1000 • ANDROID DB/);
  assert.match(remote, /300\*scale/);
});

test("Top-up calculator and Admin tariff parser produce the exact x1000 units", () => {
  const remoteCoinFor = remote.match(/function coinFor\(n\)\{[^}]*\}/)?.[0];
  assert.ok(remoteCoinFor,"Remote coinFor function is present");
  const topupUnits = runInNewContext(
    "(()=>{const COIN_UNIT_SCALE=100;const COIN_VALUE_MULTIPLIER=1000;" + remoteCoinFor + ";return coinFor(5000)})()"
  );
  assert.equal(topupUnits,3750000);

  const parser = admin.match(/function parseManualCoinUnits\(raw\)\{[\s\S]*?\n\}/)?.[0];
  assert.ok(parser,"Admin tariff parser is present");
  const parse = value => runInNewContext(
    "(()=>{const COIN_UNIT_SCALE=100;const val=x=>String(x);" + parser + ";return parseManualCoinUnits(" + JSON.stringify(value) + ")})()"
  );
  assert.equal(parse("45.000"),4500000);
  assert.equal(parse("52.500"),5250000);
  assert.equal(parse("60.000"),6000000);
  assert.equal(parse("6.000"),600000);
  assert.throws(()=>parse("60"),/Tarif AniCoin x1000 minimal/);
  assert.throws(()=>parse("52,5"),/Tarif AniCoin x1000 minimal/);
});
test("Admin wallet/history and tariff forms use the same x1000 display and internal x100 precision", () => {
  assert.match(admin, /const COIN_UNIT_SCALE=100/);
  assert.match(admin, /const COIN_VALUE_MULTIPLIER=1000/);
  assert.match(admin, /function coin\(value\)[\s\S]*num\(value\)\/COIN_UNIT_SCALE/);
  assert.match(admin, /function formatCoinUnits\(units\)[\s\S]*\/COIN_UNIT_SCALE/);
  assert.match(admin, /Tarif AniCoin x1000 \/ jam/);
  assert.ok(admin.includes("45.000 / 52.500 / 60.000"));
  assert.match(admin, /COIN_DENOMINATION_MISMATCH/);
  assert.match(admin, /replace\(\/\\\.\/g,""\)/);
  assert.match(admin, /units<100000/);
});

test("Remote 0.8.0 and Admin 0.4.0 test APKs are separate from installed fallback packages", () => {
  assert.match(remoteGradle, /applicationId "com\.anigamesready\.stardeskclient\.coinx1000test\.recoverytest"/);
  assert.match(remoteGradle, /versionCode 17/);
  assert.match(remoteGradle, /versionName "0\.8\.0-coin-x1000-browser"/);
  assert.match(remoteManifest, /Ani Games Ready Remote Coin x1000 Browser 0\.8\.0/);
  assert.match(remoteJava, /return "0\.8\.0-coin-x1000-browser"/);
  assert.match(adminGradle, /applicationId "com\.anigames\.billingadmin\.coinx1000test"/);
  assert.match(adminGradle, /versionCode 13/);
  assert.match(adminGradle, /versionName "0\.4\.0-anicoin-x1000"/);
  assert.match(adminManifest, /Ani Games Admin AniCoin x1000 0\.4\.0/);
  assert.match(adminJava, /0\.4\.0-anicoin-x1000/);
});

test("StarDesk HTTPS invite uses implicit Android VIEW resolution then browser fallback", () => {
  assert.ok(remote.includes("native.openStarDeskInviteInBrowser(invite)"));
  assert.ok(remote.includes("BUKA UNDANGAN DI BROWSER / STAR DESK"));
  assert.doesNotMatch(remote, /window\.location\.href=invite/);
  const start=remoteJava.indexOf("@JavascriptInterface public void openStarDeskInviteInBrowser(String rawUrl)");
  const end=remoteJava.indexOf("@JavascriptInterface",start+30);
  const body=remoteJava.slice(start,end);
  assert.ok(start>=0&&end>start);
  assert.match(body,/isAllowedStarDeskInvite\(invite\)/);
  assert.match(body,/new Intent\(Intent\.ACTION_VIEW,invite\)/);
  assert.match(body,/Intent\.CATEGORY_BROWSABLE/);
  assert.doesNotMatch(body,/setPackage\("com\.stardesk"\)/);
  assert.match(remoteJava,/private void launchStarDeskInvite\(Uri invite\)/);
  assert.match(remoteJava,/"app\.stardesk\.net"/);
});

test("Termux updater is limited to StarDesk DB/API, backs up once, and recognizes 033/034 safely", () => {
  assert.match(upgrader,/DB_NAME="stardesk_custom_v0"/);
  assert.match(upgrader,/API_PORT="8789"/);
  assert.match(upgrader,/SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(upgrader,/androiddb_v0_031_stardesk_coin_sessions/);
  assert.match(upgrader,/androiddb_v0_032_stardesk_host_state_recovery/);
  assert.match(upgrader,/androiddb_v0_033_remote_session_reservation_recovery/);
  assert.match(upgrader,/androiddb_v0_034_anicoin_value_x1000/);
  assert.match(upgrader,/MIGRATION_032=/);
  assert.match(upgrader,/MIGRATION_033=/);
  assert.match(upgrader,/stardesk_session_active,false/);
  assert.match(upgrader,/DB_LEVEL=32/);
  assert.match(upgrader,/DB_LEVEL=33/);
  assert.match(upgrader,/pg_dump[\s\S]*--format=custom/);
  assert.match(upgrader,/coin_value_multiplier=1000/);
  assert.match(upgrader,/androiddb_v0_remote_coin_create_topup/);
  assert.doesNotMatch(upgrader,/sv restart (postgres|ani-games-ready-api|relay)/);
});
