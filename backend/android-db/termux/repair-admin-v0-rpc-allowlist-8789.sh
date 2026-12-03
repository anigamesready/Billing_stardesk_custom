#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# API-only repair for Admin v0 RPC_NOT_ALLOWED on isolated StarDesk port 8789.
# This script does not apply SQL migrations, modify the APK, or touch legacy Billing.
log(){ printf '[STAR-DESK-ADMIN-RPC-8789] %s\n' "$*"; }
die(){ printf '[STAR-DESK-ADMIN-RPC-8789] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "\${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
SOURCE_REF="\${ANI_STARDESK_SOURCE_REF:-}"
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "ANI_STARDESK_SOURCE_REF wajib SHA commit 40 karakter."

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
RATE_LIMIT_FILE="$API_DIR/agent-event-rate-limit.mjs"
ENV_FILE="$API_DIR/.env"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""

for bin in psql pg_isready node curl tar sha256sum sv grep sed date mkdir cp mv chmod mktemp rm find readlink seq awk; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done

psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Script tidak menyalakan PostgreSQL."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap. Script tidak me-restart PostgreSQL."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom tidak ditemukan."
[ -s "$ENV_FILE" ] || die "Konfigurasi API StarDesk Custom tidak ditemukan."
[ -s "$API_FILE" ] || die "API server.mjs StarDesk Custom tidak ditemukan."
[ -s "$RATE_LIMIT_FILE" ] || die "Dependensi API agent-event-rate-limit.mjs tidak ditemukan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die "PORT di .env harus didefinisikan tepat satu kali."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API yang ditemukan bukan port khusus StarDesk Custom 8789."
export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom API harus sedang berjalan."

# Fail closed if the service environment points outside its dedicated DB/login role.
DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath, expectedDb, expectedUser] = process.argv.slice(2);
const lines = readFileSync(envPath, "utf8").split(/\r?\n/);
const entries = lines.filter((line) => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(line));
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
} catch {
  process.stdout.write("f");
}
NODE
)" || die "DATABASE_URL di service tidak bisa diverifikasi tanpa menampilkan kredensial."
[ "$DB_URL_OK" = "t" ] || die "DATABASE_URL bukan stardesk_v0_login ke database lokal stardesk_custom_v0."

# Confirm the exact PostgreSQL cluster and dedicated database owner before touching API files.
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
  "androiddb_v0_040_remote_coin_session_safety|$RUNTIME_ROLE|$API_DB_USER"|"androiddb_v0_041_partner_admin_reporting_recovery|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline DB harus 040 atau 041 dengan role StarDesk Custom; ditemukan: $META" ;;
esac
COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs DB harus 1|10 sebelum repair; ditemukan $COIN_CONFIG."

ADMIN_UI_RPCS="
admin_activity
admin_change_password
admin_command
admin_command_status
admin_context
admin_device_state
admin_devices
admin_disconnect_device
admin_get_billing_stop_pause_policy
admin_get_free_test_policy
admin_recent_alerts
admin_rename_device
admin_selected_sessions
admin_set_billing_stop_pause_policy
admin_set_free_test_policy
admin_start_trial
androiddb_v0_admin_agent_command_status
androiddb_v0_admin_agent_enqueue_command
androiddb_v0_admin_agent_list
androiddb_v0_admin_agent_pair_manual
androiddb_v0_admin_agent_revoke
androiddb_v0_admin_agent_set_enabled
androiddb_v0_admin_agent_update_pc_manual
androiddb_v0_admin_approve_topup
androiddb_v0_admin_create_rental
androiddb_v0_admin_dashboard
androiddb_v0_admin_reject_topup
androiddb_v0_admin_set_rental_status
androiddb_v0_admin_wallet
create_device_recovery_enrollment
create_enrollment
create_reseller
dashboard_billing_user
dashboard_billing_users
report_detailed_usage_page
report_monthly_rental_summary
report_rental_period_breakdown
report_summary_compact
wol_relay_command_status
wol_relay_create_enrollment
wol_relay_enqueue
wol_relay_probe_request
wol_relay_probe_status
wol_relay_status
"
ADMIN_SQL_FUNCTIONS="
admin_activity
admin_change_password
admin_command
admin_command_status
admin_context
admin_device_state
admin_devices
admin_disconnect_device
admin_get_billing_stop_pause_policy
admin_get_free_test_policy
admin_recent_alerts
admin_rename_device
admin_selected_sessions
admin_set_billing_stop_pause_policy
admin_set_free_test_policy
admin_start_trial
androiddb_v0_admin_agent_command_status
androiddb_v0_admin_agent_enqueue_command
androiddb_v0_admin_agent_list
androiddb_v0_admin_agent_pair_manual
androiddb_v0_admin_agent_revoke
androiddb_v0_admin_agent_set_enabled
androiddb_v0_admin_agent_update_pc_manual
androiddb_v0_admin_approve_topup
androiddb_v0_admin_create_rental
androiddb_v0_admin_dashboard
androiddb_v0_admin_reject_topup
androiddb_v0_admin_set_rental_status
androiddb_v0_admin_wallet
androiddb_v0_coin_response_metadata
create_device_recovery_enrollment
create_enrollment
create_reseller
dashboard_billing_user
dashboard_billing_users
report_detailed_usage_page
report_monthly_rental_summary
report_rental_period_breakdown
report_summary_compact
wol_relay_command_status
wol_relay_create_enrollment
wol_relay_enqueue
wol_relay_probe_request
wol_relay_probe_status
wol_relay_status
"

