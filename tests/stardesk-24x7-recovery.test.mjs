import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const api = await readFile(new URL("../backend/android-db/server/server.mjs", import.meta.url), "utf8");
const installer = await readFile(new URL("../backend/android-db/termux/install-stardesk-24x7-recovery.sh", import.meta.url), "utf8");

test("StarDesk API keeps retrying while PostgreSQL is restarting", () => {
  assert.match(api, /keepAlive:\s*true/);
  assert.match(api, /keepAliveInitialDelayMillis:\s*10000/);
  assert.match(api, /application_name:\s*"stardesk-custom-v0-api"/);
  assert.match(api, /pool\.on\("error"/);
  assert.match(api, /event:\s*"postgres_idle_client_error"/);
  assert.match(api, /async function waitForDatabase\(\)/);
  assert.match(api, /await waitForDatabase\(\);/);
  assert.match(api, /event:\s*"postgres_startup_wait"/);
  assert.match(api, /Math\.min\(30000,\s*1000\s*\*/);
});

test("Termux recovery enables only PostgreSQL and the two StarDesk services", () => {
  assert.match(installer, /SERVICES=\(postgres stardesk-custom-v0-api ani-games-stardesk-relay-agent\)/);
  assert.match(installer, /00-ani-stardesk-24x7/);
  assert.match(installer, /start-services\.sh/);
  assert.match(installer, /termux-wake-lock/);
  assert.match(installer, /rm -f "\$SERVICE_ROOT\/\$service\/down"/);
  assert.match(installer, /androiddb_v0_036_coin_native_rp10/);
  assert.match(installer, /1\|10\|androiddb_v0_036_coin_native_rp10/);
  assert.match(installer, /stardesk_api_ready/);
  assert.match(installer, /gateway_health/);
  assert.doesNotMatch(installer, /sv\s+down\s+postgres/);
  assert.doesNotMatch(installer, /sv\s+restart\s+postgres/);
  assert.doesNotMatch(installer, /sv\s+(?:up|down|restart)\s+ani-games-ready-api/);
  assert.doesNotMatch(installer, /DROP\s+DATABASE|TRUNCATE\s+TABLE|coin_scale\s*=\s*100/i);
});

test("Boot hook contains API and public relay health probes without credentials", () => {
  const boot = installer.split("<<'BOOT'")[1]?.split("\nBOOT")[0] || "";
  assert.match(boot, /API_HEALTH="http:\/\/127\.0\.0\.1:8789\/health"/);
  assert.match(boot, /GATEWAY_HEALTH="https:\/\/ani-games-db-android-stage-gateway/);
  assert.match(boot, /stardesk-custom-v0-api/);
  assert.match(boot, /ani-games-stardesk-relay-agent/);
  assert.match(boot, /termux-wake-lock/);
  assert.doesNotMatch(boot, /DATABASE_URL|RELAY_SHARED_SECRET|ANI_API_PEPPER/);
});
