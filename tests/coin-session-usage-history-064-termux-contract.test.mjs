import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const updater = read("backend/android-db/termux/upgrade-stardesk-db064-coin-usage-history.sh");
const migration = read("backend/android-db/migrations/064_remote_coin_session_usage_history.sql");

test("DB064 Termux updater is audit-first and pinned to the reviewed migration blob", () => {
  assert.match(updater, /MODE="\$\{1:---audit\}"/);
  assert.match(updater, /case "\$MODE" in --audit\|--apply/);
  assert.match(updater, /SOURCE_REF="5d06c0d59d6ed0f2eb8bd4707780db3b1109cdea"/);
  assert.match(updater, /MIGRATION_BLOB="34ef8cae3581018f5a3d7f9218def0a05399b70b"/);
  assert.match(updater, /APPLY-DB064-COIN-USAGE/);
  assert.match(updater, /pg_dump[\s\S]*--format=custom/);
  assert.match(updater, /pg_restore --list/);
  assert.match(updater, /sha256sum "\$DB_BACKUP"/);
  assert.match(updater, /CONNECTED/);
  assert.match(updater, /REQUESTED/);
  assert.match(updater, /PENDING_STOP/);
  assert.match(updater, /STAR_DESK_REMOTE_COIN_USAGE_HISTORY_064/);
  assert.match(updater, /termination_status='confirmed'/);
  assert.doesNotMatch(updater, /\bsv\s+restart\b/i);
  assert.doesNotMatch(updater, /\b(pg_ctl\s+restart|sv\s+restart)\b/i);
});

test("DB064 updater applies only the existing Remote history RPC and preserves billing/session data", () => {
  assert.match(updater, /064_remote_coin_session_usage_history\.sql/);
  assert.match(updater, /psql_admin -d "\$DB_NAME" -v ON_ERROR_STOP=1 -f "\$MIGRATION"/);
  assert.match(updater, /API 8789 tidak direstart/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION api\.androiddb_v0_remote_coin_history/);
  assert.match(migration, /STAR_DESK_REMOTE_COIN_USAGE_HISTORY_064/);
  assert.doesNotMatch(migration, /(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM)\s+androiddb_v0\.(?:coin_rental_sessions|coin_session_billing_events|coin_ledger|coin_lots)\b/i);
});
