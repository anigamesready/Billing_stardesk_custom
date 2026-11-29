import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const runner = read("backend/android-db/termux/upgrade-stardesk-native-coin-0361.sh");
const migration = read("backend/android-db/migrations/036_native_coin_rp10.sql");

test("Native Coin 036.1 runner is pinned to the StarDesk-only database, API and service", () => {
  assert.match(runner, /DB_NAME="stardesk_custom_v0"/);
  assert.match(runner, /API_PORT="8789"/);
  assert.match(runner, /SERVICE_NAME="stardesk-custom-v0-api"/);
  assert.match(runner, /MIGRATION_BLOB="c5f128448575eb4be5b2500fa921e6590aa90282"/);
  assert.match(runner, /SERVER_BLOB="3d08d0de0455aaaf679b267a75b73de8e8649fe6"/);
  assert.doesNotMatch(runner, /sv (restart|down|up) (ani-games-ready-api|postgres)/);
});

test("Native Coin 036.1 verifies backup and active sessions before requesting API stop", () => {
  const backup = runner.indexOf("pg_dump -h");
  const activeCheck = runner.indexOf("Masih ada sesi berjalan");
  const stop = runner.indexOf('SV_DOWN_OUTPUT=');
  const migrate = runner.indexOf('cat "$MIGRATION"');
  assert.ok(activeCheck >= 0 && backup > activeCheck && stop > backup && migrate > stop);
  assert.match(runner, /pg_restore --list "\$DB_BACKUP"/);
  assert.match(runner, /coin_rental_sessions WHERE status IN \('requested','connected'\)/);
  assert.match(runner, /coalesce\(stardesk_session_state,'unknown'\)='active'/);
});

test("A short runit sv-down timeout is not mistaken for a stop failure", () => {
  assert.match(runner, /sv" down "\$SERVICE_NAME" 2>&1 \|\| true/);
  assert.match(runner, /for attempt in \$\(seq 1 60\)/);
  assert.match(runner, /\[\[ "\$SERVICE_DOWN_STATUS" == down:\* \]\]/);
  assert.match(runner, /if \[ "\$SERVICE_IS_DOWN" -ne 1 \]; then[\s\S]*sv" up "\$SERVICE_NAME"[\s\S]*wait_api_health[\s\S]*database is still schema 035/i);
  const migrate = runner.indexOf('log "API sudah benar-benar down.');
  assert.ok(migrate > runner.indexOf('for attempt in $(seq 1 60)'));
});

test("Native Coin SQL conversion is transactional and refuses a second conversion", () => {
  assert.match(migration, /^BEGIN;/);
  assert.match(migration, /COMMIT;\s*$/);
  assert.match(migration, /ANDROIDDB_V0_NATIVE_COIN_036_ALREADY_APPLIED_NO_RECONVERSION/);
  assert.match(migration, /UPDATE androiddb_v0\.coin_wallets[\s\S]*balance\/100/);
  assert.match(migration, /SET coin_scale=1,coin_price_rupiah=10/);
  assert.match(migration, /androiddb_v0_036_coin_native_rp10/);
});
