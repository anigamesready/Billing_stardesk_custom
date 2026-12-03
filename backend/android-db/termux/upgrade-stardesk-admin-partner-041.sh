#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB 041 Partner recovery. This touches only stardesk_custom_v0
# and the dedicated StarDesk Custom API service on port 8789.
log(){ printf '[STAR-DESK-PARTNER-041] %s\n' "$*"; }
die(){ printf '[STAR-DESK-PARTNER-041] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
SOURCE_REF="${ANI_STARDESK_SOURCE_REF:-}"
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

for bin in psql pg_dump pg_restore pg_isready node curl tar sha256sum sv grep sed date mkdir cp rm mv chmod mktemp find awk readlink seq; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done

psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Script tidak menyalakan PostgreSQL."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap. Script tidak me-restart PostgreSQL."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom tidak ditemukan."
[ -s "$ENV_FILE" ] || die "Konfigurasi API StarDesk Custom tidak ditemukan."
[ -s "$API_FILE" ] || die "API server.mjs StarDesk Custom tidak ditemukan."
grep -q "^PORT=$API_PORT$" "$ENV_FILE" || die "API yang ditemukan bukan port khusus StarDesk Custom 8789."
export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom API harus sedang berjalan."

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
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Owner database bukan $DB_OWNER_ROLE; updater berhenti tanpa mengubah apa pun."

OWNER_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")"
RUNTIME_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE'")"
LOGIN_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$API_DB_USER' AND rolcanlogin")"
[ "$OWNER_OK" = "1" ] && [ "$RUNTIME_OK" = "1" ] && [ "$LOGIN_OK" = "1" ] || die "Role Owner/runtime/login StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  "androiddb_v0_040_remote_coin_session_safety|$RUNTIME_ROLE|$API_DB_USER"|"androiddb_v0_041_partner_admin_reporting_recovery|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline DB harus 040 atau 041 dengan role StarDesk Custom; ditemukan: $META" ;;
esac
COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs DB harus 1|10 sebelum upgrade; ditemukan $COIN_CONFIG."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-partner-041.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT

ARCHIVE="$TMP_DIR/source.tar.gz"
log "Mengambil source immutable commit $SOURCE_REF..."
curl --fail --location --silent --show-error \
  "https://codeload.github.com/anigamesready/Billing_stardesk_custom/tar.gz/$SOURCE_REF" -o "$ARCHIVE"
tar -tzf "$ARCHIVE" >/dev/null
tar -xzf "$ARCHIVE" -C "$TMP_DIR"
SOURCE_ROOT="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -print -quit)"
[ -n "$SOURCE_ROOT" ] || die "Arsip source kosong."

SOURCE_MIGRATION="$SOURCE_ROOT/backend/android-db/migrations/041_partner_admin_reporting_recovery.sql"
SOURCE_API="$SOURCE_ROOT/backend/android-db/server/server.mjs"
SOURCE_RATE_LIMIT="$SOURCE_ROOT/backend/android-db/server/agent-event-rate-limit.mjs"
[ -s "$SOURCE_MIGRATION" ] || die "Migration 041 Partner tidak ditemukan pada commit yang dipin."
[ -s "$SOURCE_API" ] || die "API server.mjs tidak ditemukan pada commit yang dipin."
[ -s "$SOURCE_RATE_LIMIT" ] || die "Dependensi API agent-event-rate-limit.mjs tidak ditemukan."
grep -q "androiddb_v0_040_remote_coin_session_safety" "$SOURCE_MIGRATION" || die "Preflight migration 041 tidak cocok dengan baseline DB 040."
grep -q "androiddb_v0_041_partner_admin_reporting_recovery" "$SOURCE_MIGRATION" || die "Marker schema 041 tidak ditemukan."
grep -q 'from "./agent-event-rate-limit.mjs"' "$SOURCE_API" || die "Import rate limiter API tidak cocok dengan dependensi yang dipin."
node --check "$SOURCE_API" || die "server.mjs sumber tidak lolos node --check."
node --check "$SOURCE_RATE_LIMIT" || die "agent-event-rate-limit.mjs sumber tidak lolos node --check."

PARTNER_RPCS="
androiddb_v0_admin_partner_create
androiddb_v0_admin_partner_account
androiddb_v0_admin_partner_update
androiddb_v0_partner_register_client
androiddb_v0_partner_registrations
androiddb_v0_partner_members
androiddb_v0_partner_context
androiddb_v0_partner_claim_create
androiddb_v0_partner_history
androiddb_v0_admin_partner_profiles
androiddb_v0_admin_partner_registrations
androiddb_v0_admin_partner_registration_review
androiddb_v0_admin_partner_claims
androiddb_v0_admin_partner_claim_action
androiddb_v0_admin_partner_reporting_summary
androiddb_v0_admin_partner_reporting_rows
"
for rpc in $PARTNER_RPCS; do
  grep -Fq "$rpc:" "$SOURCE_API" || die "RPC $rpc belum ada di allowlist source API."
  grep -Fq "CREATE OR REPLACE FUNCTION api.$rpc(" "$SOURCE_MIGRATION" || die "Fungsi SQL $rpc tidak ada pada migration 041."
done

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

for rpc in $ADMIN_UI_RPCS; do
  grep -Eq "^[[:space:]]*$rpc:[[:space:]]*\\{[[:space:]]*auth: \"admin\"" "$SOURCE_API" ||
    die "RPC Admin UI $rpc belum ada atau tidak memakai autentikasi Admin."
done
for function_name in $ADMIN_SQL_FUNCTIONS; do
  grep -Fq "api.$function_name(" "$SOURCE_API" ||
    die "Handler API Admin tidak memanggil fungsi SQL api.$function_name."
done

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-partner-041.$STAMP.dump"
API_BACKUP="$BACKUP_DIR/server.mjs.before-partner-041.$STAMP"
RATE_LIMIT_BACKUP="$BACKUP_DIR/agent-event-rate-limit.mjs.before-partner-041.$STAMP"
RATE_LIMIT_EXISTED=0
log "Membuat backup DB sebelum perubahan: $DB_BACKUP"
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB gagal/kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak lolos pemeriksaan."
chmod 600 "$DB_BACKUP"
cp -p "$API_FILE" "$API_BACKUP"
[ -s "$API_BACKUP" ] || die "Backup API gagal."
chmod 600 "$API_BACKUP"
if [ -s "$RATE_LIMIT_FILE" ]; then
  cp -p "$RATE_LIMIT_FILE" "$RATE_LIMIT_BACKUP"
  chmod 600 "$RATE_LIMIT_BACKUP"
  RATE_LIMIT_EXISTED=1
fi

if [ "$META" = "androiddb_v0_040_remote_coin_session_safety|$RUNTIME_ROLE|$API_DB_USER" ]; then
  log "Menerapkan migration Partner 041 secara additive pada $DB_NAME."
  {
    printf "SET lock_timeout='10s';\n"
    printf "SET statement_timeout='20min';\n"
    printf "SET ROLE %s;\n" "$DB_OWNER_ROLE"
    cat "$SOURCE_MIGRATION"
  } | psql_admin -d "$DB_NAME"
else
  log "Schema 041 sudah tercatat. Migration dilewati; fungsi dan privilege tetap diperiksa."
fi

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  (SELECT schema_version='androiddb_v0_041_partner_admin_reporting_recovery'
     AND runtime_role='$RUNTIME_ROLE' AND api_login_role='$API_DB_USER'
   FROM private.stardesk_custom_install_meta WHERE singleton)
  AND (SELECT coin_scale=1 AND coin_price_rupiah=10
       FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)
  AND (SELECT count(*)=6
       FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
       WHERE n.nspname='androiddb_v0'
         AND c.relname IN ('partner_profiles','partner_registration_requests',
           'partner_member_attributions','partner_commission_ledger',
           'partner_claim_requests','partner_audit_events')
         AND c.relrowsecurity)
  AND (SELECT bool_and(to_regprocedure(signature) IS NOT NULL) FROM (VALUES
    ('api.androiddb_v0_admin_partner_create(text,text,text)'),
    ('api.androiddb_v0_admin_partner_account(text,text,text,text,text,uuid,text,uuid)'),
    ('api.androiddb_v0_admin_partner_update(text,uuid,text,bigint)'),
    ('api.androiddb_v0_partner_register_client(text,text,text,text)'),
    ('api.androiddb_v0_partner_registrations(text,integer)'),
    ('api.androiddb_v0_partner_members(text,integer)'),
    ('api.androiddb_v0_partner_context(text)'),
    ('api.androiddb_v0_partner_claim_create(text,bigint,text,text)'),
    ('api.androiddb_v0_partner_history(text,integer)'),
    ('api.androiddb_v0_admin_partner_profiles(text)'),
    ('api.androiddb_v0_admin_partner_registrations(text,text,integer)'),
    ('api.androiddb_v0_admin_partner_registration_review(text,uuid,text,text)'),
    ('api.androiddb_v0_admin_partner_claims(text,integer)'),
    ('api.androiddb_v0_admin_partner_claim_action(text,uuid,text,text,text)'),
    ('api.androiddb_v0_admin_partner_reporting_summary(text,timestamptz,timestamptz)'),
    ('api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)')
  ) AS required(signature))
  AND (SELECT bool_and(has_function_privilege('$RUNTIME_ROLE',signature,'EXECUTE'))
       FROM (VALUES
    ('api.androiddb_v0_admin_partner_create(text,text,text)'),
    ('api.androiddb_v0_admin_partner_account(text,text,text,text,text,uuid,text,uuid)'),
    ('api.androiddb_v0_admin_partner_update(text,uuid,text,bigint)'),
    ('api.androiddb_v0_partner_register_client(text,text,text,text)'),
    ('api.androiddb_v0_partner_registrations(text,integer)'),
    ('api.androiddb_v0_partner_members(text,integer)'),
    ('api.androiddb_v0_partner_context(text)'),
    ('api.androiddb_v0_partner_claim_create(text,bigint,text,text)'),
    ('api.androiddb_v0_partner_history(text,integer)'),
    ('api.androiddb_v0_admin_partner_profiles(text)'),
    ('api.androiddb_v0_admin_partner_registrations(text,text,integer)'),
    ('api.androiddb_v0_admin_partner_registration_review(text,uuid,text,text)'),
    ('api.androiddb_v0_admin_partner_claims(text,integer)'),
    ('api.androiddb_v0_admin_partner_claim_action(text,uuid,text,text,text)'),
    ('api.androiddb_v0_admin_partner_reporting_summary(text,timestamptz,timestamptz)'),
    ('api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)')
  ) AS required(signature))
  AND (SELECT bool_and(EXISTS (
        SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
        WHERE n.nspname='api' AND p.proname=required.function_name
          AND has_function_privilege('$RUNTIME_ROLE',p.oid,'EXECUTE')
      ))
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
      ) AS required(function_name))
  AND NOT has_table_privilege('$RUNTIME_ROLE','androiddb_v0.partner_registration_requests','SELECT')
  AND NOT has_table_privilege('$API_DB_USER','androiddb_v0.partner_commission_ledger','SELECT')
