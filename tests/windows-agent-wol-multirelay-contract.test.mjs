import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/049_androiddb_v0_wol_multirelay.sql");
const multiPcMigration = read("backend/android-db/migrations/056_wol_relay_multi_pc_binding.sql");
const multiPcPairFunction = multiPcMigration.split("CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_pair_wol_relay")[1]?.split("$function$;")[0] || "";
const server = read("backend/android-db/server/server.mjs");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const tray = read("win-agent/Agent.Tray/AgentTrayForm.cs");
const pipe = read("win-agent/Agent.Tray/AgentCapturePipeClient.cs");
const contracts = read("win-agent/Agent.Shared/AgentContracts.cs");

test("PC pairs the explicitly selected relay using a one-use eight-character code", () => {
  assert.ok(tray.includes("Pair WoL Relay"));
  assert.ok(tray.includes("Unpair WoL Relay"));
  assert.ok(tray.includes("Masukkan kode 8 karakter dari HP relay lokasi yang dipilih"));
  assert.ok(pipe.includes('action = "wol_relay_pair"'));
  assert.ok(pipe.includes('action = "wol_relay_unpair"'));
  assert.ok(worker.includes('"androiddb_v0_agent_pair_wol_relay"'));
  assert.ok(worker.includes('"androiddb_v0_agent_unpair_wol_relay"'));
  assert.ok(migration.includes("wol_relay_pair_codes"));
  assert.ok(migration.includes("expires_at>now()"));
  assert.ok(migration.includes("used_at IS NULL"));
});

test("One relay can serve many PCs while every PC keeps one explicit relay binding", () => {
  assert.ok(migration.includes("wol_relay_id uuid REFERENCES androiddb_v0.wol_relays(id)"));
  assert.ok(migration.includes("IF pc.wol_relay_id IS NULL THEN RAISE EXCEPTION 'WOL_PC_RELAY_NOT_PAIRED'"));
  assert.ok(migration.includes("WHERE id=pc.wol_relay_id AND org_id=a.org_id"));
  assert.ok(multiPcMigration.includes("DROP INDEX IF EXISTS androiddb_v0.androiddb_v0_wol_relay_one_pc_uq"));
  assert.ok(multiPcMigration.includes("CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_pair_wol_relay"));
  assert.ok(!multiPcPairFunction.includes("WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC"));
  assert.ok(multiPcMigration.includes("FOR UPDATE"));
  assert.ok(!migration.includes("ORDER BY last_seen_at DESC LIMIT 1"));
});

test("Revoke rotates authorization, clears active bindings, and expires pending commands", () => {
  assert.ok(migration.includes("androiddb_v0_wol_relay_self_revoke"));
  assert.ok(migration.includes("SET status='expired'"));
  assert.ok(migration.includes("SET wol_relay_id=NULL"));
  assert.ok(migration.includes("'relay_revoked'"));
  assert.ok(migration.includes("androiddb_v0_admin_wol_revoke"));
});

test("Agent reports a private LAN MAC and subnet broadcast without coupling to Coin meter logic", () => {
  assert.ok(worker.includes("DetectWolNetwork()"));
  assert.ok(worker.includes("IPAddress(broadcast)"));
  assert.ok(worker.includes("IsPrivateIpv4"));
  assert.ok(worker.includes("AddMinutes(10)"));
  assert.ok(worker.includes("AddMinutes(1)"));
  assert.ok(worker.includes("WoL target network refresh skipped"));
  assert.ok(contracts.includes("WolRelayId"));
  assert.ok(contracts.includes("WolRelayName"));
  assert.ok(contracts.includes("WolRelayStatus"));
});

test("Termux API exposes the Android DB v0 relay endpoints and RPCs", () => {
  assert.ok(server.includes('path === "/device/wol/pair-code"'));
  assert.ok(server.includes('path === "/device/wol/revoke"'));
  assert.ok(server.includes("api.androiddb_v0_wol_relay_register"));
  assert.ok(server.includes("api.androiddb_v0_wol_relay_poll"));
  assert.ok(server.includes("androiddb_v0_admin_wol_enqueue"));
  assert.ok(server.includes("androiddb_v0_agent_pair_wol_relay"));
});
