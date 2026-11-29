import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const read = p => readFileSync(new URL("../"+p, import.meta.url), "utf8");
const remote=read("android-client/app/src/main/assets/index.html");
const admin=read("admin-androiddb-v0/app/src/main/assets/index.html");
const migration=read("backend/android-db/migrations/034_anicoin_rp10.sql");

test("Remote and Admin share the fixed Rp10 per AniCoin denomination",()=>{
  assert.match(remote,/const COIN_UNIT_SCALE=100/);
  assert.match(remote,/const COIN_PRICE_RUPIAH=10/);
  assert.match(remote,/coin_price_rupiah/);
  assert.match(admin,/const COIN_UNIT_SCALE=100/);
  assert.match(admin,/const COIN_PRICE_RUPIAH=10/);
  assert.match(admin,/coin_price_rupiah/);
  assert.doesNotMatch(remote,/COIN_VALUE_MULTIPLIER|coin_value_multiplier|SALDO AniCoin ×100/);
  assert.doesNotMatch(admin,/COIN_VALUE_MULTIPLIER|coin_value_multiplier|Coin x100/);
});

test("All six top-up package labels and calculated coin balances match Rp10 per Coin",()=>{
  const packagePairs=[[5000,500],[10000,1000],[15000,1500],[20000,2000],[25000,2500],[50000,5000]];
  for(const [rupiah,coins] of packagePairs){
    assert.match(remote,new RegExp('data-amount="'+rupiah+'"'));
    assert.ok(remote.includes(coins.toLocaleString("id-ID")+" koin"),"missing package display for Rp"+rupiah);
    assert.equal(Math.round(rupiah*100/10/100),coins);
  }
  const coinFor = amount => Math.round(amount*100/10);
  const visible = units => Math.floor(units/100);
  assert.deepEqual(
    packagePairs.map(([amount])=>visible(coinFor(amount))),
    packagePairs.map(([,coins])=>coins)
  );
  assert.match(remote,/function coinFor\(n\)\{return Math\.round\(\(Number\(n\)\|\|0\)\*COIN_UNIT_SCALE\/COIN_PRICE_RUPIAH\)\}/);
});

test("Remote GPU tariffs and Admin display use the same Rupiah/10 rule",()=>{
  for(const [rupiah,coins] of [[6000,600],[7000,700],[8000,800]]){
    assert.ok(remote.includes("rp:"+rupiah+",coins:"+coins+"00"));
  }
  assert.match(admin,/Tarif PC: GTX 1050\/1660 600, RTX 3060 700, RTX 5060 800 koin\/jam/);
  assert.match(admin,/function formatCoinUnits\(units\)/);
  assert.match(migration,/coins:=round\(p_amount_rupiah::numeric\*unit_scale\/10,8\)/);
  assert.match(migration,/WHEN 'GTX 1050' THEN rupiah:=6000; coins:=600\*unit_scale/);
  assert.match(migration,/WHEN 'GTX 1660' THEN rupiah:=6000; coins:=600\*unit_scale/);
  assert.match(migration,/WHEN 'RTX 3060' THEN rupiah:=7000; coins:=700\*unit_scale/);
  assert.match(migration,/WHEN 'RTX 5060' THEN rupiah:=8000; coins:=800\*unit_scale/);
  assert.match(migration,/p_hourly_coin_units::bigint<>p_hourly_rupiah::bigint\*10/);
});

test("Admin tariff entry parses whole Coin values and keeps DB precision internal",()=>{
  const parser=admin.match(/function parseManualCoinUnits\(raw\)\{[\s\S]*?\n\}/)?.[0];
  assert.ok(parser);
  const parse=value=>runInNewContext("(()=>{const COIN_UNIT_SCALE=100;const val=x=>String(x);"+parser+";return parseManualCoinUnits("+JSON.stringify(value)+")})()");
  assert.equal(parse("600"),60000);
  assert.equal(parse("700"),70000);
  assert.equal(parse("800"),80000);
  assert.equal(parse("1.000"),100000);
  assert.throws(()=>parse("60,5"),/bilangan bulat tanpa koma/);
  assert.throws(()=>parse("52,5"),/bilangan bulat tanpa koma/);
});

test("Migration is one-time and can safely convert either baseline 031-033 or prior x100 test data",()=>{
  assert.match(migration,/coin_price_rupiah IN \(0,10\)/);
  assert.match(migration,/current_price=10/);
  assert.match(migration,/previous_multiplier=100[\s\S]*?conversion_factor:=2::numeric\/15/);
  assert.match(migration,/previous_multiplier=1[\s\S]*?conversion_factor:=40::numeric\/3/);
  assert.match(migration,/SET coin_price_rupiah=10/);
  assert.match(migration,/SET coin_value_multiplier=1/);
  for(const field of [
    "balance=round(balance*conversion_factor,8)",
    "coin_amount=round(coin_amount*conversion_factor,8)",
    "original_coins=round(original_coins*conversion_factor,8)",
    "remaining_coins=round(remaining_coins*conversion_factor,8)",
    "amount_coins=round(amount_coins*conversion_factor,8)",
    "balance_after=round(balance_after*conversion_factor,8)",
    "hourly_coins=round(hourly_coins*conversion_factor,8)",
    "reserved_coins=round(reserved_coins*conversion_factor,8)",
    "debited_coins=round(debited_coins*conversion_factor,8)",
    "hourly_coin_units::numeric*conversion_factor",
    "debited_coin_units*conversion_factor",
    "charged_coin_units*conversion_factor"
  ]) assert.ok(migration.includes(field),"missing conversion field: "+field);
  assert.match(migration,/ANDROIDDB_V0_PREVIOUS_COIN_DENOMINATION_UNSUPPORTED/);
  assert.doesNotMatch(migration,/coin_value_multiplier IN \(1,100\)|value_multiplier<>1000/);
});

test("Expiry thresholds preserve the existing Rupiah-value tiers after the Coin denomination changes",()=>{
  for(const [coinThreshold,days] of [[4000,3],[8000,7],[12000,10],[16000,14],[20000,17],[24000,21],[28000,24],[32000,28]]){
    assert.ok(migration.includes("projected<"+coinThreshold+"*unit_scale"),"missing "+coinThreshold+" coin tier");
    assert.ok(remote.includes("n<"+coinThreshold+"*scale"),"Remote is missing "+coinThreshold+" coin tier");
  }
  assert.match(migration,/ELSE 30 END/);
});
