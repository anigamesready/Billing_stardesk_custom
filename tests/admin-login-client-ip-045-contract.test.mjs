import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const protocol = readFileSync("backend/android-db/relay-agent/protocol.mjs", "utf8");
const agent = readFileSync("backend/android-db/relay-agent/agent.mjs", "utf8");
const api = readFileSync("backend/android-db/server/server.mjs", "utf8");

test("authenticated relay envelope validates and preserves the original client IP", () => {
  assert.match(protocol, /import \\{ isIP \\} from "node:net"/);
  assert.match(protocol, /input\\.clientIp/);
  assert.match(protocol, /isIP\\(clientIp\\) === 0/);
  assert.match(protocol, /clientIp, headers, body/);
});

test("Relay Agent forwards only the validated envelope IP to the loopback API", () => {
  assert.match(agent, /"x-ani-edge-client-ip": request\\.clientIp/);
  assert.match(protocol, /const clientIp = typeof input\\.clientIp === "string"/);
});

test("Owner login rate-limit is partitioned by verified client IP, not shared loopback IP", () => {
  assert.match(api, /import \\{ isIP \\} from "node:net"/);
  assert.match(api, /function adminLoginClientIp\\(req\\)/);
  assert.match(api, /isLoopback && forwarded\\.length <= 64 && isIP\\(forwarded\\) > 0/);
  assert.match(api, /async function adminLogin\\(username, password, req\\) \\{\\s*const ip = adminLoginClientIp\\(req\\);/);
  assert.match(api, /async function billingLogin\\(username, password, req\\) \\{\\s*const key = bucketHash\\("billing-login", clientIp\\(req\\)/);
  assert.match(api, /LOGIN_RATE_LIMITED/);
});
