#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB 043 + Admin API 8789 repair.
# Source is pinned to an immutable commit and verified with Git blob SHA-1.
# No legacy Billing database/API, Worker secrets, Agent credentials or Coin balances are edited.

log(){ printf '[STAR-DESK-ADMIN-043] %s\n' "$*"; }
die(){ printf '[STAR-DESK-ADMIN-043] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="cacaeaaa60d3568e298be55b68d09bb4512e773d"
EXPECTED_SERVER_BLOB="d6bb1bf2ecb1a0caaccd7dc60063a48a0da4fe6c"
EXPECTED_RATE_BLOB="3b47c0b9cb5b6b79a0906d407e6df0332d58a9a1"
EXPECTED_MIGRATION_BLOB="1a0530f99e7df942f3f08180ba0c54113d5df5e9"

APP_DIR="$HOME/ani-games-stardesk-custom-v0"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
API_DIR="$APP_DIR/server"
API_FILE="$API_DIR/server.mjs"
RATE_FILE="$API_DIR/agent-event-rate-limit.mjs"
ENV_FILE="$API_DIR/.env"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
DB_BACKUP=""
DB_SHA=""
STAMP=""

for bin in psql pg_isready pg_dump pg_restore node curl tar sha1sum sha256sum sv grep sed date mkdir cp mv chmod mktemp rm find readlink seq awk wc tr; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia di Termux."
done

psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Tidak ada service yang dinyalakan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum aktif. Nyalakan PostgreSQL dengan cara biasa, lalu jalankan ulang."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] || die "Konfigurasi API StarDesk Custom tidak ditemukan."
[ -s "$API_FILE" ] || die "API server.mjs StarDesk Custom tidak ditemukan."
[ -s "$RATE_FILE" ] || die "Dependensi agent-event-rate-limit.mjs tidak ditemukan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die "PORT di .env harus didefinisikan tepat satu kali."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API lokal bukan port khusus StarDesk Custom 8789."
export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom API harus sudah berjalan."

# Verify service .env without printing the URL or credentials.
DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath, expectedDb, expectedUser] = process.argv.slice(2);
const lines = readFileSync(envPath, "utf8").split(/\r?\n/);
const entries = lines.filter(line => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(line));
if (entries.length !== 1) process.exit(2);
const raw = entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/, "").trim()
  .replace(/^(['"])(.*)\1$/, "$2");
try {
  const url = new URL(raw);
  const db = decodeURIComponent(url.pathname.replace(/^\/+/, ""));
  const user = decodeURIComponent(url.username);
  const host = url.hostname.toLowerCase();
  const localHost = ["127.0.0.1", "localhost", "::1"].includes(host);
  const localPort = !url.port || url.port === "5432";
  process.stdout.write(db === expectedDb && user === expectedUser && localHost && localPort ? "t" : "f");
} catch { process.stdout.write("f"); }
NODE
)" || die "DATABASE_URL service tidak dapat diverifikasi tanpa membocorkan kredensial."
[ "$DB_URL_OK" = "t" ] || die "DATABASE_URL bukan stardesk_v0_login ke database lokal stardesk_custom_v0."

# Identify and verify only the dedicated local StarDesk PostgreSQL cluster.
for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak terdeteksi."
psql_admin -d postgres -Atqc "SELECT 1" >/dev/null || die "Koneksi administrasi PostgreSQL gagal."
EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."

DB_EXISTS="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_EXISTS" = "1" ] || die "Database $DB_NAME tidak ditemukan."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Owner database bukan $DB_OWNER_ROLE."
OWNER_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")"
RUNTIME_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")"
LOGIN_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$API_DB_USER' AND rolcanlogin")"
[ "$OWNER_OK" = "1" ] && [ "$RUNTIME_OK" = "1" ] && [ "$LOGIN_OK" = "1" ] || die "Role Owner/runtime/login StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  "androiddb_v0_042_agent_stop_meter_continuity|$RUNTIME_ROLE|$API_DB_USER"|"androiddb_v0_043_admin_reporting_agent_fallback|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline harus DB 042 atau 043 dengan role StarDesk Custom; ditemukan: $META" ;;
esac

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs DB harus 1 Coin = Rp10; ditemukan $COIN_CONFIG."

# Required 041 Partner functions and Agent 042 Stop-meter RPCs must be present first.
REQUIRED_BASE_SQL="
androiddb_v0_admin_partner_create|text,text,text
androiddb_v0_admin_partner_account|text,text,text,text,text,uuid,text,uuid
androiddb_v0_admin_partner_update|text,uuid,text,bigint
androiddb_v0_admin_partner_profiles|text
androiddb_v0_admin_partner_registrations|text,text,integer
androiddb_v0_admin_partner_registration_review|text,uuid,text,text
androiddb_v0_admin_partner_claims|text,integer
androiddb_v0_admin_partner_claim_action|text,uuid,text,text,text
androiddb_v0_admin_partner_reporting_summary|text,timestamptz,timestamptz
androiddb_v0_admin_partner_reporting_rows|text,text,timestamptz,timestamptz,integer,integer
androiddb_v0_partner_register_client|text,text,text,text
androiddb_v0_partner_registrations|text,integer
androiddb_v0_partner_members|text,integer
androiddb_v0_partner_context|text
androiddb_v0_partner_claim_create|text,bigint,text,text
androiddb_v0_partner_history|text,integer
androiddb_v0_agent_pending_stop|text
androiddb_v0_agent_confirm_stop|text,uuid,uuid
androiddb_v0_agent_stardesk_session_event_v2|text,text,uuid,bigint,uuid
"
MISSING_BASE=""
while IFS='|' read -r name signature; do
  [ -n "$name" ] || continue
  SQL_SIG="api.$name($signature)"
  FOUND="$(psql_admin -d "$DB_NAME" -Atqc "SELECT CASE WHEN to_regprocedure('$SQL_SIG') IS NOT NULL AND has_function_privilege('$RUNTIME_ROLE',to_regprocedure('$SQL_SIG'),'EXECUTE') THEN 't' ELSE 'f' END")"
  [ "$FOUND" = "t" ] || MISSING_BASE="$MISSING_BASE $SQL_SIG"
done <<EOF
$REQUIRED_BASE_SQL
EOF
[ -z "$MISSING_BASE" ] || die "Fungsi/GRANT dasar DB 041/042 belum lengkap:$MISSING_BASE"

TMP_DIR="$(mktemp -d "$PREFIX/tmp/admin-report-043.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT

download_pinned(){
  local path="$1" expected="$2" dest="$3" actual
  curl -4 --fail --location --silent --show-error \
    "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/$path" -o "$dest"
  [ -s "$dest" ] || die "Download source kosong: $path"
  actual="$({ printf 'blob %s\0' "$(wc -c < "$dest" | tr -d '[:space:]')"; cat "$dest"; } | sha1sum | awk '{print $1}')"
  [ "$actual" = "$expected" ] || die "Hash source tidak cocok untuk $path (commit pin salah atau file berubah)."
}

log "Mengambil source immutable commit $SOURCE_REF dan memverifikasi blob..."
NEW_SERVER="$TMP_DIR/server.mjs"
NEW_RATE="$TMP_DIR/agent-event-rate-limit.mjs"
MIGRATION="$TMP_DIR/043_admin_reporting_agent_fallback.sql"
download_pinned "backend/android-db/server/server.mjs" "$EXPECTED_SERVER_BLOB" "$NEW_SERVER"
download_pinned "backend/android-db/server/agent-event-rate-limit.mjs" "$EXPECTED_RATE_BLOB" "$NEW_RATE"
download_pinned "backend/android-db/migrations/043_admin_reporting_agent_fallback.sql" "$EXPECTED_MIGRATION_BLOB" "$MIGRATION"

node --check "$NEW_SERVER" || die "server.mjs sumber tidak lolos node --check."
node --check "$NEW_RATE" || die "agent-event-rate-limit.mjs sumber tidak lolos node --check."
for rpc in \
  androiddb_v0_admin_reporting_summary androiddb_v0_admin_reporting_rows \
  androiddb_v0_admin_report_export_audit \
  androiddb_v0_admin_partner_create androiddb_v0_admin_partner_account \
  androiddb_v0_admin_partner_update androiddb_v0_admin_partner_profiles \
  androiddb_v0_admin_partner_registrations androiddb_v0_admin_partner_registration_review \
  androiddb_v0_admin_partner_claims androiddb_v0_admin_partner_claim_action \
  androiddb_v0_admin_partner_reporting_summary androiddb_v0_admin_partner_reporting_rows \
  androiddb_v0_partner_register_client androiddb_v0_partner_registrations \
  androiddb_v0_partner_members androiddb_v0_partner_context \
  androiddb_v0_partner_claim_create androiddb_v0_partner_history \
  androiddb_v0_admin_agent_revocation_list androiddb_v0_admin_agent_restore \
  androiddb_v0_agent_pending_stop androiddb_v0_agent_confirm_stop \
  androiddb_v0_agent_stardesk_session_event_v2; do
  grep -Fq "$rpc:" "$NEW_SERVER" || die "RPC $rpc tidak ada di source API yang dipin."
done

# Check that the API source functions and DB runtime grants match before migration/restart.
TMP_SQL="$TMP_DIR/check-runtime-functions.sql"
cat > "$TMP_SQL" <<'SQL'
SELECT name||'|'||signature
FROM (VALUES
 ('androiddb_v0_admin_reporting_summary','text,timestamptz,timestamptz'),
 ('androiddb_v0_admin_reporting_rows','text,text,timestamptz,timestamptz,integer,integer'),
 ('androiddb_v0_admin_report_export_audit','text,text,timestamptz,timestamptz,jsonb,jsonb,text,text'),
 ('androiddb_v0_admin_agent_revocation_list','text,integer'),
 ('androiddb_v0_admin_agent_restore','text,uuid,text')
) AS required(name,signature);
SQL

if [ "$META" = "androiddb_v0_042_agent_stop_meter_continuity|$RUNTIME_ROLE|$API_DB_USER" ]; then
  STAMP="$(date +%Y%m%d-%H%M%S)"
  BACKUP_DIR="$APP_DIR/backups/database"
  mkdir -p "$BACKUP_DIR"
  DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-admin-report-agent-043.$STAMP.dump"
  DB_SHA="$DB_BACKUP.sha256"
  log "Membuat backup PostgreSQL sebelum DB 043..."
  pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -f "$DB_BACKUP" "$DB_NAME"
  [ -s "$DB_BACKUP" ] || die "Backup DB kosong."
  pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak lolos pg_restore --list."
  sha256sum "$DB_BACKUP" > "$DB_SHA"
  chmod 600 "$DB_BACKUP" "$DB_SHA"
  log "Backup DB tervalidasi: $DB_BACKUP"

  log "Menerapkan migration 043..."
  psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION"
  NEW_META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton")"
  [ "$NEW_META" = "androiddb_v0_043_admin_reporting_agent_fallback" ] || die "Migration selesai tetapi schema marker bukan 043: $NEW_META"
else
  log "DB 043 sudah aktif; migration dilewati."
fi

# Verify every SQL function and effective runtime grant used by the new RPCs.
MISSING_NEW_SQL="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT required.signature
FROM (VALUES
 ('api.androiddb_v0_admin_reporting_summary(text,timestamptz,timestamptz)'),
 ('api.androiddb_v0_admin_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)'),
 ('api.androiddb_v0_admin_report_export_audit(text,text,timestamptz,timestamptz,jsonb,jsonb,text,text)'),
 ('api.androiddb_v0_admin_agent_revocation_list(text,integer)'),
 ('api.androiddb_v0_admin_agent_restore(text,uuid,text)')
) AS required(signature)
WHERE to_regprocedure(required.signature) IS NULL
   OR NOT has_function_privilege('$RUNTIME_ROLE',to_regprocedure(required.signature),'EXECUTE')
")" || die "Postflight SQL function/GRANT check gagal."
[ -z "$MISSING_NEW_SQL" ] || die "Migration 043 belum menyediakan fungsi/GRANT runtime:$MISSING_NEW_SQL"

# Back up only the two API files, then replace and restart only the StarDesk Custom API.
STAMP="${STAMP:-$(date +%Y%m%d-%H%M%S)}"
API_BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$API_BACKUP_DIR"
SERVER_BACKUP="$API_BACKUP_DIR/server.mjs.before-admin-report-agent-043.$STAMP"
RATE_BACKUP="$API_BACKUP_DIR/agent-event-rate-limit.mjs.before-admin-report-agent-043.$STAMP"
cp -p "$API_FILE" "$SERVER_BACKUP"
cp -p "$RATE_FILE" "$RATE_BACKUP"
[ -s "$SERVER_BACKUP" ] && [ -s "$RATE_BACKUP" ] || die "Backup API source gagal."
chmod 600 "$SERVER_BACKUP" "$RATE_BACKUP"

# Node determines the module format from the final extension. Keep .mjs last
# so Node 26 can syntax-check staging files before any live API replacement.
NEW_SERVER_STAGE="$API_DIR/server.admin043.tmp.mjs"
NEW_RATE_STAGE="$API_DIR/agent-event-rate-limit.admin043.tmp.mjs"
cp "$NEW_SERVER" "$NEW_SERVER_STAGE"
cp "$NEW_RATE" "$NEW_RATE_STAGE"
chmod 600 "$NEW_SERVER_STAGE" "$NEW_RATE_STAGE"
node --check "$NEW_SERVER_STAGE" && node --check "$NEW_RATE_STAGE" || die "File API staging tidak valid."

restore_api(){
  cp -p "$SERVER_BACKUP" "$API_FILE"
  cp -p "$RATE_BACKUP" "$RATE_FILE"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
}
rollback_and_stop(){
  restore_api
  die "$1 API sebelumnya dipulihkan. DB migration 043 tetap additive; backup DB ada di $DB_BACKUP jika perlu audit."
}

mv -f "$NEW_RATE_STAGE" "$RATE_FILE" || rollback_and_stop "Tidak bisa memasang rate limiter."
mv -f "$NEW_SERVER_STAGE" "$API_FILE" || rollback_and_stop "Tidak bisa memasang server.mjs."
node --check "$API_FILE" || rollback_and_stop "API baru gagal node --check."

log "Restart service StarDesk Custom saja pada port 8789..."
"$PREFIX/bin/sv" restart "$SERVICE_NAME" || rollback_and_stop "Restart service gagal."

HEALTH=""
for attempt in $(seq 1 20); do
  HEALTH="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 4 \
    "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
  if printf '%s' "$HEALTH" | grep -q '"api":"online"' &&
     printf '%s' "$HEALTH" | grep -q '"database":"online"'; then break; fi
  sleep 1
done
if ! printf '%s' "$HEALTH" | grep -q '"api":"online"' ||
   ! printf '%s' "$HEALTH" | grep -q '"database":"online"'; then
  rollback_and_stop "Health API/DB gagal pada port 8789."
fi

# Every Admin protected route must be known to the allowlist (401 AUTH_REQUIRED),
# never returned as 404 RPC_NOT_ALLOWED. Also verify Agent 042 Stop-meter routes.
PROTECTED_RPCS="
admin_context
androiddb_v0_admin_dashboard
androiddb_v0_admin_create_rental
androiddb_v0_admin_set_rental_status
androiddb_v0_admin_agent_update_pc_manual
androiddb_v0_admin_agent_set_enabled
androiddb_v0_admin_agent_list
androiddb_v0_admin_agent_pair_manual
androiddb_v0_admin_agent_enqueue_command
androiddb_v0_admin_agent_command_status
androiddb_v0_admin_agent_revoke
androiddb_v0_admin_agent_revocation_list
androiddb_v0_admin_agent_restore
androiddb_v0_admin_approve_topup
androiddb_v0_admin_reject_topup
androiddb_v0_admin_wallet
admin_devices
admin_recent_alerts
create_enrollment
admin_rename_device
admin_disconnect_device
admin_command_status
admin_selected_sessions
admin_command
admin_device_state
create_device_recovery_enrollment
admin_start_trial
report_summary_compact
report_monthly_rental_summary
report_detailed_usage_page
report_rental_period_breakdown
admin_activity
androiddb_v0_admin_reporting_summary
androiddb_v0_admin_partner_reporting_summary
androiddb_v0_admin_reporting_rows
androiddb_v0_admin_report_export_audit
androiddb_v0_admin_partner_create
androiddb_v0_admin_partner_profiles
androiddb_v0_admin_partner_registrations
androiddb_v0_admin_partner_claims
androiddb_v0_admin_partner_account
androiddb_v0_admin_partner_update
androiddb_v0_admin_partner_registration_review
androiddb_v0_admin_partner_claim_action
androiddb_v0_admin_partner_reporting_rows
androiddb_v0_partner_register_client
androiddb_v0_partner_registrations
androiddb_v0_partner_members
androiddb_v0_partner_context
androiddb_v0_partner_claim_create
androiddb_v0_partner_history
admin_get_billing_stop_pause_policy
admin_get_free_test_policy
admin_set_billing_stop_pause_policy
admin_set_free_test_policy
admin_change_password
dashboard_billing_users
dashboard_billing_user
wol_relay_status
wol_relay_create_enrollment
wol_relay_probe_request
wol_relay_command_status
wol_relay_probe_status
wol_relay_enqueue
androiddb_v0_agent_pending_stop
androiddb_v0_agent_confirm_stop
androiddb_v0_agent_stardesk_session_event_v2
"
for rpc in $PROTECTED_RPCS; do
  RESPONSE="$TMP_DIR/rpc-$rpc.json"
  CODE="$(curl --silent --show-error --connect-timeout 2 --max-time 5 \
    -o "$RESPONSE" -w '%{http_code}' \
    -X POST "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" \
    -H 'Content-Type: application/json' -d '{}' || true)"
  [ "$CODE" = "401" ] || rollback_and_stop "RPC $rpc gagal allowlist test (HTTP $CODE)."
  grep -q 'AUTH_REQUIRED' "$RESPONSE" || rollback_and_stop "RPC $rpc tidak mengembalikan AUTH_REQUIRED."
done

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' ||
  rollback_and_stop "Service StarDesk Custom tidak lagi berjalan."

API_HASH="$(sha256sum "$API_FILE" | awk '{print $1}')"
RPC_COUNT="$(printf '%s\n' "$PROTECTED_RPCS" | grep -c .)"
log "BERHASIL: DB 043 aktif; API 8789 sehat; $RPC_COUNT protected RPC lolos AUTH_REQUIRED (bukan RPC_NOT_ALLOWED)."
log "Schema: $(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton")."
log "API backup: $SERVER_BACKUP"
log "Rate-limit backup: $RATE_BACKUP"
log "API SHA256: $API_HASH"
log "DB backup: ${DB_BACKUP:-sudah ada dari proses sebelumnya; cek folder backups/database}"
log "Legacy Billing API/DB, port 8787/8788, PostgreSQL service, Worker/Relay secrets, saldo Coin dan lot tidak disentuh."
log "APK Admin 0.5.0 adalah build terpisah dan harus dipasang setelah artifact CI tersedia."
