import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const migration = read("backend/android-db/migrations/039_agent_pairing_orphan_recovery.sql");
const upgrade = read("backend/android-db/termux/upgrade-stardesk-agent-pairing-recovery-039.sh");
const sqlTest = read("tests/stardesk-agent-pairing-recovery-037-postgres.sql");
const worker = read("win-agent/Agent.Service/AgentWorker.cs");
const shared = read("win-agent/Agent.Shared/AgentContracts.cs");

test("Only a paired enrollment whose Agent device row is missing can return to pending", () => {
  assert.ok(migration.includes("current_enrollment.status IN ('pending','expired')"));
  assert.ok(migration.includes("current_enrollment.status='paired'"));
  assert.ok(migration.includes("current_enrollment.agent_token_hash=EXCLUDED.agent_token_hash"));

  assert.ok(migration.includes("NOT EXISTS"));
  assert.ok(migration.includes("FROM androiddb_v0.agent_devices d"));
  assert.ok(migration.includes("d.id=current_enrollment.agent_device_id"));
  assert.ok(migration.includes("approved_by=NULL"));
  assert.ok(migration.includes("approved_at=NULL"));
  assert.ok(migration.includes("IF e.status='revoked' THEN"));
  assert.ok(migration.includes("RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_REVOKED'"));
  assert.ok(!migration.includes("status='revoked',expires_at"));
});

test("Owner pairing reuses the existing orphaned rental PC and stores native Rp10 Coin", () => {
  assert.ok(migration.includes("IF e.rental_pc_id IS NOT NULL THEN"));
  assert.ok(migration.includes("UPDATE androiddb_v0.rental_pcs"));
  assert.ok(migration.includes("pc_reused:=FOUND"));
  assert.ok(migration.includes("IF NOT pc_reused THEN"));
  assert.ok(migration.includes("'reused_rental_pc',pc_reused"));
  assert.ok(migration.includes("p_hourly_rupiah::bigint%10<>0"));
  assert.ok(migration.includes("p_hourly_coin_units::bigint<>p_hourly_rupiah::bigint/10"));
  assert.ok(migration.includes("'hourly_coins',p_hourly_coin_units"));
  assert.ok(!migration.includes("p_hourly_coin_units::numeric/100"));
});

test("Termux upgrade accepts existing isolated StarDesk Partner DB 038 and keeps legacy Billing untouched", () => {
  for (const token of [
    'DB_NAME="stardesk_custom_v0"',
    'API_PORT="8789"',
    'SERVICE_NAME="stardesk-custom-v0-api"',
    'androiddb_v0_038_partner_admin_reporting',
    "039_agent_pairing_orphan_recovery.sql",
    "pg_dump",
    "pg_restore",
    "stardesk_v0_owner",
    "stardesk_v0_runtime"
  ]) assert.ok(upgrade.includes(token), "upgrade guard missing: " + token);
  assert.ok(!upgrade.includes('API_PORT="8788"'));
  assert.ok(!upgrade.includes("supabase.co"));
  assert.ok(!upgrade.includes("sv restart"));
  assert.ok(upgrade.includes("Agent berstatus revoked tetap ditolak"));
});

test("Windows Agent rotates only its one-time pairing code and requests Owner approval", () => {
  const resetStart = shared.indexOf("public static void BeginPairingRecovery(AgentConfig config)");
  const resetEnd = shared.indexOf("public static AgentConfig RotateRevokedIdentity(AgentConfig config)", resetStart);
  assert.ok(resetStart >= 0 && resetEnd > resetStart);
  const reset = shared.slice(resetStart, resetEnd);
  assert.ok(reset.includes("config.AgentDeviceId"));
  assert.ok(reset.includes("config.AgentToken"));
  assert.ok(reset.includes("config.AgentTokenHash"));
  assert.ok(reset.includes("RandomNumberGenerator.GetInt32(0, 100_000_000)"));
  assert.ok(reset.includes("config.PairCodeHash = Hash(pairCode)"));
  assert.ok(reset.includes("config.IsPaired = false"));
  assert.ok(!reset.includes("Guid.NewGuid()"));

  assert.ok(worker.includes('string.Equals(ex.Message, "ANDROIDDB_V0_AGENT_REVOKED_OR_UNPAIRED"'));
  assert.ok(worker.includes("AgentStorage.BeginPairingRecovery(config);"));
  assert.ok(worker.includes("await RequestEnrollmentAsync(stoppingToken);"));
  assert.ok(worker.includes('recoveryEx.Message.Contains("AGENT_REVOKED"'));
  assert.ok(worker.includes('recoveryEx.Message.Contains("IDENTITY_REJECTED"'));
  assert.ok(shared.includes("public bool IsRevoked { get; set; }"));
  assert.ok(shared.includes("IsRevoked = stored.IsRevoked"));
  assert.ok(shared.includes("IsRevoked = config.IsRevoked"));
  assert.ok(worker.includes("if (config.IsRevoked)"));
  assert.ok(worker.includes("config.IsRevoked = true;"));
  assert.ok(worker.includes("Pairing otomatis dinonaktifkan."));

});

test("PostgreSQL regression covers orphan recovery, no duplicate PC, active Agent and revocation", () => {
  for (const token of [
    "stardesk-native-coin-036-postgres-smoke.sql",
    "039_agent_pairing_orphan_recovery.sql",
    "ORPHANED_AGENT_DID_NOT_RETURN_TO_PENDING",
    "reused_rental_pc",
    "RECOVERY_CREATED_DUPLICATE_RENTAL_PC",
    "ACTIVE_AGENT_PAIRING_WAS_UNEXPECTEDLY_RESET",
    "REVOKED_AGENT_WAS_ALLOWED_TO_REENROLL",
    "DIFFERENT_TOKEN_TAKEOVER_WAS_ALLOWED",
    "ORIGINAL_AGENT_IDENTITY_CHANGED_DURING_FAILED_TAKEOVER",
    "DELETED_ENROLLMENT_DID_NOT_REUSE_EXACT_ORPHAN_PC",
    "DELETED_ENROLLMENT_CREATED_DUPLICATE_PC"
  ]) assert.ok(sqlTest.includes(token), "recovery SQL scenario missing: " + token);
});
