import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8").replace(/\r\n/g, "\n");
const server = read("backend/android-db/server/server.mjs");
const updater = read("backend/android-db/termux/upgrade-stardesk-agent-idle-power-058.sh");

test("StarDesk API exposes the DB-backed GET /health route", () => {
  const start = server.indexOf('if (path === "/health" && req.method === "GET") {');
  assert.notEqual(start, -1, "GET /health route must exist");
  const end = server.indexOf('if (path.startsWith("/auth/v1/"))', start);
  assert.notEqual(end, -1, "health route boundary must remain detectable");
  const route = server.slice(start, end);
  assert.ok(route.includes('await query("SELECT 1");'), "health must verify database connectivity");
  assert.ok(route.includes("return send(res,200"), "health route must return HTTP 200 on success");
});

test("DB058 updater checks the real /health route before and after API restart", () => {
  assert.ok(updater.includes("api_health_route_ready()"), "must verify installed server source has DB-backed health route");
  assert.match(updater, /api_health_ok(?:\(\))?\s*\{\s*curl -4 -fsS --max-time 3 "http:\/\/127\.0\.0\.1:8789\/health"/);
  assert.ok(updater.includes("api_health_route_ready || die"), "must fail closed for incompatible local server source");
  assert.ok(updater.includes("api_health_ok || die"), "initial API probe must be fail-closed");
  assert.ok(updater.includes("service_running && api_health_ok"), "post-restart API probe must use same health route");
  assert.ok(!updater.includes("/healthz"), "obsolete nonexistent /healthz endpoint must not return");
});
