#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# Additive StarDesk Custom DB-only recovery: migration 032.
# Does not reinstall Agent/APK or restart PostgreSQL, legacy Ani Games API, relay, or Cloudflare.
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
SERVER_DIR="$APP_DIR/server"
ENV_FILE="$SERVER_DIR/.env"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
SOURCE_REF="${ANI_STARDESK_SOURCE_REF:-}"
[ -n "$SOURCE_REF" ] || SOURCE_REF="c2e8637f6444658f22038fa4553fff1aa9113475"

log(){ printf '[STAR-DESK-HOST-STATE-032] %s\n' "$*"; }
die(){ printf '[STAR-DESK-HOST-STATE-032] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl tar readlink date sv grep chmod find seq sleep mkdir rm; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "ANI_STARDESK_SOURCE_REF wajib SHA 40 karakter."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap."
[ -s "$SERVER_DIR/server.mjs" ] && [ -s "$ENV_FILE" ] || die "API StarDesk Custom existing tidak ditemukan."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom tidak ditemukan."
grep -q '^PORT=8789$' "$ENV_FILE" || die "API target bukan port 8789."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom harus sedang run."
for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik $DB_OWNER_ROLE."
ROLE_CHECK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname IN ('$DB_OWNER_ROLE','$RUNTIME_ROLE','$API_DB_USER')")"
[ "$ROLE_CHECK" = "3" ] || die "Role StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  "androiddb_v0_031_stardesk_coin_sessions|$RUNTIME_ROLE|$API_DB_USER") ;;
  "androiddb_v0_032_stardesk_host_state_recovery|$RUNTIME_ROLE|$API_DB_USER")
    die "Migration 032 sudah tercatat. Tidak dijalankan ulang." ;;
  *) die "Metadata DB bukan baseline 031 yang diharapkan: $META" ;;
esac

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-host-state-032.XXXXXX")"
cleanup(){ [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
ARCHIVE="$TMP_DIR/source.tar.gz"
log "Mengambil migration source immutable $SOURCE_REF..."
curl --fail --location --silent --show-error \
  "https://codeload.github.com/anigamesready/Billing_stardesk_custom/tar.gz/$SOURCE_REF" \
  -o "$ARCHIVE"
tar -tzf "$ARCHIVE" >/dev/null
tar -xzf "$ARCHIVE" -C "$TMP_DIR"
SOURCE_ROOT="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -print -quit)"
MIGRATION="$SOURCE_ROOT/backend/android-db/migrations/032_stardesk_host_state_recovery.sql"
[ -s "$MIGRATION" ] || die "Migration 032 tidak ditemukan pada source yang dipin."
grep -q "stardesk_session_state" "$MIGRATION" || die "Migration 032 tidak memuat host state."
grep -q "androiddb_v0_remote_dashboard" "$MIGRATION" || die "Remote dashboard migration tidak ditemukan."
grep -q "androiddb_v0_agent_stardesk_session_event" "$MIGRATION" || die "Agent event migration tidak ditemukan."

PRECHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regclass('androiddb_v0.agent_devices') IS NOT NULL
  AND to_regclass('androiddb_v0.coin_rental_sessions') IS NOT NULL
  AND to_regclass('androiddb_v0.stardesk_pairings') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_request_session(text,uuid,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_session_status(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)') IS NOT NULL")"
[ "$PRECHECK" = "t" ] || die "Objek schema 031 belum lengkap. Database tidak diubah."

BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-host-state-032.$STAMP.dump"
log "Membuat backup database sebelum migration 032..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong/gagal."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak lolos pemeriksaan arsip."
chmod 600 "$DB_BACKUP"

log "Menerapkan migration additive 032 pada database $DB_NAME..."
{ printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } |
  psql_admin -d "$DB_NAME" >/dev/null

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  (SELECT data_type='text' FROM information_schema.columns
   WHERE table_schema='androiddb_v0' AND table_name='agent_devices' AND column_name='stardesk_session_state')
  AND (to_regprocedure('api.androiddb_v0_remote_request_session(text,uuid,text)') IS NOT NULL)
  AND (to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL)
  AND (to_regprocedure('api.androiddb_v0_remote_session_status(text)') IS NOT NULL)
  AND (to_regprocedure('api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)') IS NOT NULL)
  AND (to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)') IS NOT NULL)")"
[ "$POSTCHECK" = "t" ] || die "Post-check schema 032 gagal. Jangan jalankan ulang; backup: $DB_BACKUP"

curl --fail --silent --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" >"$TMP_DIR/health.json" ||
  die "API health gagal setelah migration. DB backup: $DB_BACKUP"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' ||
  die "Service StarDesk Custom tidak run setelah migration."

rpc_route_check(){
  local rpc="$1" body="$TMP_DIR/rpc-$rpc.json" status
  status="$(curl --silent --connect-timeout 2 --max-time 6 -o "$body" -w '%{http_code}' \
    -X POST -H 'content-type: application/json' --data '{}' \
    "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" 2>/dev/null || true)"
  [ "$status" = "401" ] && grep -q 'AUTH_REQUIRED' "$body"
}
for rpc in androiddb_v0_remote_request_session androiddb_v0_remote_session_status androiddb_v0_remote_dashboard androiddb_v0_agent_stardesk_session_event androiddb_v0_agent_stardesk_session_tick; do
  rpc_route_check "$rpc" || die "RPC preflight $rpc gagal. DB backup: $DB_BACKUP"
done

psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_032_stardesk_host_state_recovery',source_ref=:'source_ref'
WHERE singleton AND runtime_role='$RUNTIME_ROLE' AND api_login_role='$API_DB_USER';
SQL
chmod 600 "$ENV_FILE"
log "BERHASIL: migration 032, host-state columns, DB functions, local API health, and protected RPC preflight passed."
log "Backup database: $DB_BACKUP"
log "Tidak ada migration ulang 031, restart PostgreSQL, restart API, atau perubahan sistem legacy."
