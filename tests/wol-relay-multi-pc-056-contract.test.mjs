import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync(new URL("../backend/android-db/migrations/056_wol_relay_multi_pc_binding.sql", import.meta.url), "utf8");
const pairFunction = migration.split("CREATE OR REPLACE FUNCTION api.androiddb_v0_agent_pair_wol_relay")[1]?.split("$function$;")[0] || "";
const baseMigration = readFileSync(new URL("../backend/android-db/migrations/049_androiddb_v0_wol_multirelay.sql", import.meta.url), "utf8");
const smoke = readFileSync(new URL("../backend/android-db/tests/wol-multirelay-smoke.sql", import.meta.url), "utf8");

test("DB056 removes only the one-PC-per-relay restriction and keeps PC-to-relay binding", () => {
  assert.match(migration, /DROP INDEX IF EXISTS androiddb_v0\.androiddb_v0_wol_relay_one_pc_uq/);
  assert.ok(baseMigration.includes("wol_relay_id uuid REFERENCES androiddb_v0.wol_relays(id)"));
  assert.doesNotMatch(pairFunction, /WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC/);
  assert.match(migration, /used_at IS NULL/);
  assert.match(migration, /expires_at>now\(\)/);
  assert.match(migration, /AND revoked_at IS NULL/);
  assert.match(migration, /FOR UPDATE/);
  assert.match(migration, /CREATE INDEX IF NOT EXISTS androiddb_v0_rental_pcs_wol_relay_idx/);
  assert.match(migration, /wol_relay_binding_events/);
  assert.match(migration, /audit_events/);
});

test("Postgres smoke pairs two distinct PCs to the same relay and verifies relay routing", () => {
  assert.match(smoke, /code_b:=api\.androiddb_v0_wol_relay_create_pairing_code\(relay_token_a\)/);
  assert.ok(smoke.indexOf("paired_a:=api.androiddb_v0_agent_pair_wol_relay") < smoke.indexOf("code_b:=api.androiddb_v0_wol_relay_create_pairing_code"), "pair with the active one-time code before generating the next code");
  assert.match(smoke, /paired_b->>'relay_id'<>relay_id_a::text/);
  assert.match(smoke, /RELAY_DID_NOT_RETAIN_BOTH_PC_BINDINGS/);
  assert.match(smoke, /COMMAND_NOT_DELIVERED_TO_ASSIGNED_RELAY/);
  assert.match(smoke, /COMMAND_LEAKED_TO_OTHER_RELAY/);
});
