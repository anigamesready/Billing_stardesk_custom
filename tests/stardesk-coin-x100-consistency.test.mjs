import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const read = p => readFileSync(new URL("../"+p, import.meta.url), "utf8");
const remote=read("android-client/app/src/main/assets/index.html");
const admin=read("admin-androiddb-v0/app/src/main/assets/index.html");
const migration=read("backend/android-db/migrations/034_anicoin_nominal_x100.sql");

test("Remote and Admin use one whole-Coin nominal scale x100",()=>{
  assert.match(remote,/const COIN_UNIT_SCALE=100/);
  assert.match(remote,/const COIN_VALUE_MULTIPLIER=100/);
  assert.match(remote,/SALDO AniCoin ×100/);
  assert.match(remote,/coin_value_multiplier/);
  assert.match(admin,/const COIN_UNIT_SCALE=100/);
  assert.match(admin,/const COIN_VALUE_MULTIPLIER=100/);
  assert.match(admin,/4\.500, RTX 3060 5\.250, RTX 5060 6\.000/);
  assert.doesNotMatch(remote,/COIN_VALUE_MULTIPLIER=1;/);
  assert.doesNotMatch(admin,/COIN_VALUE_MULTIPLIER=1;/);
  assert.doesNotMatch(admin,/Tarif.*52,5/);
});

test("Rp top-up amounts map to whole Coin integers, without decimal separators",()=>{
  const coinFor = remote.match(/function coinFor\(n\)\{[^}]*\}/)?.[0];
  const coinDisplay = remote.match(/function coinDisplay\(value\)\{[^}]*\}/)?.[0];
  const coinText = remote.match(/function coinText\(units\)\{[^}]*\}/)?.[0];
  assert.ok(coinFor&&coinDisplay&&coinText);
  const script = "(()=>{const COIN_UNIT_SCALE=100;const COIN_VALUE_MULTIPLIER=100;"+coinFor+";"+coinDisplay+";"+coinText+";return [coinFor(5000),coinText(coinFor(5000)),coinFor(10000),coinText(coinFor(10000)),coinFor(15000),coinText(coinFor(15000)),coinFor(20000),coinText(coinFor(20000))]})()";
  assert.deepEqual(runInNewContext(script),[375000,"3.750",750000,"7.500",1125000,"11.250",1500000,"15.000"]);
});

test("Admin PC tariff input accepts integers/grouped thousands only",()=>{
  const parser=admin.match(/function parseManualCoinUnits\(raw\)\{[\s\S]*?\n\}/)?.[0];
  assert.ok(parser);
  const parse=value=>runInNewContext("(()=>{const COIN_UNIT_SCALE=100;const val=x=>String(x);"+parser+";return parseManualCoinUnits("+JSON.stringify(value)+")})()");
  assert.equal(parse("4500"),450000);
  assert.equal(parse("4.500"),450000);
  assert.equal(parse("5.250"),525000);
  assert.equal(parse("6.000"),600000);
  assert.throws(()=>parse("60,5"),/bilangan bulat tanpa koma/);
  assert.throws(()=>parse("52,5"),/bilangan bulat tanpa koma/);
});

test("Database migration applies exactly x100 to all Coin balances, lots, ledgers, rates and sessions once",()=>{
  assert.match(migration,/coin_value_multiplier IN \(1,100\)/);
  assert.match(migration,/current_scale<>100/);
  assert.match(migration,/IF current_multiplier=100 THEN/);
  assert.match(migration,/IF current_multiplier<>1 THEN/);
  for(const field of [
    "balance=balance*100","coin_amount=coin_amount*100",
    "original_coins=original_coins*100","remaining_coins=remaining_coins*100",
    "amount_coins=amount_coins*100","balance_after=balance_after*100",
    "hourly_coins=hourly_coins*100","reserved_coins=reserved_coins*100",
    "debited_coins=debited_coins*100","hourly_coin_units=hourly_coin_units*100",
    "debited_coin_units=debited_coin_units*100","charged_coin_units=charged_coin_units*100"
  ]) assert.ok(migration.includes(field),"missing migration field: "+field);
  assert.match(migration,/SET coin_value_multiplier=100/);
  assert.match(migration,/NOT BETWEEN 100000 AND 100000000/);
  assert.match(migration,/ANDROIDDB_V0_HOURLY_COIN_WHOLE_X100_REQUIRED/);
  assert.doesNotMatch(migration,/\*1000|coin_value_multiplier=1000|value_multiplier<>1000/);
});

test("DB top-up formula and tariffs match the user's whole-Coin examples",()=>{
  assert.match(migration,/coins:=round\(p_amount_rupiah::numeric\*60\*unit_scale\*value_multiplier\/8000,8\)/);
  assert.match(migration,/WHEN 'GTX 1050' THEN rupiah:=6000; coins:=45\*unit_scale\*value_multiplier/);
  assert.match(migration,/WHEN 'GTX 1660' THEN rupiah:=6000; coins:=45\*unit_scale\*value_multiplier/);
  assert.match(migration,/WHEN 'RTX 3060' THEN rupiah:=7000; coins:=52\.5\*unit_scale\*value_multiplier/);
  assert.match(migration,/WHEN 'RTX 5060' THEN rupiah:=8000; coins:=60\*unit_scale\*value_multiplier/);
  assert.match(migration,/projected<300\*unit_scale\*value_multiplier/);
});