# Verify every Admin SQL callee and effective runtime EXECUTE grant before replacing API files.
MISSING_SQL_FUNCTIONS="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT required.function_name
FROM (VALUES
  ('admin_activity'),
  ('admin_change_password'),
  ('admin_command'),
  ('admin_command_status'),
  ('admin_context'),
  ('admin_device_state'),
  ('admin_devices'),
  ('admin_disconnect_device'),
  ('admin_get_billing_stop_pause_policy'),
  ('admin_get_free_test_policy'),
  ('admin_recent_alerts'),
  ('admin_rename_device'),
  ('admin_selected_sessions'),
  ('admin_set_billing_stop_pause_policy'),
  ('admin_set_free_test_policy'),
  ('admin_start_trial'),
  ('androiddb_v0_admin_agent_command_status'),
  ('androiddb_v0_admin_agent_enqueue_command'),
  ('androiddb_v0_admin_agent_list'),
  ('androiddb_v0_admin_agent_pair_manual'),
  ('androiddb_v0_admin_agent_revoke'),
  ('androiddb_v0_admin_agent_set_enabled'),
  ('androiddb_v0_admin_agent_update_pc_manual'),
  ('androiddb_v0_admin_approve_topup'),
  ('androiddb_v0_admin_create_rental'),
  ('androiddb_v0_admin_dashboard'),
  ('androiddb_v0_admin_reject_topup'),
  ('androiddb_v0_admin_set_rental_status'),
  ('androiddb_v0_admin_wallet'),
  ('androiddb_v0_coin_response_metadata'),
  ('create_device_recovery_enrollment'),
  ('create_enrollment'),
  ('create_reseller'),
  ('dashboard_billing_user'),
  ('dashboard_billing_users'),
  ('report_detailed_usage_page'),
  ('report_monthly_rental_summary'),
  ('report_rental_period_breakdown'),
  ('report_summary_compact'),
  ('wol_relay_command_status'),
  ('wol_relay_create_enrollment'),
  ('wol_relay_enqueue'),
  ('wol_relay_probe_request'),
  ('wol_relay_probe_status'),
  ('wol_relay_status')
) AS required(function_name)
WHERE NOT EXISTS (
  SELECT 1
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='api'
    AND p.proname=required.function_name
    AND has_function_privilege('$RUNTIME_ROLE',p.oid,'EXECUTE')
)
" )" || die "Pemeriksaan SQL/GRANT Admin gagal dijalankan."
[ -z "$MISSING_SQL_FUNCTIONS" ] || die "Fungsi SQL Admin tidak tersedia atau GRANT runtime kurang: $MISSING_SQL_FUNCTIONS"

