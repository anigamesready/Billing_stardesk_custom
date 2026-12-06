import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, writeFileSync, existsSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

const repo = new URL("../", import.meta.url);
const read = p => readFileSync(new URL(p, repo), "utf8");
const patcherPath = new URL("../backend/android-db/termux/patch-partner-rpc-allowlist.mjs", import.meta.url);
const updater = read("backend/android-db/termux/upgrade-stardesk-partner-rpc-allowlist-044.sh");
const api = read("backend/android-db/server/server.mjs");
const names = [
  "androiddb_v0_partner_register_client",
  "androiddb_v0_partner_registrations",
  "androiddb_v0_partner_members",
  "androiddb_v0_partner_context",
  "androiddb_v0_partner_claim_create",
  "androiddb_v0_partner_history"
];
const entries = [
  '  androiddb_v0_partner_register_client: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_register_client($1::text,$2::text,$3::text,$4::text) AS result", args: ["p_client_code","p_client_name","p_phone_number"] },',
  '  androiddb_v0_partner_registrations: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_registrations($1::text,$2::integer) AS result", args: ["p_limit"] },',
  '  androiddb_v0_partner_members: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_members($1::text,$2::integer) AS result", args: ["p_limit"] },',
  '  androiddb_v0_partner_context: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_context($1::text) AS result", args: [] },',
  '  androiddb_v0_partner_claim_create: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_claim_create($1::text,$2::bigint,$3::text,$4::text) AS result", args: ["p_amount_rp","p_payout_method","p_payout_destination"] },',
  '  androiddb_v0_partner_history: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_history($1::text,$2::integer) AS result", args: ["p_limit"] },'
];

function runPatcher(source) {
  const dir = mkdtempSync(join(tmpdir(), "partner-rpc-044-"));
  try {
    const input = join(dir, "server.mjs"), output = join(dir, "server.patched.mjs");
    writeFileSync(input, source);
    const result = spawnSync(process.execPath, [patcherPath.pathname, input, output], { encoding: "utf8" });
    return {
      status: result.status,
      stdout: result.stdout,
      stderr: result.stderr,
      output: existsSync(output) ? readFileSync(output, "utf8") : null
    };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
const anchor = '  androiddb_v0_admin_agent_restore: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_agent_restore($1::text,$2::uuid,$3::text) AS result", args: ["p_fallback_id","p_pair_code"] },';
const fixture = [
  "const RPC = {",
  '  androiddb_v0_admin_pc_schedule: { auth: "admin", sql: "SELECT 1", args: [] },',
  '  androiddb_v0_admin_daily_rental_report: { auth: "admin", sql: "SELECT 1", args: [] },',
  anchor,
  "};",
  'if (!spec) return send(res, 404, { message: "RPC_NOT_ALLOWED" });'
].join("\n");

test("surgical patch inserts exactly six billing-authenticated Partner RPCs", () => {
  const result = runPatcher(fixture);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /PATCHED/);
  assert.ok(result.output);
  const start = result.output.indexOf("const RPC = {");
  const end = result.output.indexOf("\n};", start);
  const map = result.output.slice(start, end);
  for (let i = 0; i < names.length; i++) {
    assert.equal(map.split(names[i] + ":").length - 1, 1);
    assert.ok(map.includes(entries[i]));
  }
  assert.ok(result.output.startsWith(fixture.slice(0, fixture.indexOf(anchor))));
  assert.ok(result.output.endsWith(fixture.slice(fixture.indexOf(anchor) + anchor.length)));
});

test("patch is idempotent and does not duplicate RPC entries", () => {
  const once = runPatcher(fixture);
  assert.equal(once.status, 0, once.stderr);
  const twice = runPatcher(once.output);
  assert.equal(twice.status, 0, twice.stderr);
  assert.match(twice.stdout, /ALREADY_PRESENT/);
  assert.equal(twice.output, once.output);
});

test("partial Partner map fails closed instead of guessing or duplicating", () => {
  const partial = fixture.replace(anchor, entries[0] + "\n" + anchor);
  const result = runPatcher(partial);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /PARTNER_RPC_ALLOWLIST_PARTIAL_STATE/);
  assert.equal(result.output, null);
});

test("unknown API baseline fails closed when DB044 anchors differ", () => {
  const result = runPatcher(fixture.replace(anchor, '  unknown_rpc: { auth: "admin", sql: "SELECT 1", args: [] },'));
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /PARTNER_RPC_ALLOWLIST_INSERT_ANCHOR_MISSING_OR_DUPLICATED/);
  assert.equal(result.output, null);
});

test("checked-in API map contains exact Partner SQL signatures with billing auth", () => {
  const start = api.indexOf("const RPC = {"), end = api.indexOf("\n};", start);
  const map = api.slice(start, end);
  for (let i = 0; i < names.length; i++) assert.ok(map.includes(entries[i]));
});

test("live DB044 repair is API-only and preserves the already applied Remote 045 schema marker", () => {
  assert.match(updater, /androiddb_v0_044_admin_daily_rental_pc_schedule\|REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045/);
  assert.match(updater, /stardesk_v0_runtime/);
  assert.match(updater, /api\.androiddb_v0_partner_register_client\(text,text,text,text\)/);
  assert.match(updater, /has_function_privilege/);
  assert.match(updater, /server\.mjs\.before-partner-rpc-allowlist-044/);
  assert.match(updater, /sv" restart "\$SERVICE_NAME"/);
  assert.match(updater, /AUTH_REQUIRED/);
  assert.match(updater, /HTTP \$CODE/);
  assert.doesNotMatch(updater, /upgrade-stardesk-partner-remote-045|psql_admin .* -f |ALTER TABLE|UPDATE private\.stardesk_custom_install_meta/i);
});
