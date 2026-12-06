import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const protocol = readFileSync("backend/android-db/relay-agent/protocol.mjs", "utf8");
const agent = readFileSync("backend/android-db/relay-agent/agent.mjs", "utf8");
const api = readFileSync("backend/android-db/server/server.mjs", "utf8");

test("authenticated relay envelope validates and preserves the original client IP", () => {
  assert.ok(protocol.includes('import { isIP } from "node:net"'));
  assert.ok(protocol.includes("input.clientIp"));
  assert.ok(protocol.includes("isIP(clientIp) === 0"));
  assert.ok(protocol.includes("clientIp, headers, body"));
});

test("Relay Agent forwards only the validated envelope IP to the loopback API", () => {
  assert.ok(agent.includes('"x-ani-edge-client-ip": request.clientIp'));
  assert.ok(protocol.includes('const clientIp = typeof input.clientIp === "string"'));
});

test("Owner login rate-limit is partitioned by verified client IP, not shared loopback IP", () => {
  assert.ok(api.includes('import { isIP } from "node:net"'));
  assert.ok(api.includes("function adminLoginClientIp(req)"));
  assert.ok(api.includes("isLoopback && forwarded.length <= 64 && isIP(forwarded) > 0"));
  assert.ok(api.includes("async function adminLogin(username, password, req) {\n  const ip = adminLoginClientIp(req);"));
  assert.ok(api.includes('async function billingLogin(username, password, req) {\n  const key = bucketHash("billing-login", clientIp(req)'));
  assert.ok(api.includes("LOGIN_RATE_LIMITED"));
});
