#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# Agent event-rate-limit repair 041. API-only update for StarDesk Custom.
# No database migration, no row changes, and no Coin/Partner/Reseller writes.
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
SERVER_DIR="$APP_DIR/server"
SERVER_FILE="$SERVER_DIR/server.mjs"
RATE_FILE="$SERVER_DIR/agent-event-rate-limit.mjs"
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

# Immutable, audited source commit. This contains only the new API module and server patch.
SOURCE_REF="ae198376b8a1c33e0f062a657cd0cddd246ec529"
OLD_SERVER_BLOB="3d08d0de0455aaaf679b267a75b73de8e8649fe6"
NEW_SERVER_BLOB="f412f9d0c0466193b2b98a7c4e5efe57d4003790"
NEW_RATE_BLOB="3b47c0b9cb5b6b79a0906d407e6df0332d58a9a1"

log(){ printf '[STAR-DESK-AGENT-041] %s\n' "$*"; }
die(){ printf '[STAR-DESK-AGENT-041] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
git_blob_sha(){
  local file="$1" size
  size="$(wc -c < "$file" | tr -d '[:space:]')"
  { printf 'blob %s\0' "$size"; cat "$file"; } | sha1sum | awk '{print $1}'
}
wait_health(){
  local attempt
  for attempt in $(seq 1 30); do
    if curl --fail --silent --show-error --connect-timeout 2 --max-time 5 \
        "http://127.0.0.1:$API_PORT/health" -o "$HEALTH_BODY" 2>/dev/null \
        && grep -q '"api":"online"' "$HEALTH_BODY" \
        && grep -q '"database":"online"' "$HEALTH_BODY" \
        && "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then
      return 0
    fi
    sleep 1
  done
  return 1
}

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_isready node curl tar sha1sum sv grep readlink date mkdir cp mv rm find wc tr awk chmod; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "Source commit pin tidak valid."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap; script tidak menyalakannya."
[ -s "$SERVER_FILE" ] && [ -s "$ENV_FILE" ] || die "API StarDesk Custom existing tidak ditemukan."
grep -q '^PORT=8789$' "$ENV_FILE" || die "API target bukan port 8789."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom tidak ditemukan."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom harus aktif sebelum patch."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik $DB_OWNER_ROLE."
ROLE_CHECK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname IN ('$DB_OWNER_ROLE','$RUNTIME_ROLE','$API_DB_USER')")"
[ "$ROLE_CHECK" = "3" ] || die "Role isolated StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
[ "$META" = "androiddb_v0_039_agent_pairing_recovery|$RUNTIME_ROLE|$API_DB_USER" ] \
  || die "Database harus berada pada Agent recovery 039; metadata sekarang: $META."

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs Coin bukan native 1|10; ditemukan $COIN_CONFIG."

CURRENT_SERVER_BLOB="$(git_blob_sha "$SERVER_FILE")"
CURRENT_RATE_BLOB=""
[ ! -f "$RATE_FILE" ] || CURRENT_RATE_BLOB="$(git_blob_sha "$RATE_FILE")"
if [ "$CURRENT_SERVER_BLOB" != "$OLD_SERVER_BLOB" ] && [ "$CURRENT_SERVER_BLOB" != "$NEW_SERVER_BLOB" ]; then
  die "Source server.mjs lokal tidak cocok dengan versi yang diaudit. Tidak ada file yang diubah. Blob: $CURRENT_SERVER_BLOB"
fi
if [ "$CURRENT_SERVER_BLOB" = "$NEW_SERVER_BLOB" ] && [ ! -f "$RATE_FILE" ]; then
  die "server.mjs sudah patched tetapi modul rate limiter hilang. Tidak ada file yang diubah; perlu audit file API agar tidak merusak service."
fi
if [ -f "$RATE_FILE" ] && [ "$CURRENT_RATE_BLOB" != "$NEW_RATE_BLOB" ]; then
  die "agent-event-rate-limit.mjs sudah ada tetapi bukan versi yang diaudit. Tidak ada file yang diubah. Blob: $CURRENT_RATE_BLOB"
fi

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-agent-041.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
ARCHIVE="$TMP_DIR/source.tar.gz"
HEALTH_BODY="$TMP_DIR/health.json"
NEW_SERVER="$TMP_DIR/server.mjs"
NEW_RATE="$TMP_DIR/agent-event-rate-limit.mjs"

if [ "$CURRENT_SERVER_BLOB" = "$NEW_SERVER_BLOB" ] && [ "$CURRENT_RATE_BLOB" = "$NEW_RATE_BLOB" ]; then
  log "API patch 041 sudah terpasang; memeriksa health saja."
  wait_health || die "API 8789 belum sehat. File tidak diubah."
  log "BERHASIL: API Agent session event rate limiter 041 sudah aktif."
  exit 0
fi

log "Mengambil source API 041 dari commit immutable $SOURCE_REF..."
curl --fail --location --silent --show-error \
  "https://codeload.github.com/anigamesready/Billing_stardesk_custom/tar.gz/$SOURCE_REF" -o "$ARCHIVE"
tar -tzf "$ARCHIVE" >/dev/null
tar -xzf "$ARCHIVE" -C "$TMP_DIR"
SOURCE_ROOT="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -print -quit)"
[ -n "$SOURCE_ROOT" ] || die "Arsip source tidak memiliki root directory."
cp "$SOURCE_ROOT/backend/android-db/server/server.mjs" "$NEW_SERVER"
cp "$SOURCE_ROOT/backend/android-db/server/agent-event-rate-limit.mjs" "$NEW_RATE"
[ "$(git_blob_sha "$NEW_SERVER")" = "$NEW_SERVER_BLOB" ] || die "Checksum Git server.mjs tidak cocok."
[ "$(git_blob_sha "$NEW_RATE")" = "$NEW_RATE_BLOB" ] || die "Checksum Git agent-event-rate-limit.mjs tidak cocok."
node --check "$NEW_SERVER" || die "Syntax server.mjs baru tidak valid."
node --check "$NEW_RATE" || die "Syntax rate limiter tidak valid."
node --test "$SOURCE_ROOT/tests/agent-event-rate-limit.test.mjs" || die "Unit test rate limiter gagal."
grep -q 'consumeAgentSessionEventRate(key)' "$NEW_SERVER" || die "Route event Agent belum memakai dedicated limiter."
grep -q 'AGENT_SESSION_EVENT_RATE_LIMITED' "$NEW_SERVER" || die "Response rate limit Agent belum ditemukan."

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$BACKUP_DIR"
SERVER_BACKUP="$BACKUP_DIR/server.mjs.before-agent-event-rate-limit-041.$STAMP"
RATE_BACKUP=""
if [ -f "$RATE_FILE" ]; then
  RATE_BACKUP="$BACKUP_DIR/agent-event-rate-limit.mjs.before-agent-event-rate-limit-041.$STAMP"
  cp -p "$RATE_FILE" "$RATE_BACKUP"
  chmod 600 "$RATE_BACKUP"
fi

log "Membuat backup API sebelum mengganti file..."
cp -p "$SERVER_FILE" "$SERVER_BACKUP"
chmod 600 "$SERVER_BACKUP"

SERVER_TMP="$SERVER_DIR/server.mjs.agent041.tmp"
RATE_TMP="$SERVER_DIR/agent-event-rate-limit.mjs.agent041.tmp"
cp "$NEW_SERVER" "$SERVER_TMP"
cp "$NEW_RATE" "$RATE_TMP"
chmod 600 "$SERVER_TMP" "$RATE_TMP"
mv -f "$RATE_TMP" "$RATE_FILE"
mv -f "$SERVER_TMP" "$SERVER_FILE"

if ! node --check "$SERVER_FILE" || ! node --check "$RATE_FILE"; then
  cp "$SERVER_BACKUP" "$SERVER_FILE"
  [ -z "$RATE_BACKUP" ] && rm -f "$RATE_FILE" || cp "$RATE_BACKUP" "$RATE_FILE"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Syntax API patch gagal; file lama dipulihkan."
fi

log "Me-restart hanya service StarDesk Custom API 8789..."
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || ! wait_health; then
  log "Health check gagal; memulihkan API sebelumnya..."
  cp "$SERVER_BACKUP" "$SERVER_FILE"
  if [ -z "$RATE_BACKUP" ]; then rm -f "$RATE_FILE"; else cp "$RATE_BACKUP" "$RATE_FILE"; fi
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  wait_health || log "PERINGATAN: API lama sudah dipulihkan dari file, tetapi health check masih gagal."
  die "Patch 041 tidak diaktifkan; source API lama dipulihkan. Periksa service log."
fi

NEW_SERVER_CHECK="$(git_blob_sha "$SERVER_FILE")"
NEW_RATE_CHECK="$(git_blob_sha "$RATE_FILE")"
[ "$NEW_SERVER_CHECK" = "$NEW_SERVER_BLOB" ] || die "Post-check server.mjs hash tidak cocok."
[ "$NEW_RATE_CHECK" = "$NEW_RATE_BLOB" ] || die "Post-check rate limiter hash tidak cocok."

log "BERHASIL: Agent session events sekarang memakai limiter khusus per Agent (20 event/menit)."
log "LOGIN_RATE_LIMITED Admin tidak lagi menjadi limiter untuk event Agent StarDesk."
log "API 8789 online; database online; metadata 039 dan kurs Coin 1|Rp10 tetap."
log "Backup API lama: $SERVER_BACKUP"
[ -z "$RATE_BACKUP" ] || log "Backup modul rate limiter lama: $RATE_BACKUP"
log "Tidak ada migration DB, perubahan record, wallet/saldo, Partner/Reseller, API 8788 atau service Billing."
