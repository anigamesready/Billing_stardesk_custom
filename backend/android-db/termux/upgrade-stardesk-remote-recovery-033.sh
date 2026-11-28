#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom 033: cancel abandoned REQUESTED sessions and deploy the matching API route.
# Scope: stardesk_custom_v0 + stardesk-custom-v0-api only. Never touches the legacy billing DB.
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
SOURCE_REF="${ANI_STARDESK_SOURCE_REF:-d4e9b53fd3f33919119fb715b57ecd37d7fe563e}"

log(){ printf '[STAR-DESK-REMOTE-RECOVERY-033] %s\n' "$*"; }
die(){ printf '[STAR-DESK-REMOTE-RECOVERY-033] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl tar readlink date sv grep chmod find seq sleep mkdir rm cp; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "SOURCE_REF bukan SHA 40 karakter."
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
  "androiddb_v0_032_stardesk_host_state_recovery|$RUNTIME_ROLE|$API_DB_USER") APPLY_MIGRATION=1 ;;
  "androiddb_v0_033_remote_requested_session_cancel|$RUNTIME_ROLE|$API_DB_USER") APPLY_MIGRATION=0 ;;
  *) die "DB harus berada pada migration 032 atau 033: $META" ;;
esac

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-remote-recovery-033.XXXXXX")"
cleanup(){ [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
ARCHIVE="$TMP_DIR/source.tar.gz"
log "Mengambil source immutable $SOURCE_REF..."
curl --fail --location --silent --show-error \
  "https://codeload.github.com/anigamesready/Billing_stardesk_custom/tar.gz/$SOURCE_REF" \
  -o "$ARCHIVE"
tar -tzf "$ARCHIVE" >/dev/null
tar -xzf "$ARCHIVE" -C "$TMP_DIR"
SOURCE_ROOT="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -print -quit)"
MIGRATION="$SOURCE_ROOT/backend/android-db/migrations/033_remote_requested_session_cancel.sql"
API_SOURCE="$SOURCE_ROOT/backend/android-db/server/server.mjs"
[ -s "$MIGRATION" ] && [ -s "$API_SOURCE" ] || die "Source migration/API 033 tidak lengkap."
grep -q "androiddb_v0_remote_cancel_requested_session" "$MIGRATION" || die "RPC cancel tidak ada dalam migration."
grep -q "androiddb_v0_remote_cancel_requested_session" "$API_SOURCE" || die "RPC cancel tidak terdaftar di API source."
node --check "$API_SOURCE" || die "Syntax server.mjs baru tidak valid."

PRECHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regclass('androiddb_v0.agent_devices') IS NOT NULL
  AND to_regclass('androiddb_v0.coin_rental_sessions') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_session_status(text)') IS NOT NULL")"
[ "$PRECHECK" = "t" ] || die "Objek migration 032 belum lengkap. Database tidak diubah."

BACKUP_DIR="$APP_DIR/backups"
DB_BACKUP=""
if [ "$APPLY_MIGRATION" = "1" ]; then
  mkdir -p "$BACKUP_DIR/database"
  STAMP="$(date +%Y%m%d-%H%M%S)"
  DB_BACKUP="$BACKUP_DIR/database/stardesk_custom_v0.before-remote-recovery-033.$STAMP.dump"
  log "Membuat backup database sebelum migration 033..."
  pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
    --format=custom --no-owner --no-acl --file="$DB_BACKUP"
  [ -s "$DB_BACKUP" ] || die "Backup DB kosong/gagal."
  pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak lolos pemeriksaan arsip."
  chmod 600 "$DB_BACKUP"
fi

API_BACKUP="$BACKUP_DIR/server.mjs.before-remote-recovery-033.$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP_DIR"
cp -p "$SERVER_DIR/server.mjs" "$API_BACKUP"
[ -s "$API_BACKUP" ] || die "Backup API lama gagal."
chmod 600 "$API_BACKUP"

if [ "$APPLY_MIGRATION" = "1" ]; then
  log "Menerapkan migration additive 033 pada $DB_NAME..."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } |
    psql_admin -d "$DB_NAME" >/dev/null
  FUNC_CHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_remote_cancel_requested_session(text,uuid)') IS NOT NULL")"
  [ "$FUNC_CHECK" = "t" ] || die "Function cancel DB tidak ditemukan setelah migration. Backup: $DB_BACKUP"
else
  log "Migration 033 sudah tercatat; hanya memulihkan/deploy API source."
fi

log "Memasang API source 033..."
cp "$API_SOURCE" "$SERVER_DIR/server.mjs"
node --check "$SERVER_DIR/server.mjs" || {
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  die "API baru tidak lolos syntax; API lama dikembalikan."
}
chmod 600 "$SERVER_DIR/server.mjs" "$ENV_FILE"
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Restart API gagal; source lama dikembalikan. DB tidak dihapus. Backup API: $API_BACKUP"
fi

HEALTH_OK=0
for attempt in $(seq 1 12); do
  if curl --fail --silent --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" >"$TMP_DIR/health.json"; then
    HEALTH_OK=1; break
  fi
  sleep 1
done
if [ "$HEALTH_OK" != "1" ]; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Health API baru gagal; source lama dikembalikan. Backup DB: ${DB_BACKUP:-tidak diperlukan}"
fi

rpc_route_check(){
  local rpc="$1" body="$TMP_DIR/rpc-$rpc.json" status
  status="$(curl --silent --connect-timeout 2 --max-time 6 -o "$body" -w '%{http_code}' \
    -X POST -H 'content-type: application/json' --data '{}' \
    "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" 2>/dev/null || true)"
  [ "$status" = "401" ] && grep -q 'AUTH_REQUIRED' "$body"
}
if ! rpc_route_check androiddb_v0_remote_cancel_requested_session; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "RPC cancel preflight gagal; source API lama dikembalikan. DB migration tetap additive. Backup DB: ${DB_BACKUP:-sudah 033}"
fi

if [ "$APPLY_MIGRATION" = "1" ]; then
  psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_033_remote_requested_session_cancel',source_ref=:'source_ref'
WHERE singleton AND runtime_role='$RUNTIME_ROLE' AND api_login_role='$API_DB_USER';
SQL
fi
log "BERHASIL: cancellation RPC, API health, and protected unauthenticated RPC preflight passed."
[ -n "$DB_BACKUP" ] && log "Backup database: $DB_BACKUP"
log "Backup API lama: $API_BACKUP"
log "Tidak ada perubahan pada DB legacy, Supabase, PostgreSQL service, atau Agent Windows."
