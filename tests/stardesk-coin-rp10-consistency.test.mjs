import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const read = p => readFileSync(new URL("../"+p, import.meta.url), "utf8");
const remote=read("android-client/app/src/main/assets/index.html");
const admin=read("admin-androiddb-v0/app/src/main/assets/index.html");
const migration=read("backend/android-db/migrations/034_anicoin_rp10.sql");
const migration35=read("backend/android-db/migrations/035_admin_unified_agent_tariff.sql");
const migration36=read("backend/android-db/migrations/036_native_coin_rp10.sql");
const server=read("backend/android-db/server/server.mjs");
const nativeSmoke=read("tests/stardesk-native-coin-036-postgres-smoke.sql");

test("Remote and Admin share Rp10 denomination and native Coin storage (scale 1)",()=>{
  assert.match(remote,/const COIN_UNIT_SCALE=1/);
  assert.match(remote,/const COIN_PRICE_RUPIAH=10/);
  assert.match(remote,/coin_price_rupiah/);
  assert.match(admin,/const COIN_UNIT_SCALE=1/);
  assert.match(admin,/const COIN_PRICE_RUPIAH=10/);
  assert.match(admin,/coin_price_rupiah/);
  assert.doesNotMatch(remote,/COIN_VALUE_MULTIPLIER|coin_value_multiplier|x100|×100/i);
  assert.doesNotMatch(admin,/COIN_VALUE_MULTIPLIER|coin_value_multiplier|x100|×100/i);
});

test("All six top-up package labels and calculated coin balances match Rp10 per Coin",()=>{
  const packagePairs=[[5000,500],[10000,1000],[15000,1500],[20000,2000]];
  for(const [rupiah,coins] of packagePairs){
    assert.match(remote,new RegExp('data-amount="'+rupiah+'"'));
    assert.ok(remote.includes(coins.toLocaleString("id-ID")+" koin"),"missing package display for Rp"+rupiah);
    assert.equal(Math.round(rupiah/10),coins);
  }
  assert.match(remote,/id="manualAmount"[^>]+min="1000"[^>]+max="10000000"[^>]+step="1000"/);\n  const coinFor = amount => Math.round(amount/10);
  const visible = coins => Math.floor(coins);
  assert.deepEqual(
    packagePairs.map(([amount])=>visible(coinFor(amount))),
    packagePairs.map(([,coins])=>coins)
  );
  assert.match(remote,/function coinFor\(n\)\{return Math\.round\(\(Number\(n\)\|\|0\)\*COIN_UNIT_SCALE\/COIN_PRICE_RUPIAH\)\}/);
});

