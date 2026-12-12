import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../"+path, import.meta.url), "utf8");
const preflight = read("backend/android-db/deploy/owner-pro-046-047/preflight.sql");
const postflight = read("backend/android-db/deploy/owner-pro-046-047/postflight.sql");
const deploy = read("backend/android-db/deploy/owner-pro-046-047/apply-owner-pro-046-047.sh");
const docs = read("backend/android-db/deploy/owner-pro-046-047/README.md");
const smoke = read("tests/owner-pro-046-postgres-smoke.sql");
const termux = read("backend/android-db/termux/upgrade-stardesk-owner-pro-047.sh");

test("deployment preflight is read-only and pins exact DB044/045 native Coin baseline", () => {
  assert.match(preflight,/androiddb_v0_044_admin_daily_rental_pc_schedule/);
  assert.match(preflight,/ADMIN_DAILY_RENTAL_PC_SCHEDULE_044/);
  assert.match(preflight,/REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045/);
  assert.match(preflight,/v_scale<>1 OR v_price<>10/);
  assert.match(preflight,/partial Owner Pro schema detected/);
  assert.match(preflight,/all Owner Pro tables already exist/);
  assert.doesNotMatch(preflight,/\b(CREATE|ALTER|DROP|INSERT|UPDATE|DELETE)\s+(TABLE|FUNCTION|TRIGGER|POLICY|INTO|SET)\b/i);
});

test("deployment script validates, backs up and verifies backup before migrations", () => {
  assert.match(deploy,/psql "\$DATABASE_URL".*preflight\.sql/);
  assert.match(deploy,/pg_dump --dbname="\$DATABASE_URL" --format=custom/);
  assert.match(deploy,/pg_restore --list "\$BACKUP"/);
  assert.match(deploy,/sha256sum "\$BACKUP"/);
  assert.ok(deploy.indexOf("pg_dump")<deploy.indexOf("046_owner_pro_pc_revenue_claims.sql"));
  assert.ok(deploy.indexOf("046_owner_pro_pc_revenue_claims.sql")<deploy.indexOf("047_coin_meter_total_lots_fifo_projection.sql"));
  assert.ok(deploy.indexOf("047_coin_meter_total_lots_fifo_projection.sql")<deploy.lastIndexOf('psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f "$OPS/postflight.sql"'));
  assert.match(deploy,/DATABASE_URL is empty|set DATABASE_URL/);
  assert.match(deploy,/chmod 600/);
  assert.match(deploy,/chmod 700/);
  assert.match(deploy,/ROOT=.*BASH_SOURCE\[0\].*\/\.\.\/\.\.\/\.\.\/\.\./);
  assert.match(deploy,/BACKUP_DIR="\$\{BACKUP_DIR:-/);
  assert.match(deploy,/DATABASE_URL="\$\{DATABASE_URL:-/);
  assert.doesNotMatch(deploy,/\\\$\{BASH_SOURCE|\\\$\{DATABASE_URL/);
});

test("postflight checks API privileges, no direct runtime table reads and DB047 cursor logic", () => {
  for (const token of [
    "owner_pc_assignments","owner_fee_policies","owner_pc_revenue_ledger",
    "owner_claim_requests","owner_audit_events",
    "androiddb_v0_owner_context(text)",
    "androiddb_v0_admin_owner_claim_action(text,uuid,text,text,text)",
    "has_function_privilege","has_table_privilege",
    "androiddb_v0_owner_revenue_after_coin_billing",
    "v_cursor:=v_cursor+",
    "OWNER_PRO_DB046_DB047_POSTFLIGHT_PASS"
  ]) assert.ok(postflight.includes(token), "postflight missing "+token);
});

test("isolated PostgreSQL smoke exercises the same deployment preflight and postflight", () => {
  assert.match(smoke,/deploy\/owner-pro-046-047\/preflight\.sql/);
  assert.match(smoke,/deploy\/owner-pro-046-047\/postflight\.sql/);
  assert.match(docs,/NOT APPLIED TO THE LIVE DATABASE/);
  assert.match(docs,/backup/i);
  assert.match(docs,/do not rerun blindly/i);
});


test("Termux upgrade is pinned to verified sources, targets only StarDesk DB and backs up before changes", () => {
  for (const token of [
    'SOURCE_REF="c35ad2864d86e552a1aa47587bd240c2d91cc9d4"',
    'DB_NAME="stardesk_custom_v0"',
    'API_PORT="8789"',
    'SERVICE_NAME="stardesk-custom-v0-api"',
    'EXPECTED_046_BLOB=',
    'EXPECTED_047_BLOB=',
    'pg_dump -h "$PREFIX/tmp"',
    'pg_restore --list "$DB_BACKUP"',
    'sha256sum "$DB_BACKUP"',
    'psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_046"',
    'psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_047"',
    'sv" restart "$SERVICE_NAME"',
    'androiddb_v0_admin_owner_claim_action',
    'API terpasang saat ini tidak memuat RPC baseline',
    'androiddb_v0_admin_dashboard',
    'androiddb_v0_agent_heartbeat',
    'androiddb_v0_admin_partner_profiles',
    'androiddb_v0_admin_partner_claims',
    'androiddb_v0_admin_pc_schedule',
    'androiddb_v0_admin_daily_rental_report',
    'androiddb_v0_agent_sync_stardesk_pairing'
  ]) assert.ok(termux.includes(token), "Termux deploy script missing "+token);
  assert.ok(termux.indexOf('pg_dump -h "$PREFIX/tmp"')<termux.indexOf('psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_046"'));
  assert.doesNotMatch(termux,/sv" restart postgres|pg_ctl|initdb|stardesk_custom_v0_old/);
});