TMP_DIR="$(mktemp -d "$PREFIX/tmp/admin-rpc-8789.XXXXXX")"
cleanup(){ [ -z "\${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT

ARCHIVE="$TMP_DIR/source.tar.gz"
log "Mengambil source immutable commit $SOURCE_REF..."
curl --fail --location --silent --show-error \
  "https://codeload.github.com/anigamesready/Billing_stardesk_custom/tar.gz/$SOURCE_REF" -o "$ARCHIVE"
tar -tzf "$ARCHIVE" >/dev/null
tar -xzf "$ARCHIVE" -C "$TMP_DIR"
SOURCE_ROOT="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -print -quit)"
[ -n "$SOURCE_ROOT" ] || die "Arsip source kosong."

SOURCE_API="$SOURCE_ROOT/backend/android-db/server/server.mjs"
SOURCE_RATE_LIMIT="$SOURCE_ROOT/backend/android-db/server/agent-event-rate-limit.mjs"
[ -s "$SOURCE_API" ] || die "API server.mjs tidak ditemukan pada commit yang dipin."
[ -s "$SOURCE_RATE_LIMIT" ] || die "Dependensi API rate limiter tidak ditemukan."
grep -q 'from "./agent-event-rate-limit.mjs"' "$SOURCE_API" || die "Import rate limiter API tidak sesuai."
node --check "$SOURCE_API" || die "server.mjs sumber tidak lolos node --check."
node --check "$SOURCE_RATE_LIMIT" || die "rate limiter sumber tidak lolos node --check."

for rpc in $ADMIN_UI_RPCS; do
  grep -Fq "$rpc: { auth: \"admin\"" "$SOURCE_API" ||
    die "RPC Admin UI $rpc belum ada atau tidak memakai autentikasi Admin."
done
for function_name in $ADMIN_SQL_FUNCTIONS; do
  grep -Fq "api.$function_name(" "$SOURCE_API" ||
    die "Handler API Admin tidak memanggil fungsi SQL api.$function_name."
done

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$BACKUP_DIR"
API_BACKUP="$BACKUP_DIR/server.mjs.before-admin-rpc-8789.$STAMP"
RATE_LIMIT_BACKUP="$BACKUP_DIR/agent-event-rate-limit.mjs.before-admin-rpc-8789.$STAMP"
cp -p "$API_FILE" "$API_BACKUP"
cp -p "$RATE_LIMIT_FILE" "$RATE_LIMIT_BACKUP"
[ -s "$API_BACKUP" ] && [ -s "$RATE_LIMIT_BACKUP" ] || die "Backup source API gagal."
chmod 600 "$API_BACKUP" "$RATE_LIMIT_BACKUP"

NEW_API="$TMP_DIR/server.mjs"
NEW_RATE_LIMIT="$TMP_DIR/agent-event-rate-limit.mjs"
cp "$SOURCE_API" "$NEW_API"
cp "$SOURCE_RATE_LIMIT" "$NEW_RATE_LIMIT"
chmod 600 "$NEW_API" "$NEW_RATE_LIMIT"
node --check "$NEW_API" && node --check "$NEW_RATE_LIMIT" || die "Source API hasil staging tidak valid."

restore_api_files(){
  cp -p "$API_BACKUP" "$API_FILE"
  cp -p "$RATE_LIMIT_BACKUP" "$RATE_LIMIT_FILE"
}
rollback_and_stop(){
  restore_api_files
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "$1 File API lama dipulihkan; database tidak diubah."
}

mv -f "$NEW_RATE_LIMIT" "$RATE_LIMIT_FILE" || rollback_and_stop "Tidak bisa memasang rate limiter baru."
mv -f "$NEW_API" "$API_FILE" || rollback_and_stop "Tidak bisa memasang server API baru."
node --check "$API_FILE" || rollback_and_stop "API baru tidak valid."
log "Restart layanan StarDesk Custom saja pada port 8789..."
"$PREFIX/bin/sv" restart "$SERVICE_NAME" || rollback_and_stop "Restart service gagal."

HEALTH=""
for attempt in $(seq 1 20); do
  HEALTH="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 4 \
    "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
  if printf '%s' "$HEALTH" | grep -q '"api":"online"' &&
     printf '%s' "$HEALTH" | grep -q '"database":"online"'; then
    break
  fi
  sleep 1
done
if ! printf '%s' "$HEALTH" | grep -q '"api":"online"' ||
   ! printf '%s' "$HEALTH" | grep -q '"database":"online"'; then
  rollback_and_stop "Health API/DB gagal pada port 8789."
fi

# An allowlisted protected RPC must return 401 AUTH_REQUIRED, never 404 RPC_NOT_ALLOWED.
for rpc in $ADMIN_UI_RPCS; do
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
log "BERHASIL: 44 route UI Admin, 45 fungsi SQL, dan GRANT runtime lolos pemeriksaan."
log "API StarDesk 8789 diperbarui; service $SERVICE_NAME sehat. Tidak ada SQL migration atau perubahan APK."
log "Backup API: $API_BACKUP"
log "Backup rate limiter: $RATE_LIMIT_BACKUP"
log "API SHA256: $API_HASH"
log "Legacy Billing, port 8787/8788, PostgreSQL, relay Worker, dan data Coin/rental tidak disentuh."
