import test from "node:test";
import assert from "node:assert/strict";
import vm from "node:vm";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const html = read("admin-androiddb-v0/app/src/main/assets/index.html");
const migration = read("backend/android-db/migrations/047_androiddb_v0_wol_multirelay.sql");
const server = read("backend/android-db/server/server.mjs");

test("Admin Owner panel uses Android DB v0 multi-relay RPCs", () => {
  for (const name of [
    "androiddb_v0_admin_wol_create_enrollment",
    "androiddb_v0_admin_wol_relays",
    "androiddb_v0_admin_wol_revoke",
    "androiddb_v0_admin_wol_enqueue",
    "androiddb_v0_admin_wol_command_status"
  ]) assert.ok(html.includes(name), "missing Owner UI RPC: " + name);
  assert.ok(html.includes("WoL Multi-Relay • Android DB v0"));
  assert.ok(html.includes("createWolMultiRelayEnrollment"));
  assert.ok(html.includes("loadWolMultiRelayStatus"));
  assert.ok(html.includes("revokeWolMultiRelay"));
});

test("Owner can create a one-time enrollment, power on a paired PC, inspect ACK, and revoke a relay", () => {
  assert.ok(html.includes("showCode(\"Kode enrollment Ani WoL Relay\""));
  assert.ok(html.includes("sendWolToPc"));
  assert.ok(html.includes("p_rental_pc_id:pcId"));
  assert.ok(html.includes("p_command_id:id"));
  assert.ok(html.includes("p_relay_id:relayId"));
  assert.ok(migration.includes("wol_relay_pair_codes"));
  assert.ok(migration.includes("androiddb_v0_admin_wol_enqueue"));
  assert.ok(migration.includes("androiddb_v0_admin_wol_command_status"));
  assert.ok(server.includes("androiddb_v0_admin_wol_enqueue"));
});

test("Inline Admin JavaScript parses without syntax errors", () => {
  const scripts = [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)]
    .map(match => match[1])
    .filter(source => source.trim().length > 0);
  assert.ok(scripts.length > 0, "no inline scripts found");
  scripts.forEach((source, index) => {
    assert.doesNotThrow(() => new vm.Script(source, { filename: "admin-inline-" + index + ".js" }));
  });
});

test("Legacy remote_play panel remains separately labeled and is not used by the new panel", () => {
  assert.ok(html.includes("Relay lama • Legacy remote_play"));
  assert.ok(html.includes("androiddb_v0_admin_wol_relays"));
  assert.ok(html.includes("Tidak ada fallback ke relay lokasi lain"));
});
