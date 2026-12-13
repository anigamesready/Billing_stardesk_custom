import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const migration = await readFile(new URL("../backend/android-db/migrations/053_partner_first_five_topups_turnover.sql", import.meta.url), "utf8");
const partnerUi = await readFile(new URL("../reseller-android/app/src/main/assets/index.html", import.meta.url), "utf8");

test("Partner turnover uses lifetime top-up rank capped at five per rental account", () => {
  assert.match(migration, /PARTITION BY o\.rental_account_id[\s\S]*topup_no<=5/);
  assert.match(migration, /ranked_partner_topups/);
  assert.match(migration, /ranked_owner_partner_topups/);
  assert.match(migration, /PARTNER_5_TOPUP_CAP_053_CONTEXT_ANCHOR_MISSING/);
  assert.match(migration, /PARTNER_5_TOPUP_CAP_053_REPORTING_ANCHOR_MISSING/);
});

test("Partner UI explains that post-fifth top-ups are excluded from referral turnover", () => {
  assert.match(partnerUi, /Omzet referral \(maks\. 5 top-up\/client\)/);
  assert.match(partnerUi, /Top-up ke-6 dan seterusnya/);
});

test("migration does not alter Coin wallet/lot/top-up credit rows", () => {
  assert.doesNotMatch(migration, /UPDATE androiddb_v0\.(coin_wallets|coin_lots|coin_topup_orders)/);
  assert.doesNotMatch(migration, /DELETE FROM androiddb_v0\.(coin_wallets|coin_lots|coin_topup_orders)/);
});
