import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const html = readFileSync("admin-androiddb-v0/app/src/main/assets/index.html", "utf8");
const java = readFileSync("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java", "utf8");
const gradle = readFileSync("admin-androiddb-v0/app/build.gradle", "utf8");
const manifest = readFileSync("admin-androiddb-v0/app/src/main/AndroidManifest.xml", "utf8");

test("Admin UI translates HTTP 429 and applies a Retry-After cooldown", () => {
  assert.match(html, /status===429/);
  assert.match(html, /GATEWAY_RATE_LIMITED/);
  assert.match(html, /retry_after_seconds/);
  assert.match(html, /startLoginCooldown\\(seconds,reason\\)/);
  assert.match(html, /loginCooldownUntilMs/);
  assert.match(html, /Login masih ditahan sementara/);
  assert.match(html, /Cek koneksi hanya memeriksa Gateway/);
  assert.match(html, /Gateway\\/Cloudflare sedang membatasi pemeriksaan status/);
});

test("Native Android bridge preserves non-JSON gateway errors and Retry-After", () => {
  assert.match(java, /catch \\(JSONException malformedJson\\)/);
  assert.match(java, /getHeaderFieldDate\\("Retry-After"/);
  assert.match(java, /status == 429 && !result\\.has\\("error"\\)/);
  assert.match(java, /retry_after_seconds/);
  assert.match(java, /0\\.5\\.3-admin-login-client-ip-forward-preview/);
});

test("0.5.3 prompt build has a separate package identity and correct version", () => {
  assert.match(gradle, /applicationId "com\\.anigames\\.billingadmin\\.coinrp10\\.fix053"/);
  assert.match(gradle, /versionCode 26/);
  assert.match(gradle, /versionName "0\\.5\\.3-admin-login-client-ip-forward-preview"/);
  assert.match(manifest, /0\\.5\\.3 Preview/);
  assert.match(html, /v0\\.5\\.3/);
});

test("login rate-limit remains enforced with a clear per-IP cooldown prompt", () => {
  assert.match(html, /Batas keamanan login Owner tercapai: maksimal 5 percobaan dalam 15 menit/);
  assert.match(html, /Gateway\\/Cloudflare\\/Relay membatasi permintaan Admin sementara/);
});
