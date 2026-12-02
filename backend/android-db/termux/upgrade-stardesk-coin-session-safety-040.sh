#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB 040 only. Does not touch Ani Games Ready legacy Billing DB/API.
log(){ printf '[STAR-DESK-COIN-040] %s\n' "$*"; }
die(){ printf '[STAR-DESK-COIN-040] STOP: %s\n' "$*" >&2; exit 1; }
[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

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
SOURCE_REF="${ANI_STARDESK_SOURCE_REF:-}"

psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
for bin in psql pg_dump pg_restore pg_isready node curl tar sha256sum sv grep sed date mkdir cp rm mv chmod mktemp find awk readlink; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "ANI_STARDESK_SOURCE_REF wajib SHA commit 40 karakter."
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
OWNER_EXISTS="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")"
RUNTIME_EXISTS="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE'")"
LOGIN_EXISTS="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$API_DB_USER' AND rolcanlogin")"
[ "$OWNER_EXISTS" = "1" ] && [ "$RUNTIME_EXISTS" = "1" ] && [ "$LOGIN_EXISTS" = "1" ] || die "Role Owner/runtime/login StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  "androiddb_v0_039_agent_pairing_recovery|$RUNTIME_ROLE|$API_DB_USER"|"androiddb_v0_040_remote_coin_session_safety|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline DB harus 039 atau 040 dengan role StarDesk Custom; ditemukan: $META" ;;
esac
COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs DB harus 1|10 sebelum upgrade; ditemukan $COIN_CONFIG."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-coin-040.XXXXXX")"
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
SOURCE_MIGRATION="$SOURCE_ROOT/backend/android-db/migrations/040_remote_coin_session_safety.sql"
SOURCE_API="$SOURCE_ROOT/backend/android-db/server/server.mjs"
SOURCE_RATE_LIMIT="$SOURCE_ROOT/backend/android-db/server/agent-event-rate-limit.mjs"
[ -s "$SOURCE_MIGRATION" ] || die "Migration 040 tidak ditemukan pada commit yang dipin."
[ -s "$SOURCE_API" ] || die "API server.mjs tidak ditemukan pada commit yang dipin."
[ -s "$SOURCE_RATE_LIMIT" ] || die "Dependensi API agent-event-rate-limit.mjs tidak ditemukan pada commit yang dipin."
grep -q 'from "./agent-event-rate-limit.mjs"' "$SOURCE_API" || die "Import rate limiter API tidak cocok dengan dependensi yang dipin."
grep -q "v_exhausted:=v_due>=v_available;" "$SOURCE_MIGRATION" || die "Guard exact-zero Coin tidak ada."
grep -q "androiddb_v0_agent_stardesk_session_event_v2" "$SOURCE_MIGRATION" || die "Session event v2 tidak ada."
grep -q "androiddb_v0_agent_pending_stop" "$SOURCE_MIGRATION" || die "Durable stop queue RPC tidak ada."
grep -q "androiddb_v0_agent_confirm_stop" "$SOURCE_MIGRATION" || die "Stop confirmation RPC tidak ada."
node --check "$SOURCE_API" || die "server.mjs sumber tidak lolos node --check."

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-coin-session-040.$STAMP.dump"
API_BACKUP="$BACKUP_DIR/server.mjs.before-coin-session-040.$STAMP"
RATE_LIMIT_BACKUP="$BACKUP_DIR/agent-event-rate-limit.mjs.before-coin-session-040.$STAMP"
RATE_LIMIT_EXISTED=0
log "Membuat backup DB sebelum migration: $DB_BACKUP"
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

MIGRATION="$TMP_DIR/040_remote_coin_session_safety.sql"
cp "$SOURCE_MIGRATION" "$MIGRATION"
[ -s "$MIGRATION" ] || die "Migration 040 kosong."

