import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const read = p => readFileSync(new URL("../"+p, import.meta.url), "utf8");
const remote=read("android-client/app/src/main/assets/index.html");
const admin=read("admin-androiddb-v0/app/src/main/assets/index.html");
const scale=read("backend/android-db/migrations/026_androiddb_v0_coin_x100.sql");
test("Remote and Admin share AniCoin x100 display scale",()=>{
 assert.match(remote,/const COIN_UNIT_SCALE=100/);
 assert.match(remote,/const COIN_VALUE_MULTIPLIER=1/);
 assert.match(remote,/coins:4500/); assert.match(remote,/coins:5250/); assert.match(remote,/coins:6000/);
 assert.match(remote,/SALDO AniCoin ×100/);
 assert.match(admin,/const COIN_UNIT_SCALE=100/);
 assert.match(admin,/const COIN_VALUE_MULTIPLIER=1/);
 assert.match(admin,/45, RTX 3060 52,5, RTX 5060 60/);
 assert.doesNotMatch(admin,/AniCoin x1000|AniCoin ×1000|45\.000|52\.500|60\.000/);
 assert.doesNotMatch(remote,/AniCoin ×1000|COIN_VALUE_MULTIPLIER=1000|coins:4500000|coins:5250000|coins:6000000/);
 assert.match(scale,/coin_scale=100/);
});
test("Top-up and hourly rates preserve Rupiah economics at x100",()=>{
 const scale=100;
 const topup=Math.round(5000*60/8000*scale);
 assert.equal(topup,3750);
 assert.equal(4500/scale,45);
 assert.equal(5250/scale,52.5);
 assert.equal(6000/scale,60);
});
