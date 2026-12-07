import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const html = readFileSync("admin-androiddb-v0/app/src/main/assets/index.html", "utf8");
const java = readFileSync("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java", "utf8");
const transport = readFileSync("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/GatewayHttpClient.java", "utf8");
const gradle = readFileSync("admin-androiddb-v0/app/build.gradle", "utf8");
const manifest = readFileSync("admin-androiddb-v0/app/src/main/AndroidManifest.xml", "utf8");

test("Admin UI translates HTTP 429 and applies a Retry-After cooldown", () => {
  assert.match(html, /status===429/);
  assert.match(html, /GATEWAY_RATE_LIMITED/);
  assert.match(html, /retry_after_seconds/);
  assert.match(html, /startLoginCooldown\\(seconds,reason\\)/);
  assert.match(html, /loginCooldownUntilMs/);
  assert.match(html, /Login masih ditahan sementara/);
});

test("Direct pinned HTTPS bridge preserves Retry-After for login cooldown", () => {
  assert.match(java, /response\\.retryAfterSeconds\\(\\)/);
  assert.match(java, /status == 429 && !result\\.has\\("error"\\)/);
  assert.match(java, /retry_after_seconds/);
  assert.match(transport, /header\\("retry-after"\\)/);
  assert.match(transport, /SimpleDateFormat/);
});

test("0.5.5 direct-pinned-TLS preview keeps the 429 cooldown and uses a side-by-side package", () => {
  assert.match(gradle, /applicationId "com\\.anigames\\.billingadmin\\.coinrp10\\.fix055"/);
  assert.match(gradle, /versionCode 28/);
  assert.match(gradle, /versionName "0\\.5\\.5-direct-pinned-gateway-preview"/);
  assert.match(manifest, /0\\.5\\.5 Direct TLS Preview/);
  assert.match(html, /v0\\.5\\.5/);
});

test("login rate-limit remains enforced instead of being bypassed", () => {
  assert.match(html, /Percobaan login Owner mencapai batas keamanan/);
  assert.ok(html.includes("Gateway/Cloudflare membatasi permintaan Admin sementara"));
});