")"
[ "$POSTCHECK" = "t" ] || die "Post-check schema/tabel/RPC/privilege Partner 041 gagal. Backup DB: $DB_BACKUP"

NEW_API="$TMP_DIR/server.mjs"
NEW_RATE_LIMIT="$TMP_DIR/agent-event-rate-limit.mjs"
cp "$SOURCE_API" "$NEW_API"
cp "$SOURCE_RATE_LIMIT" "$NEW_RATE_LIMIT"
node --check "$NEW_API" || die "API hasil update tidak valid."
node --check "$NEW_RATE_LIMIT" || die "Dependensi rate limiter hasil update tidak valid."
chmod 600 "$NEW_API" "$NEW_RATE_LIMIT"

mv -f "$NEW_RATE_LIMIT" "$RATE_LIMIT_FILE"
mv -f "$NEW_API" "$API_FILE"
restore_api_files(){
  cp -p "$API_BACKUP" "$API_FILE"
  if [ "$RATE_LIMIT_EXISTED" = "1" ]; then
    cp -p "$RATE_LIMIT_BACKUP" "$RATE_LIMIT_FILE"
  else
    rm -f "$RATE_LIMIT_FILE"
  fi
}

node --check "$API_FILE" || {
  restore_api_files
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "API baru tidak valid; file API lama dipulihkan. Schema 041 tetap additive."
}

