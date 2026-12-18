import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { execFileSync } from "node:child_process";

const updaterPath = "backend/android-db/termux/upgrade-stardesk-admin-rental-delete-050.sh";
const updater = readFileSync(updaterPath, "utf8");
const server = readFileSync("backend/android-db/server/server.mjs", "utf8");
const migration046 = readFileSync("backend/android-db/migrations/046_owner_pro_pc_revenue_claims.sql", "utf8");
const migration047 = readFileSync("backend/android-db/migrations/047_coin_meter_total_lots_fifo_projection.sql", "utf8");
const migration048 = readFileSync("backend/android-db/migrations/048_agent_sleep_command.sql", "utf8");

test("unified updater pins all immutable server, DB, dependency and app audit inputs", () => {
  for (const token of [
    'API_SOURCE_REF="94f1d031be4109f81fb4004b958a454d02d0650e"',
    'SLEEP_SOURCE_REF="61a39cbd50a65c3a066008274f2d4547a4d74c27"',
    'UI_SOURCE_REF="3f4c72c8ac6691320266d1f2d843dc90eed95a86"',
    'EXPECTED_SERVER_BLOB="9898e5dadd83409b525eb68b7f8c8c0b4814de8f"',
    'EXPECTED_LIMITER_BLOB="3b47c0b9cb5b6b79a0906d407e6df0332d58a9a1"',
    'EXPECTED_046_BLOB="44dae78c0f3098fef748cb7feaa89241ce032048"',
    'EXPECTED_047_BLOB="9715bb030d37d700e35d0e4247306f25f172ab3c"',
    'EXPECTED_048_BLOB="ee5aa190e51fa47be10197c34f3693cf76588d2c"',
    'download_pinned "backend/android-db/server/server.mjs"',
    'download_pinned "backend/android-db/migrations/048_agent_sleep_command.sql"'
  ]) assert.ok(updater.includes(token), "missing pin/download contract: " + token);
});

