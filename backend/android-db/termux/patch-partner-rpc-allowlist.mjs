#!/data/data/com.termux/files/usr/bin/node
import { readFileSync, writeFileSync } from "node:fs";

const [inputPath, outputPath] = process.argv.slice(2);
if (!inputPath || !outputPath) {
  process.stderr.write("USAGE: node patch-partner-rpc-allowlist.mjs INPUT OUTPUT\n");
  process.exit(2);
}

const source = readFileSync(inputPath, "utf8");
const start = source.indexOf("const RPC = {");
const end = start < 0 ? -1 : source.indexOf("\n};", start);
if (start < 0 || end < 0 || source.indexOf("const RPC = {", start + 1) >= 0) {
  throw new Error("PARTNER_RPC_ALLOWLIST_MAP_NOT_UNIQUE");
}
const map = source.slice(start, end + 3);
if (!map.includes("androiddb_v0_admin_pc_schedule:") ||
    !map.includes("androiddb_v0_admin_daily_rental_report:") ||
    !source.includes('if (!spec) return send(res, 404, { message: "RPC_NOT_ALLOWED" });')) {
  throw new Error("PARTNER_RPC_ALLOWLIST_DB044_ANCHOR_MISMATCH");
}

const entries = [
  '  androiddb_v0_partner_register_client: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_register_client($1::text,$2::text,$3::text,$4::text) AS result", args: ["p_client_code","p_client_name","p_phone_number"] },',
  '  androiddb_v0_partner_registrations: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_registrations($1::text,$2::integer) AS result", args: ["p_limit"] },',
  '  androiddb_v0_partner_members: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_members($1::text,$2::integer) AS result", args: ["p_limit"] },',
  '  androiddb_v0_partner_context: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_context($1::text) AS result", args: [] },',
  '  androiddb_v0_partner_claim_create: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_claim_create($1::text,$2::bigint,$3::text,$4::text) AS result", args: ["p_amount_rp","p_payout_method","p_payout_destination"] },',
  '  androiddb_v0_partner_history: { auth: "billing", sql: "SELECT api.androiddb_v0_partner_history($1::text,$2::integer) AS result", args: ["p_limit"] },'
];
const names = [
  "androiddb_v0_partner_register_client",
  "androiddb_v0_partner_registrations",
  "androiddb_v0_partner_members",
  "androiddb_v0_partner_context",
  "androiddb_v0_partner_claim_create",
  "androiddb_v0_partner_history"
];
const counts = names.map(name => (map.match(new RegExp("\\b" + name + "\\s*:", "g")) || []).length);
if (counts.every(count => count === 1)) {
  for (let i = 0; i < names.length; i++) {
    const line = map.split("\n").find(value => value.includes(names[i] + ":"));
    if (line !== entries[i]) throw new Error("PARTNER_RPC_ALLOWLIST_ENTRY_MISMATCH:" + names[i]);
  }
  writeFileSync(outputPath, source);
  process.stdout.write("ALREADY_PRESENT\n");
} else if (counts.some(count => count !== 0)) {
  throw new Error("PARTNER_RPC_ALLOWLIST_PARTIAL_STATE");
} else {
  const anchor =
    '  androiddb_v0_admin_agent_restore: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_agent_restore($1::text,$2::uuid,$3::text) AS result", args: ["p_fallback_id","p_pair_code"] },';
  if (map.split(anchor).length - 1 !== 1) {
    throw new Error("PARTNER_RPC_ALLOWLIST_INSERT_ANCHOR_MISSING_OR_DUPLICATED");
  }
  const patched = source.replace(anchor, anchor + "\n" + entries.join("\n"));
  const patchedStart = patched.indexOf("const RPC = {");
  const patchedEnd = patched.indexOf("\n};", patchedStart);
  const patchedMap = patched.slice(patchedStart, patchedEnd + 3);
  for (let i = 0; i < names.length; i++) {
    const line = patchedMap.split("\n").find(value => value.includes(names[i] + ":"));
    if (line !== entries[i]) throw new Error("PARTNER_RPC_PATCH_POSTCHECK_FAILED:" + names[i]);
  }
  writeFileSync(outputPath, patched);
  process.stdout.write("PATCHED\n");
}
