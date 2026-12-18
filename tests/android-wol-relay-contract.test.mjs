import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const manifest = read("wol-relay-android/app/src/main/AndroidManifest.xml");
const gradle = read("wol-relay-android/app/build.gradle");
const gateway = read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/GatewayTransport.java");
const store = read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/RelayStore.java");
const service = read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/RelayService.java");
const wake = read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/WakeOnLan.java");
const app = read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/MainActivity.java");
const migration = read("backend/android-db/migrations/049_androiddb_v0_wol_multirelay.sql");
const server = read("backend/android-db/server/server.mjs");

test("Relay declares a connected-device foreground service with visible boot and battery controls", () => {
  assert.ok(manifest.includes("FOREGROUND_SERVICE_CONNECTED_DEVICE"));
  assert.ok(manifest.includes('android:foregroundServiceType="connectedDevice"'));
  assert.ok(manifest.includes("RECEIVE_BOOT_COMPLETED"));
  assert.ok(manifest.includes("REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"));
  assert.ok(manifest.includes('android:allowBackup="false"'));
  assert.ok(service.includes("START_STICKY"));
  assert.ok(service.includes("setOngoing(true)"));
  assert.ok(service.includes("wakeLock.acquire();"));
  assert.ok(service.includes("wakeLock.release()"));
  assert.ok(wake.includes("WifiManager.WifiLock"));
  assert.ok(wake.includes("wifiLock.acquire();"));
  assert.equal(gradle.includes("targetSdk 35"), true);
});

test("Relay credentials use Android Keystore and gateway transport verifies TLS hostname", () => {
  assert.ok(store.includes("AndroidKeyStore"));
  assert.ok(store.includes("AES/GCM/NoPadding"));
  assert.ok(gateway.includes("104.18.13.15"));
  assert.ok(gateway.includes("104.18.12.15"));
  assert.ok(gateway.includes("new SNIHostName(HOST)"));
  assert.ok(gateway.includes("getDefaultHostnameVerifier().verify(HOST"));
  assert.ok(!gateway.includes("trustAll"));
  assert.ok(!gateway.includes("ALLOW_ALL_HOSTNAME_VERIFIER"));
});

test("Relay sends validated WoL frames to the paired PC and acknowledges delivery", () => {
  assert.ok(wake.includes("WOL_MAC_INVALID"));
  assert.ok(wake.includes("setBroadcast(true)"));
  assert.ok(wake.includes("16 * mac.length"));
  assert.ok(service.includes("/stardesk/device/wol/poll"));
  assert.ok(service.includes("/stardesk/device/wol/ack"));
  assert.ok(service.includes("targetMac"));
  assert.ok(service.includes("broadcastAddress"));
});

test("Owner enrollment, one-time PC pairing code, and relay revoke are connected", () => {
  assert.ok(app.includes("/stardesk/device/wol/enroll"));
  assert.ok(app.includes("/stardesk/device/wol/pair-code"));
  assert.ok(app.includes("/stardesk/device/wol/revoke"));
  assert.ok(server.includes("androiddb_v0_wol_relay_register"));
  assert.ok(server.includes("androiddb_v0_wol_relay_create_pairing_code"));
  assert.ok(migration.includes("androiddb_v0_agent_pair_wol_relay"));
  assert.ok(migration.includes("androiddb_v0_agent_unpair_wol_relay"));
  assert.ok(migration.includes("androiddb_v0_admin_wol_enqueue"));
});

test("Relay service uses bounded retries; app does not claim unlimited uptime", () => {
  assert.ok(service.includes("Math.min(60000L, delayMs * 2L)"));
  assert.ok(service.includes("HEARTBEAT_INTERVAL_MS"));
  assert.ok(service.includes("POLL_INTERVAL_MS"));
  assert.ok(app.includes("best effort"));
});


test("Android relay UI explains sequential pairing for multiple PCs on one LAN", () => {
  const main = read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/MainActivity.java");
  assert.ok(main.includes("dapat melayani banyak PC"));
  assert.ok(main.includes("buat kode baru untuk PC berikutnya"));
});

test("Cached ONLINE status expires with the server's 90-second Relay lease", () => {
  const policy = read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/RelayStatusPolicy.java");
  assert.ok(policy.includes("STALE_AFTER_MS = 90_000L"));
  assert.ok(policy.includes('"DIHENTIKAN".equals(value)'));
  assert.ok(policy.includes("now - updatedAt >= STALE_AFTER_MS"));
  assert.ok(store.includes('"status_updated_at"'));
  assert.ok(store.includes('out.put("updatedAt"'));
  assert.ok(app.includes("RelayStatusPolicy.isStale"));
  assert.ok(app.includes("KONEKSI TIDAK TERVERIFIKASI"));
});

test("Opening a paired Relay app retries a stale service without clearing pairing", () => {
  assert.ok(app.includes("resumeStaleRelayIfNeeded();"));
  assert.ok(app.includes("startForegroundService(service)"));
  assert.ok(app.includes('RelayStore.setStatus(this, "MENCOBA SAMBUNG ULANG"'));
  assert.ok(app.includes("RelayStore.readToken(this) == null"));
  const resumeStart = app.indexOf("private void resumeStaleRelayIfNeeded()");
  const resumeEnd = app.indexOf("@Override", resumeStart);
  assert.ok(resumeStart >= 0 && resumeEnd > resumeStart);
  assert.ok(!app.slice(resumeStart, resumeEnd).includes("RelayStore.clearToken"));
});

test("Relay app version is consistent across package, manifest, and server heartbeat", () => {
  assert.ok(gradle.includes("versionCode 4"));
  assert.ok(gradle.includes('versionName "1.0.3-stardesk-multipc-preview"'));
  assert.ok(manifest.includes("Ani Games Ready WoL Relay 1.0.3 SAFE-TEST"));
  assert.ok(service.includes("1.0.3-stardesk-multipc-preview"));
  assert.ok(gateway.includes("Ani-WoL-Relay/1.0.3"));
});