if [ "$META" = "androiddb_v0_039_agent_pairing_recovery|$RUNTIME_ROLE|$API_DB_USER" ]; then
  log "Menerapkan migration 040 pada $DB_NAME. Tidak ada konversi ulang saldo/lot."
  {
    printf "SET lock_timeout='10s';\n"
    printf "SET statement_timeout='20min';\n"
    printf "SET ROLE %s;\n" "$DB_OWNER_ROLE"
    cat "$MIGRATION"
  } | psql_admin -d "$DB_NAME"
else
  log "Database sudah mencatat schema 040; migration tidak diulang."
fi

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  (SELECT schema_version='androiddb_v0_040_remote_coin_session_safety'
     AND runtime_role='$RUNTIME_ROLE' AND api_login_role='$API_DB_USER'
   FROM private.stardesk_custom_install_meta WHERE singleton)
  AND to_regprocedure('api.androiddb_v0_agent_session_context(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_pending_stop(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_confirm_stop(text,uuid,uuid)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)') IS NOT NULL
  AND to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NOT NULL
  AND (SELECT coin_scale=1 AND coin_price_rupiah=10
       FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)
  AND (SELECT count(*)=0 FROM androiddb_v0.coin_wallets WHERE balance<0)
")"
[ "$POSTCHECK" = "t" ] || die "Post-check schema/fungsi/kurs Coin 040 gagal. Backup DB: $DB_BACKUP"

psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET source_ref=:'source_ref'
WHERE singleton
  AND schema_version='androiddb_v0_040_remote_coin_session_safety'
  AND runtime_role='$RUNTIME_ROLE'
  AND api_login_role='$API_DB_USER';
SQL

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
  die "API baru tidak valid; server lama dipulihkan."
}

log "Restart API StarDesk Custom saja (port 8789)..."
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME"; then
  restore_api_files
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Restart API gagal; server.mjs lama dipulihkan. Schema 040 tetap additive."
fi

HEALTH=""
for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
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
  die "Health API/DB gagal; server lama dipulihkan. Migration 040 additive tetap ada."
fi

# Missing RPC entries return RPC_NOT_ALLOWED; protected RPCs without Bearer return AUTH_REQUIRED.
for rpc in \
  androiddb_v0_agent_session_context \
  androiddb_v0_agent_pending_stop \
  androiddb_v0_agent_confirm_stop \
  androiddb_v0_agent_stardesk_session_event_v2; do
  RESPONSE="$TMP_DIR/rpc-$rpc.json"
  CODE="$(curl --silent --show-error --connect-timeout 2 --max-time 5 \
    -o "$RESPONSE" -w '%{http_code}' \
    -X POST "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" \
    -H 'Content-Type: application/json' -d '{}')"
  [ "$CODE" = "401" ] || {
    restore_api_files
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    die "RPC $rpc tidak masuk allowlist (HTTP $CODE); server lama dipulihkan."
  }
  grep -q 'AUTH_REQUIRED' "$RESPONSE" || {
    restore_api_files
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    die "RPC $rpc tidak mengembalikan AUTH_REQUIRED; server lama dipulihkan."
  }
done

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom tidak lagi berjalan."
API_HASH="$(sha256sum "$API_FILE" | awk '{print $1}')"
log "BERHASIL: DB 040 dan API allowlist aktif pada $DB_NAME / port $API_PORT."
log "Perubahan: exact-zero Coin, revalidasi Coin saat CONNECTED, FIFO lot-expiry projection, durable stop, dan Agent event sequence."
log "Billing Legacy, API 8787, service PostgreSQL dan Cloudflare tunnel tidak disentuh."
log "Backup DB: $DB_BACKUP"
log "Backup API: $API_BACKUP"
if [ "$RATE_LIMIT_EXISTED" = "1" ]; then log "Backup API dependency: $RATE_LIMIT_BACKUP"; else log "API dependency backup: file did not previously exist"; fi
log "API SHA256: $API_HASH"
