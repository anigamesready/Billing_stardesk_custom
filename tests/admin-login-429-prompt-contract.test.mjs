import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const html = readFileSync("admin-androiddb-v0/app/src/main/assets/index.html", "utf8");
const java = readFileSync("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java", "utf8");
const transport = readFileSync("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/GatewayHttpClient.java", "utf8");
const gradle = readFileSync("admin-androiddb-v0/app/build.gradle", "utf8");
const manifest = readFileSync("admin-androiddb-v0/app/src/main/AndroidManifest.xml", "utf8");

test("Admin UI translates HTTP 429 and applies a Retry-After cooldown", () => {
  assert.ok(html.includes("status===429"));
  assert.ok(html.includes("GATEWAY_RATE_LIMITED"));
  assert.ok(html.includes("retry_after_seconds"));
  assert.ok(html.includes("startLoginCooldown(seconds,reason)"));
  assert.ok(html.includes("loginCooldownUntilMs"));
  assert.ok(html.includes("Login masih ditahan sementara"));
});

test("Direct pinned HTTPS bridge preserves Retry-After for login cooldown", () => {
  assert.ok(java.includes("response.retryAfterSeconds()"));
  assert.ok(java.includes('status == 429 && !result.has("error")'));
  assert.ok(java.includes("retry_after_seconds"));
  assert.ok(transport.includes('header("retry-after")'));
  assert.ok(transport.includes("SimpleDateFormat"));
});

test("0.5.5 direct-pinned-TLS preview keeps the 429 cooldown and uses a side-by-side package", () => {
  assert.ok(gradle.includes('applicationId "com.anigames.billingadmin.coinrp10.fix055"'));
  assert.ok(gradle.includes("versionCode 28"));
  assert.ok(gradle.includes('versionName "0.5.5-direct-pinned-gateway-preview"'));
  assert.ok(manifest.includes("0.5.5 Direct TLS Preview"));
  assert.ok(html.includes("v0.5.5"));
});

test("login rate-limit remains enforced instead of being bypassed", () => {
  assert.ok(html.includes("Percobaan login Owner mencapai batas keamanan"));
  assert.ok(html.includes("Gateway/Cloudflare membatasi permintaan Admin sementara"));
});
