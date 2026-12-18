import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const updaterPath = "backend/android-db/termux/upgrade-stardesk-admin-rental-delete-050.sh";
const updater = readFileSync(updaterPath, "utf8");
const migration = readFileSync("backend/android-db/migrations/049_agent_hibernate_auto_power_policy.sql", "utf8");

test("unified updater pins the power migration and Admin UI to immutable content", () => {
  for (const token of [
    'DB_NAME="stardesk_custom_v0"',
    'API_PORT="8789"',
    'SERVICE_NAME="stardesk-custom-v0-api"',

    'API_SOURCE_REF="94f1d031be4109f81fb4004b958a454d02d0650e"',
    'EXPECTED_046_BLOB="44dae78c0f3098fef748cb7feaa89241ce032048"',
    'download_pinned "backend/android-db/migrations/046_owner_pro_pc_revenue_claims.sql" "$EXPECTED_046_BLOB" "$MIGRATION_046" "$API_SOURCE_REF"',
    'POWER_SOURCE_REF="e72be37db05d7e75b105185da37b5f2489cc8af3"',
    'EXPECTED_049_BLOB="a519a0d30b61c81a0bf00ef83116846eb9f7e4bc"',
    'EXPECTED_ADMIN_HTML_BLOB="f6bbd76f92b5800c375363b9578f166958204c5d"',
    'download_pinned "backend/android-db/migrations/049_agent_hibernate_auto_power_policy.sql" "$EXPECTED_049_BLOB" "$MIGRATION_049" "$POWER_SOURCE_REF"',
    'download_pinned "admin-androiddb-v0/app/src/main/assets/index.html" "$EXPECTED_ADMIN_HTML_BLOB" "$ADMIN_HTML" "$API_SOURCE_REF"',
    'download_pinned "backend/android-db/server/server.mjs"',
    "RPC_MAP=",
    "PUBLIC_ROUTES=",
    "PROTECTED_ROUTES=",
    "SQL_FUNCTION_SIGNATURES=",
    "163 map entries, 173 public routes, 163 protected routes, 206 SQL function signatures"
  ]) assert.ok(updater.includes(token), "missing immutable update contract: " + token);
});

test("Termux updater recognizes clean DB048/DB049 states and stops on partial DB049", () => {
  for (const token of [
    "POWER_COMMAND_CONSTRAINT=",
    "POWER_ENQUEUE_FN=",
    "POWER_HEARTBEAT_FN=",
    "POWER_COMPLETE=0",
    "printf '%s' \"$POWER_ENQUEUE_FN\" | grep -Fq \"'hibernate'\"",
    "printf '%s' \"$POWER_ENQUEUE_FN\" | grep -Fq \"'power_policy'\"",
    "printf '%s' \"$POWER_HEARTBEAT_FN\" | grep -Fq \"'power_guard'\"",
    "DB049 berada pada kondisi campuran constraint/enqueue/heartbeat",
    'if [ "$POWER_COMPLETE" = "0" ]; then',
    '-f "$MIGRATION_049"'
  ]) assert.ok(updater.includes(token), "missing DB049 state verification: " + token);
  assert.ok(migration.includes("AGENT_POWER_049_MIXED_OR_UNRECOGNIZED_FUNCTION_STATE"));
});

test("database and API backups are verified before all DB046-049 migrations or API replacement", () => {
  const backup = updater.indexOf('pg_dump -h "$PREFIX/tmp"');
  const verify = updater.indexOf('pg_restore --list "$DB_BACKUP"');
  const migration046 = updater.indexOf('psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_046"');
  const migration047 = updater.indexOf('psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_047"');
  const migration048 = updater.indexOf('psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_048"');
  const migration049 = updater.indexOf('psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_049"');
  const apiReplace = updater.indexOf('mv -f "$NEW_SERVER_STAGE" "$API_FILE"');
  assert.ok(backup >= 0 && verify > backup);
  assert.ok(migration046 > verify && migration047 > verify && migration048 > verify && migration049 > verify);
  assert.ok(apiReplace > verify);
  assert.ok(updater.includes('sha256sum "$DB_BACKUP"'));
  assert.ok(updater.includes('cp -p "$API_FILE" "$API_BACKUP"'));
  assert.ok(updater.includes('cp -p "$LIMITER_FILE" "$LIMITER_BACKUP"'));
  assert.ok(updater.includes("pg_restore --list"));
  assert.ok(updater.includes("DB backup SHA256"));
});

test("update is blocked during active Coin/Remote Play and limits restarts to API 8789", () => {
  const activeCoin = updater.indexOf("status IN ('requested','connected')");
  const activeRemote = updater.indexOf("status IN ('starting','active') AND settled_at IS NULL");
  const backup = updater.indexOf('pg_dump -h "$PREFIX/tmp"');
  const restart = updater.indexOf('sv" restart "$SERVICE_NAME"');
  assert.ok(activeCoin >= 0 && activeRemote > activeCoin && backup > activeRemote);
  assert.ok(updater.includes("SERVICE_NAME=\"stardesk-custom-v0-api\""));
  assert.ok(updater.includes("API_PORT=\"8789\""));
  assert.doesNotMatch(updater, /sv" restart postgres|sv" restart ani-games|wrangler|cloudflared.*restart/i);
  assert.ok(updater.includes('http://127.0.0.1:$API_PORT/health'));
  assert.ok(updater.includes("ROUTE_FAILURES"));
  assert.ok(updater.includes("163 protected HTTP RPC checks"));
  assert.ok(restart > backup);
});

test("exact API function checks and protected HTTP route smoke remain comprehensive", () => {
  assert.ok(updater.includes("api-function-signatures.txt"));
  assert.ok(updater.includes("to_regprocedure('$sig') IS NOT NULL"));
  assert.ok(updater.includes("has_function_privilege('stardesk_v0_runtime',sig,'EXECUTE')"));
  assert.ok(updater.includes("has_function_privilege('stardesk_v0_login',sig,'EXECUTE')"));
  assert.doesNotMatch(updater, /REVOKE ALL ON FUNCTION/i);
  assert.doesNotMatch(updater, /GRANT EXECUTE ON ALL FUNCTIONS/i);
  assert.doesNotMatch(updater, /GRANT SELECT ON ALL TABLES/i);
  assert.ok(updater.includes('if [ "$CODE" != "401" ]'));
  assert.ok(updater.includes('! grep -q \'AUTH_REQUIRED\' "$RESPONSE"'));
  assert.ok(updater.includes('grep -q \'RPC_NOT_ALLOWED\' "$RESPONSE"'));
});
