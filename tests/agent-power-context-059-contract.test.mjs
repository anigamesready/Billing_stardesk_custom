import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8").replace(/\\r\\n/g, "\\n");
const sql = read("backend/android-db/migrations/059_agent_power_context_pending_request_guard.sql");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");

test("DB059 final power context detects unexpired requested Coin rentals on the same Agent/PC", () => {
  assert.ok(sql.includes("status='requested'"));
  assert.ok(sql.includes("s.agent_device_id=d.id"));
  assert.ok(sql.includes("s.rental_pc_id=d.rental_pc_id"));
  assert.ok(sql.includes("s.request_expires_at IS NULL OR s.request_expires_at>clock_timestamp()"));
  assert.ok(sql.includes("v_active_coin OR v_coin_session_pending"));
  assert.ok(sql.includes("'coin_session_pending',v_coin_session_pending"));
});

test("DB059 preserves the DB058 RPC signature, grants, metadata and DB-owned remote/session guards", () => {
  assert.ok(sql.includes("api.androiddb_v0_agent_power_context(\n  p_agent_token text"));
  assert.ok(sql.includes("api.androiddb_v0_agent_session_context(p_agent_token)"));
  assert.ok(sql.includes("remote_play.sessions"));
  assert.ok(sql.includes("s.status IN ('starting','active')"));
  assert.ok(sql.includes("s.settled_at IS NULL"));
  assert.ok(sql.includes("stardesk_v0_runtime,stardesk_v0_login"));
  assert.ok(sql.includes("androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|stardesk_v0_runtime|stardesk_v0_login"));
  assert.ok(!/\\b(DROP TABLE|TRUNCATE|DELETE FROM androiddb_v0\\.)\\b/i.test(sql));
});

test("Agent fails closed until DB059 explicitly returns coin_session_pending=false", () => {
  const countdown = worker.slice(worker.indexOf("private void TryExecuteIdlePowerCountdown"), worker.indexOf("[DllImport(\"kernel32.dll\", SetLastError = true)]"));
  assert.ok(countdown.includes('TryGetProperty("coin_session_pending"'));
  assert.ok(countdown.includes("!hasPendingCoinRequest || finalPendingCoin.GetBoolean()"));
  assert.ok(countdown.includes("!hasPowerGuard || finalPowerGuard.GetBoolean()"));
});
