import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const html = readFileSync("admin-androiddb-v0/app/src/main/assets/index.html", "utf8");
const java = readFileSync("admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java", "utf8");
const gradle = readFileSync("admin-androiddb-v0/app/build.gradle", "utf8");
const manifest = readFileSync("admin-androiddb-v0/app/src/main/AndroidManifest.xml", "utf8");

test("Admin UI translates HTTP 429 and applies a Retry-After cooldown", () => {
  for (const token of [
    "status===429",
    "GATEWAY_RATE_LIMITED",
    "retry_after_seconds",
    "startLoginCooldown(seconds,reason)",
    "loginCooldownUntilMs",
    "Login masih ditahan sementara",
    "Cek koneksi hanya memeriksa Gateway",
    "Gateway/Cloudflare sedang membatasi pemeriksaan status"
  ]) assert.ok(html.includes(token), "Admin UI missing " + token);
});

test("Native Android bridge preserves non-JSON gateway errors and Retry-After", () => {
  for (const token of [
    "catch (JSONException malformedJson)",
    'getHeaderFieldDate("Retry-After"',
    'status == 429 && !result.has("error")',
    "retry_after_seconds",
    "0.5.3-admin-login-client-ip-forward-preview"
  ]) assert.ok(java.includes(token), "Native bridge missing " + token);
});

test("0.5.3 prompt build has a separate package identity and correct version", () => {
  assert.ok(gradle.includes('applicationId "com.anigames.billingadmin.coinrp10.fix053"'));
  assert.ok(gradle.includes("versionCode 26"));
  assert.ok(gradle.includes('versionName "0.5.3-admin-login-client-ip-forward-preview"'));
  assert.ok(manifest.includes("0.5.3 Preview"));
  assert.ok(html.includes("v0.5.3"));
});

test("login rate-limit remains enforced with a clear per-IP cooldown prompt", () => {
  assert.ok(html.includes("Batas keamanan login Owner tercapai: maksimal 5 percobaan dalam 15 menit"));
  assert.ok(html.includes("Gateway/Cloudflare/Relay membatasi permintaan Admin sementara"));
});