test("Remote GPU tariffs and Admin display use the same Rupiah/10 rule",()=>{
  for(const [rupiah,coins] of [[6000,600],[7000,700],[8000,800]]){
    assert.ok(remote.includes("rp:"+rupiah+",coins:"+coins));
  }
  assert.match(admin,/Satu sumber tarif untuk PC Host dan Windows Agent/);
  assert.ok(admin.includes("function formatCoinUnits(units){")&&admin.includes("Number(units||0).toLocaleString"));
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
  const parse=value=>runInNewContext("(()=>{const COIN_UNIT_SCALE=1;const val=x=>String(x);"+parser+";return parseManualCoinUnits("+JSON.stringify(value)+")})()");
  assert.equal(parse("600"),600);
  assert.equal(parse("700"),700);
  assert.equal(parse("800"),800);
  assert.equal(parse("1.000"),1000);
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


test("Admin Host and Agent tariff controls are editable and save the same Agent PC record",()=>{
  assert.match(admin,/function formatCoinAmount\(amount\)\{/);
  assert.match(admin,/formatCoinAmount\(h\.hourly_coins\)/);
  assert.match(admin,/id="hostCoin_'\+id\+'" inputmode="numeric" maxlength="12"/);
  assert.match(admin,/id="agentcoin_'\+id\+'" inputmode="numeric" maxlength="12"/);
  assert.match(admin,/id="agentPairCoin" inputmode="numeric" maxlength="12"/);
  assert.doesNotMatch(admin,/readonly/i);
  assert.match(admin,/api\("androiddb_v0_admin_agent_update_pc_manual",\{p_agent_device_id:id,p_display_name:name,p_gpu_class:gpu,p_hourly_rupiah:rate\.rupiah,p_hourly_coin_units:rate\.coinUnits\}\)/);
  assert.doesNotMatch(admin,/androiddb_v0_admin_set_device_custom_rate|androiddb_v0_admin_link_stardesk_device|androiddb_v0_admin_set_host_permission|androiddb_v0_admin_issue_host_enrollment/);
  assert.match(admin,/async function saveRate\(id\)[\s\S]*?await loadDashboard\(\);\s*await loadAgentPCs\(\);/);
  assert.match(admin,/async function updateAgentPC\(id\)[\s\S]*?await loadDashboard\(\);\s*await loadAgentPCs\(\);/);
  assert.match(admin,/async function toggleHost\(id,enabled\)[\s\S]*?androiddb_v0_admin_agent_set_enabled/);
  assert.match(server,/androiddb_v0_admin_agent_set_enabled:\s*\{ auth: "admin"/);
});

test("Editable Rupiah and Coin inputs synchronize both directions using Rp10/Coin",()=>{
  const parseCoin=admin.match(/function parseManualCoinUnits\(raw\)\{[\s\S]*?\n\}/)?.[0];
  const parseRupiah=admin.match(/function parseManualRupiah\(raw\)\{[\s\S]*?\n\}/)?.[0];
  const readRate=admin.match(/function readManualRate\(rupiahId,coinId\)\{[\s\S]*?\n\}/)?.[0];
  assert.ok(parseCoin&&parseRupiah&&readRate);
  const context={
    COIN_UNIT_SCALE:1,COIN_PRICE_RUPIAH:10,
    val:x=>String(x),
    el:id=>context.fields[id],
    fields:{rupiah:{value:"6000"},coin:{value:"600"}}
  };
  const result=runInNewContext(parseCoin+";"+parseRupiah+";"+readRate+";readManualRate('rupiah','coin')",context);
  assert.equal(result.rupiah,6000);
  assert.equal(result.coinUnits,600);
  context.fields.coin.value="700";
  assert.throws(()=>runInNewContext(parseCoin+";"+parseRupiah+";"+readRate+";readManualRate('rupiah','coin')",context),/tidak cocok/);
  context.fields.rupiah.value="7000";
  assert.equal(runInNewContext(parseCoin+";"+parseRupiah+";"+readRate+";readManualRate('rupiah','coin')",context).coinUnits,700);

  const amountFormatter=admin.match(/function formatCoinAmount\(amount\)\{[\s\S]*?\n\}/)?.[0];
  assert.ok(amountFormatter);
  assert.equal(runInNewContext(amountFormatter+";formatCoinAmount(800)",{}),"800");
  assert.equal(runInNewContext(amountFormatter+";formatCoinAmount(800)",{}),"800");
});

test("035 normalizes only active PC tariff rows and safely guards Remote disable",()=>{
  assert.match(migration35,/UPDATE androiddb_v0\.rental_pcs[\s\S]*?hourly_coin_units=\(hourly_rupiah::bigint\*10\)/);
  assert.match(migration35,/hourly_coin_units::numeric IS DISTINCT FROM hourly_rupiah::numeric\*10/);
  assert.match(migration35,/androiddb_v0_admin_agent_set_enabled/);
  assert.match(migration35,/private\.androiddb_v0_require_admin/);
  assert.match(migration35,/status IN \('requested','connected'\)/);
  assert.match(migration35,/ANDROIDDB_V0_AGENT_PC_SESSION_ACTIVE/);
  assert.match(migration35,/coalesce\(d\.stardesk_session_active,false\)/);
  assert.match(migration35,/coalesce\(d\.stardesk_session_state/);
  assert.match(migration35,/agent_pc_remote_access_updated/);
  assert.match(migration35,/GRANT EXECUTE ON FUNCTION api\.androiddb_v0_admin_agent_set_enabled/);
  assert.doesNotMatch(migration35,/UPDATE androiddb_v0\.(coin_wallets|coin_lots|coin_ledger|coin_topup_orders|coin_rental_sessions)/);
});


test("Native Coin migration 036 removes x100 across all Coin tables and current report APIs",()=>{
  assert.match(migration36,/androiddb_v0_035_admin_unified_agent_tariff/);
  assert.match(migration36,/coin_scale<>100/);
  assert.match(migration36,/coin_price_rupiah/);
  for(const field of [
    "balance=round(balance/100,8)",
    "coin_amount=round(coin_amount/100,8)",
    "original_coins=round(original_coins/100,8)",
    "remaining_coins=round(remaining_coins/100,8)",
    "amount_coins=round(amount_coins/100,8)",
    "balance_after=round(balance_after/100,8)",
    "hourly_coins=round(hourly_coins/100,8)",
    "reserved_coins=round(reserved_coins/100,8)",
    "debited_coins=round(debited_coins/100,8)",
    "hourly_coin_units=(hourly_coin_units/100)",
    "charged_coin_units=round(charged_coin_units/100,8)"
  ]) assert.ok(migration36.includes(field),"migration 036 omitted "+field);
  assert.match(migration36,/coin_scale=1/);
  assert.ok(migration36.includes("coin_unit_config_coin_scale_check CHECK (coin_scale=1)"));
  assert.ok(migration36.includes("api.androiddb_v0_admin_agent_list(text)"));
  assert.ok(migration36.includes("api.androiddb_v0_admin_dashboard(text,integer)"));
  assert.ok(migration36.includes("api.androiddb_v0_remote_dashboard(text)"));
  assert.ok(migration36.includes("api.androiddb_v0_remote_session_status(text)"));
  assert.ok(migration36.includes("api.androiddb_v0_remote_request_session(text,uuid,text)"));
  assert.match(migration36,/ANDROIDDB_V0_NATIVE_COIN_036_ALREADY_APPLIED_NO_RECONVERSION/);
  assert.match(migration36,/ANDROIDDB_V0_WALLET_LOT_BALANCE_MISMATCH/);
  assert.match(migration36,/ANDROIDDB_V0_TOPUP_ORDER_COIN_RUPIAH_MISMATCH/);
  assert.match(migration36,/ANDROIDDB_V0_PC_TARIFF_NOT_NORMALIZED_TO_RP10_X100/);
  assert.ok(nativeSmoke.includes("NATIVE_ORDER_CONVERSION_EXPECTED_500"));
  assert.match(nativeSmoke,/NATIVE_SESSION_CHARGE_EXPECTED_5_COIN_FOR_30S/);
  assert.match(nativeSmoke,/NATIVE_COIN_ADMIN_REMOTE_REPORTING_MISMATCH/);
  assert.ok(nativeSmoke.includes("api.androiddb_v0_admin_agent_list"));
});

test("Current Remote and Admin UI no longer apply 100x display or pricing conversion",()=>{
  assert.ok(remote.includes("function coinText(coins){return coinDisplay(Number(coins)||0)}"));
  assert.match(remote,/COIN_UNIT_SCALE=1/);
  assert.match(remote,/coins:600/);
  assert.match(remote,/coins:700/);
  assert.match(remote,/coins:800/);
  assert.match(admin,/COIN_UNIT_SCALE=1/);
  assert.ok(admin.includes("function coin(value){return num(value).toLocaleString"));
  assert.ok(admin.includes("function formatCoinUnits(units){")&&admin.includes("Number(units||0).toLocaleString"));
  assert.ok(!remote.includes("COIN_UNIT_SCALE=100")&&!remote.includes("/COIN_UNIT_SCALE")&&!/x100|×100/i.test(remote));
  assert.ok(!admin.includes("COIN_UNIT_SCALE=100")&&!admin.includes("/COIN_UNIT_SCALE")&&!/x100|×100/i.test(admin));
});
