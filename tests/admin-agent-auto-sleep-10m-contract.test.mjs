import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const html = readFileSync(new URL("../admin-androiddb-v0/app/src/main/assets/index.html", import.meta.url), "utf8");

test("Admin configures Agent-owned fixed 10-minute standby Sleep or disables it with zero", () => {
  assert.ok(html.includes("Auto Sleep Agent: countdown 10 menit setelah PC benar-benar standby."));
  assert.ok(html.includes('Masukkan 10 untuk aktif atau 0 untuk nonaktif.'));
  assert.ok(html.includes('const sleepRaw=prompt('));
  assert.ok(html.includes('"10");'));
  assert.ok(html.includes("sleep!==0&&sleep!==10"));
  assert.ok(html.includes("hibernate>0&&sleep===0"));
});

test("Admin persists the policy through the existing DB-backed Agent command", () => {
  assert.ok(html.includes('await sendAgentCommand(id,"power_policy",{'));
  assert.ok(html.includes("sleep_after_minutes:sleep"));
  assert.ok(html.includes("hibernate_after_minutes:hibernate"));
  assert.ok(html.includes('api("androiddb_v0_admin_agent_enqueue_command"'));
});

test("Auto Sleep UI change does not alter rental pricing, Coin arithmetic, pairing or billing source", () => {
  assert.ok(html.includes("function pairAgentPC()"));
  assert.ok(html.includes("function readManualRate("));
  assert.ok(html.includes("function saveRate("));
  assert.ok(html.includes("function sendAgentCommand("));
  assert.ok(!html.includes("DELETE FROM androiddb_v0.coin_rental_sessions"));
  assert.ok(!html.includes("UPDATE androiddb_v0.coin_rental_sessions"));
});