log "Restart API StarDesk Custom saja pada port 8789..."
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME"; then
  restore_api_files
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Restart API gagal; file API lama dipulihkan. Schema 041 tetap additive."
fi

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
  restore_api_files
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Health API/DB gagal; file API lama dipulihkan. Schema 041 tetap additive."
fi

# Exercise every Partner route without credentials. A protected, allowlisted RPC
# must return AUTH_REQUIRED (401), never RPC_NOT_ALLOWED (404).
for rpc in $PARTNER_RPCS $ADMIN_UI_RPCS; do
  RESPONSE="$TMP_DIR/rpc-$rpc.json"
  CODE="$(curl --silent --show-error --connect-timeout 2 --max-time 5 \
    -o "$RESPONSE" -w '%{http_code}' \
    -X POST "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" \
    -H 'Content-Type: application/json' -d '{}')"
  [ "$CODE" = "401" ] || {
    restore_api_files
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    die "RPC $rpc gagal allowlist test (HTTP $CODE); API lama dipulihkan. Schema 041 tetap additive."
  }
  grep -q 'AUTH_REQUIRED' "$RESPONSE" || {
    restore_api_files
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    die "RPC $rpc tidak mengembalikan AUTH_REQUIRED; API lama dipulihkan. Schema 041 tetap additive."
  }
done

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom tidak lagi berjalan."
API_HASH="$(sha256sum "$API_FILE" | awk '{print $1}')"
log "BERHASIL: 16 Partner RPC + 44 Admin UI RPC, 45 fungsi SQL Admin, dan grant runtime terverifikasi."
log "Kursus Coin tetap 1 Coin = Rp10; akses tabel Partner langsung tetap tertutup untuk role runtime/login."
log "Hanya database $DB_NAME dan service $SERVICE_NAME port $API_PORT yang disentuh."
log "Billing Legacy, API 8787, PostgreSQL service, Cloudflare tunnel, dan data rental/Coin yang sudah ada tidak dihapus atau dikonversi."
log "Backup DB: $DB_BACKUP"
log "Backup API: $API_BACKUP"
if [ "$RATE_LIMIT_EXISTED" = "1" ]; then log "Backup API dependency: $RATE_LIMIT_BACKUP"; else log "API dependency backup: file belum ada sebelumnya"; fi
log "API SHA256: $API_HASH"