test("embedded API audit enumerates all public routes, client RPCs and SQL signatures", () => {
  const startToken = 'node --input-type=module - "$NEW_SERVER"';
  const startAt = updater.indexOf(startToken);
  assert.ok(startAt >= 0, "embedded source-audit Node program not found");
  const heredocAt = updater.indexOf("<<'NODE'\n", startAt);
  assert.ok(heredocAt > startAt, "embedded source-audit heredoc not found");
  const bodyStart = heredocAt + "<<'NODE'\n".length;
  const bodyEnd = updater.indexOf("\nNODE\n", bodyStart);
  assert.ok(bodyEnd > bodyStart, "embedded source-audit heredoc end not found");
  const parser = updater.slice(bodyStart, bodyEnd);

  const temp = mkdtempSync(join(tmpdir(), "stardesk-owner-sleep-manifest-"));
  try {
    const serverPath = resolve("backend/android-db/server/server.mjs");
    const adminPath = resolve("admin-androiddb-v0/app/src/main/assets/index.html");
    const ownerPath = resolve("owner-android/app/src/main/assets/index.html");
    const partnerPath = resolve("reseller-android/app/src/main/assets/index.html");
    const remotePath = resolve("android-client/app/src/main/assets/index.html");
    const parserPath = join(temp, "rpc-manifest-audit.mjs");
    writeFileSync(parserPath, parser, "utf8");
    execFileSync(process.execPath, [
      parserPath, serverPath, serverPath,
      adminPath, ownerPath, partnerPath, remotePath, temp
    ], { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });

    const summary = readFileSync(join(temp, "rpc-manifest-summary.txt"), "utf8");
    assert.match(summary, /RPC_MAP=163\n/);
    assert.match(summary, /PUBLIC_ROUTES=173\n/);
    assert.match(summary, /PROTECTED_ROUTES=163\n/);
    assert.match(summary, /SQL_FUNCTION_SIGNATURES=206\n/);

    const routes = readFileSync(join(temp, "public-routes.txt"), "utf8").trim().split("\n");
    const protectedRoutes = readFileSync(join(temp, "protected-routes.txt"), "utf8").trim().split("\n");
    const signatures = readFileSync(join(temp, "api-function-signatures.txt"), "utf8").trim().split("\n");
    assert.equal(routes.length, 173);
    assert.equal(protectedRoutes.length, 163);
    assert.equal(signatures.length, 206);
    assert.ok(!routes.includes("remote_play_watchdog_sweep"), "internal watchdog must not become a public RPC route");
    assert.ok(signatures.includes("api.remote_play_watchdog_sweep()"), "internal watchdog SQL EXECUTE must be audited");
    assert.ok(signatures.includes("api.admin_login_rate_limit_clear(text[])"), "array-typed SQL signatures must be preserved");
    assert.ok(signatures.includes("api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)"));
    assert.ok(signatures.includes("api.androiddb_v0_admin_delete_rental(text,uuid)"));
    assert.ok(signatures.includes("api.androiddb_v0_owner_context(text)"));
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
});

test("Owner Pro, FIFO and Sleep migrations have explicit fail-closed/idempotent state contracts", () => {
  assert.ok(updater.includes('OWNER_TABLES" = "0" ] || [ "$OWNER_TABLES" = "5"'));
  assert.ok(updater.includes('Owner Pro schema parsial'));
  assert.ok(updater.includes('OWNER_FN_COUNT" = "13"'));
  assert.ok(updater.includes("v_cursor:=v_cursor+"));
  assert.ok(updater.includes("RETURN v_cursor+"));
  assert.ok(updater.includes('OLD_COMMAND_CONSTRAINT" = "0"'));
  assert.ok(updater.includes('NEW_COMMAND_CONSTRAINT" = "0"'));
  assert.ok(updater.includes("ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION"));
  assert.ok(migration046.includes("owner_pc_revenue_ledger"));
  assert.ok(migration047.includes("v_cursor:=v_cursor+"));
  assert.ok(migration048.includes("interval '7 days'"));
  assert.ok(migration048.includes("ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION"));
  assert.ok(migration048.includes("ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION"));
  assert.ok(migration048.includes("remote_play.sessions"));
  assert.ok(updater.includes("ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION"));
});

test("all SQL API functions are checked and only exact function privileges are repaired", () => {
  assert.ok(updater.includes("api-function-signatures.txt"));
  assert.ok(updater.includes("to_regprocedure('$sig') IS NOT NULL"));
  assert.ok(updater.includes("has_function_privilege('stardesk_v0_runtime',sig,'EXECUTE')"));
  assert.ok(updater.includes("has_function_privilege('stardesk_v0_login',sig,'EXECUTE')"));
  assert.doesNotMatch(updater, /REVOKE ALL ON FUNCTION/i, "update must preserve existing PUBLIC/legacy role grants");
  assert.ok(updater.includes("GRANT EXECUTE ON FUNCTION %%s TO stardesk_v0_runtime"));
  assert.ok(updater.includes("GRANT stardesk_v0_runtime TO stardesk_v0_login"));
  assert.doesNotMatch(updater, /GRANT EXECUTE ON ALL FUNCTIONS/i);
  assert.doesNotMatch(updater, /GRANT SELECT ON ALL TABLES/i);
  assert.ok(updater.includes("NOT has_table_privilege('stardesk_v0_runtime','androiddb_v0.owner_pc_revenue_ledger','SELECT')"));
  assert.ok(updater.includes("NOT has_table_privilege('stardesk_v0_login','androiddb_v0.owner_pc_revenue_ledger','SELECT')"));
});

test("DB and API backups are verified before migrations, exact grants or API replacement", () => {
  const backup = updater.indexOf('pg_dump -h "$PREFIX/tmp"');
  const verify = updater.indexOf('pg_restore --list "$DB_BACKUP"');
  const migration = updater.indexOf('psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_046"');
  const grant = updater.indexOf('psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$TMP_DIR/api-exact-grants.sql"');
  const apiReplace = updater.indexOf('mv -f "$NEW_SERVER_STAGE" "$API_FILE"');
  assert.ok(backup >= 0 && verify > backup);
  assert.ok(migration > verify);
  assert.ok(grant > verify);
  assert.ok(apiReplace > verify);
  assert.ok(updater.includes('sha256sum "$DB_BACKUP"'));
  assert.ok(updater.includes('cp -p "$API_FILE" "$API_BACKUP"'));
  assert.ok(updater.includes('cp -p "$LIMITER_FILE" "$LIMITER_BACKUP"'));
  assert.ok(updater.includes('restore_api(){'));
});

test("live update is blocked during active rental and restarts only the isolated API", () => {
  const active = updater.indexOf("status IN ('requested','connected')");
  const remote = updater.indexOf("status IN ('starting','active') AND settled_at IS NULL");
  const backup = updater.indexOf('pg_dump -h "$PREFIX/tmp"');
  const restart = updater.indexOf('sv" restart "$SERVICE_NAME"');
  assert.ok(active >= 0 && remote > active && backup > remote);
  assert.ok(updater.includes("remote_play.sessions"));
  assert.ok(restart > backup);
  assert.ok(updater.includes('SERVICE_NAME="stardesk-custom-v0-api"'));
  assert.ok(updater.includes('API_PORT="8789"'));
  assert.doesNotMatch(updater, /sv" restart postgres|sv" restart ani-games|wrangler|cloudflared.*restart/i);
  assert.ok(updater.includes('http://127.0.0.1:$API_PORT/health'));
  assert.ok(updater.includes('if [ "$CODE" != "401" ]'));
  assert.ok(updater.includes("RPC_NOT_ALLOWED"));
  assert.ok(updater.includes("163 protected HTTP RPC checks"));
});
