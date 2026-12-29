import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const root = new URL("../", import.meta.url);
const read = path => readFile(new URL(path, root), "utf8");
const adminHtml = await read("admin-androiddb-v0/app/src/main/assets/index.html");
const server = await read("backend/android-db/server/server.mjs");
const migration = await read("backend/android-db/migrations/063_coin_expiry_policy_settings.sql");
const gradle = await read("admin-androiddb-v0/app/build.gradle");
const manifest = await read("admin-androiddb-v0/app/src/main/AndroidManifest.xml");

test("Owner Admin settings screen exposes all six expiry tiers and immutable 28-day cap", () => {
  for (const id of [
    "coinExpiryDay5000","coinExpiryDay10000","coinExpiryDay20000",
    "coinExpiryDay30000","coinExpiryDay40000","coinExpiryDayOver40000",
    "coinExpiryPolicyMeta"
  ]) assert.ok(adminHtml.includes('id="'+id+'"'), "missing Admin expiry setting: "+id);
  assert.match(adminHtml, /async function loadCoinExpiryPolicy\(\)/);
  assert.match(adminHtml, /async function saveCoinExpiryPolicy\(\)/);
  assert.match(adminHtml, /p_day_over_40000:28/);
  assert.match(adminHtml, /value="28" readonly/);
  assert.match(adminHtml, /Perubahan hanya berlaku untuk order top-up baru/);
  assert.match(adminHtml, /max="28"/);
});

test("Owner Admin calls the exact DB063 get/set RPCs and backend allowlist maps them", () => {
  assert.match(adminHtml, /api\("androiddb_v0_admin_coin_expiry_policy_get"/);
  assert.match(adminHtml, /api\("androiddb_v0_admin_coin_expiry_policy_set"/);
  for (const route of [
    "androiddb_v0_admin_coin_expiry_policy_get:",
    "androiddb_v0_admin_coin_expiry_policy_set:",
    "androiddb_v0_remote_coin_expiry_policy:"
  ]) assert.ok(server.includes(route), "server RPC allowlist missing "+route);
  assert.match(adminHtml, /if\(!isOwner\(adminContext\)\)throw new Error/);
});

test("DB063 stores default tiers and only changes the actual expiry of newly created top-up orders", () => {
  for (const token of [
    "day_5000 smallint NOT NULL DEFAULT 3",
    "day_10000 smallint NOT NULL DEFAULT 5",
    "day_20000 smallint NOT NULL DEFAULT 7",
    "day_30000 smallint NOT NULL DEFAULT 15",
    "day_40000 smallint NOT NULL DEFAULT 21",
    "day_over_40000 smallint NOT NULL DEFAULT 28",
    "max_days smallint NOT NULL DEFAULT 28",
    "COIN_EXPIRY_POLICY_INVALID_DAYS",
    "COIN_EXPIRY_POLICY_INVALID_ORDER",
    "COIN_EXPIRY_POLICY_TOPUP_063",
    "COIN_EXPIRY_POLICY_ADMIN_SET_063",
    "existing_orders_and_lots_unchanged"
  ]) assert.ok(migration.includes(token), "DB063 missing contract: "+token);
  assert.match(migration, /WHEN p_amount_rupiah<=5000 THEN p\.day_5000/);
  assert.match(migration, /WHEN p_amount_rupiah<=10000 THEN p\.day_10000/);
  assert.match(migration, /WHEN p_amount_rupiah<=20000 THEN p\.day_20000/);
  assert.match(migration, /WHEN p_amount_rupiah<=30000 THEN p\.day_30000/);
  assert.match(migration, /WHEN p_amount_rupiah<=40000 THEN p\.day_40000/);
  assert.match(migration, /ELSE p\.day_over_40000/);
});

test("Admin v0.5.9 SAFE-TEST identity is isolated and preserves the existing app package lineage", () => {
  assert.match(gradle, /versionCode 32/);
  assert.match(gradle, /versionName "0\.5\.9-coin-expiry-settings"/);
  assert.match(gradle, /applicationId "com\.anigames\.billingadmin\.coinrp10\.fix052"/);
  assert.match(manifest, /Ani Games Admin Coin \+ Owner Pro 0\.5\.9 SAFE-TEST/);
});
