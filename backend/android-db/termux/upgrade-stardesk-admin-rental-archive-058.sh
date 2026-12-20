#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# DB058 safe rental archive. --apply is DB function-only and does not touch
# live rental rows or restart API/Agent/PostgreSQL. --activate-api is separate
# and refuses while any rental is CONNECTED/REQUESTED or any Agent STOP is pending.

TAG="[STAR-DESK-RENTAL-ARCHIVE-058]"
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
API_DIR="$APP_DIR/server"
API_FILE="$API_DIR/server.mjs"
ENV_FILE="$API_DIR/.env"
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
RUN_MODE="--audit"
[ "$#" -eq 0 ] || RUN_MODE="$1"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/admin-rental-058"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/admin-rental-058.XXXXXX")"

# Immutable Git commits and Git blob SHA-1 checksums.
MIGRATION_SOURCE_REF="e3978b4820de309f34a264dde977dce6885ec020"
MIGRATION_BLOB_SHA="69e94a41a88f2a6993bd91bdf3fcd03fa07cece7"
API_SOURCE_REF="509309ca77643f4299f8c57f93f807247cd94723"
API_BLOB_SHA="8e762a6b3fa74d7ad1570c4286b025061f02d7ad"
API_BASELINE_BLOB_SHA="4f074900c0b52b86e78f9021eaf29b9407877b36"

log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
cleanup(){ [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT INT TERM
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

git_blob_sha(){
  local file="$1" size
  size="$(wc -c < "$file" | tr -d '[:space:]')"
  { printf 'blob %s\0' "$size"; cat "$file"; } | sha1sum | awk '{print $1}'
}

wait_health(){
  local attempt body
  for attempt in $(seq 1 12); do
    body="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 5 \
      "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
    if printf '%s' "$body" | grep -q '"api":"online"' &&
       printf '%s' "$body" | grep -q '"database":"online"' &&
       "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then
      printf '%s' "$body"
      return 0
    fi
    sleep 1
  done
  return 1
}

count_sessions(){
  psql_admin -d "$DB_NAME" -Atqc "
    SELECT
      (SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status='connected'),
      (SELECT count(*) FROM androiddb_v0.coin_rental_sessions
       WHERE status='requested' AND request_expires_at>clock_timestamp()),
      (SELECT count(*) FROM androiddb_v0.agent_stop_commands WHERE status='pending')
  "
}

case "$RUN_MODE" in
  --audit|--apply|--activate-api) ;;
  *) die "Gunakan --audit, --apply, atau --activate-api." ;;
esac

[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/sv" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl sha1sum sv grep date mkdir wc tr awk mktemp seq cp mv chmod sleep; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Script tidak menyalakan PostgreSQL."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap. Tidak ada restart otomatis."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API StarDesk Custom tidak ditemukan."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API lokal bukan port StarDesk Custom 8789."
grep -qx 'ANI_BIND=127.0.0.1' "$ENV_FILE" || die "API tidak terikat ke loopback 127.0.0.1."
export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API harus aktif."
node --check "$API_FILE" || die "Syntax API lokal gagal. Tidak ada perubahan."
wait_health >/dev/null || die "Health API/DB tidak online. Tidak ada perubahan."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres \
      -Atqc "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" \
      2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] ||
  die "Database $DB_NAME tidak ditemukan."

DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik $DB_OWNER_ROLE."
ROLE_COUNT="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname IN ('$DB_OWNER_ROLE','$RUNTIME_ROLE','$API_DB_USER')")"
[ "$ROLE_COUNT" = "3" ] || die "Role khusus StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
EXPECTED_META="androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER"
[ "$META" = "$EXPECTED_META" ] || die "Baseline tidak cocok: $META. Tidak ada downgrade."

COUNTS="$(count_sessions)" || die "Tidak dapat menghitung session/STOP."
IFS='|' read -r CONNECTED REQUESTED PENDING_STOP <<EOF
$COUNTS
EOF
API_LOCAL_SHA="$(git_blob_sha "$API_FILE")"
FUNCTIONS="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT
    to_regprocedure('api.androiddb_v0_admin_delete_rental(text,uuid)') IS NOT NULL
    AND position('ANDROIDDB_V0_RENTAL_DELETED' IN pg_get_functiondef(
      'api.androiddb_v0_admin_set_rental_status(text,uuid,boolean)'::regprocedure
    ))>0
")"
EXPECTED_FUNCTIONS="f"
[ "$FUNCTIONS" = "t" ] && EXPECTED_FUNCTIONS="t"

log "Health OK; DB baseline $META"
log "DB058_FUNCTIONS=$EXPECTED_FUNCTIONS CONNECTED=$CONNECTED UNEXPIRED_REQUESTED=$REQUESTED PENDING_STOP=$PENDING_STOP"
if [ "$API_LOCAL_SHA" = "$API_BLOB_SHA" ]; then
  log "API_SOURCE=058_READY"
elif [ "$API_LOCAL_SHA" = "$API_BASELINE_BLOB_SHA" ]; then
  log "API_SOURCE=BASELINE_057"
else
  log "API_SOURCE=LOCAL_CUSTOM_OR_UNKNOWN sha=$API_LOCAL_SHA"
fi

if [ "$RUN_MODE" = "--audit" ]; then
  log "AUDIT-ONLY selesai. Database, file API, Agent, rental, dan service tidak diubah."
  exit 0
fi

if [ "$RUN_MODE" = "--apply" ]; then
  MIGRATION="$TMP_DIR/058_admin_rental_archive_safe_delete.sql"
  curl --fail --silent --show-error --location \
    "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$MIGRATION_SOURCE_REF/backend/android-db/migrations/058_admin_rental_archive_safe_delete.sql" \
    -o "$MIGRATION"
  [ -s "$MIGRATION" ] || die "Migration DB058 kosong."
  [ "$(git_blob_sha "$MIGRATION")" = "$MIGRATION_BLOB_SHA" ] || die "Checksum migration DB058 tidak cocok."
  grep -q "ADMIN_RENTAL_ARCHIVE_058_BASELINE_MISMATCH" "$MIGRATION" || die "Guard DB058 tidak ditemukan."
  grep -q "ANDROIDDB_V0_RENTAL_OPEN_SESSION" "$MIGRATION" || die "Guard connected/requested session tidak ditemukan."
  grep -q "ANDROIDDB_V0_RENTAL_PENDING_STOP" "$MIGRATION" || die "Guard pending STOP tidak ditemukan."
  grep -q "financial_history_preserved" "$MIGRATION" || die "Guard retensi histori Coin tidak ditemukan."

  printf '%s\n' "DB058 hanya membuat/mengganti fungsi Admin. Tidak mengubah row rental, Coin, Agent, API source atau service."
  printf '%s\n' "Ketik APPLY-ADMIN-RENTAL-ARCHIVE-058 untuk lanjut:"
  IFS= read -r confirmation </dev/tty
  [ "$confirmation" = "APPLY-ADMIN-RENTAL-ARCHIVE-058" ] || die "Konfirmasi tidak cocok. Database tidak disentuh."

  mkdir -p "$BACKUP_DIR"
  DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-admin-rental-058.$STAMP.dump"
  log "Membuat dan memverifikasi backup database..."
  pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
    --format=custom --no-owner --no-acl --file="$DB_BACKUP"
  [ -s "$DB_BACKUP" ] || die "Backup database kosong."
  pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database tidak valid."
  chmod 600 "$DB_BACKUP"

  log "Menerapkan DB058 sebagai function-only transaction..."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } |
    psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1

  FUNCTIONS_AFTER="$(psql_admin -d "$DB_NAME" -Atqc "
    SELECT
      to_regprocedure('api.androiddb_v0_admin_delete_rental(text,uuid)') IS NOT NULL
      AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_admin_delete_rental(text,uuid)','EXECUTE')
      AND position('ANDROIDDB_V0_RENTAL_OPEN_SESSION' IN pg_get_functiondef(
        'api.androiddb_v0_admin_delete_rental(text,uuid)'::regprocedure
      ))>0
      AND position('ANDROIDDB_V0_RENTAL_PENDING_STOP' IN pg_get_functiondef(
        'api.androiddb_v0_admin_delete_rental(text,uuid)'::regprocedure
      ))>0
  ")"
  [ "$FUNCTIONS_AFTER" = "t" ] || die "Postflight DB058 gagal. Backup: $DB_BACKUP."
  META_AFTER="$(psql_admin -d "$DB_NAME" -Atqc \
    "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
  [ "$META_AFTER" = "$EXPECTED_META" ] || die "Metadata berubah tanpa izin. Backup: $DB_BACKUP."

  health="$(wait_health)" || die "Health API/DB gagal setelah DB058. Service tidak direstart. Backup: $DB_BACKUP."
  log "DB058 BERHASIL. Health OK: $health"
  log "Tidak ada rental/session/coin row yang diubah; sesi CONNECTED tetap berjalan."
  log "API route belum diaktifkan. Jalankan --activate-api hanya saat CONNECTED=0, UNEXPIRED_REQUESTED=0, dan PENDING_STOP=0."
  log "Backup database: $DB_BACKUP"
  exit 0
fi

# API activation is intentionally a separate maintenance step. It restarts only
# the isolated StarDesk API, never PostgreSQL or the Agent, and only while idle.
[ "$FUNCTIONS" = "t" ] || die "DB058 belum diterapkan. Jalankan --apply terlebih dahulu."
[ "$CONNECTED" = "0" ] || die "Masih ada $CONNECTED rental CONNECTED. API tidak direstart agar rental tetap berjalan."
[ "$REQUESTED" = "0" ] || die "Masih ada $REQUESTED reservasi aktif. API tidak direstart."
[ "$PENDING_STOP" = "0" ] || die "Masih ada $PENDING_STOP perintah STOP Agent tertunda. API tidak direstart."
[ "$API_LOCAL_SHA" = "$API_BASELINE_BLOB_SHA" ] || [ "$API_LOCAL_SHA" = "$API_BLOB_SHA" ] ||
  die "server.mjs lokal bukan baseline 057 yang dikenal. Tidak menimpa source lokal."
printf '%s\n' "Ketik ACTIVATE-ADMIN-RENTAL-ARCHIVE-058 untuk memasang route dan restart API 8789:"
IFS= read -r activation_confirmation </dev/tty
[ "$activation_confirmation" = "ACTIVATE-ADMIN-RENTAL-ARCHIVE-058" ] || die "Konfirmasi aktivasi tidak cocok. API tidak disentuh."
COUNTS="$(count_sessions)" || die "Tidak dapat memeriksa session sebelum restart."
IFS='|' read -r CONNECTED REQUESTED PENDING_STOP <<EOF
$COUNTS
EOF
[ "$CONNECTED" = "0" ] || die "Ada $CONNECTED rental CONNECTED setelah konfirmasi. API tidak direstart."
[ "$REQUESTED" = "0" ] || die "Ada $REQUESTED reservasi aktif setelah konfirmasi. API tidak direstart."
[ "$PENDING_STOP" = "0" ] || die "Ada $PENDING_STOP STOP Agent tertunda setelah konfirmasi. API tidak direstart."

NEW_API="$TMP_DIR/server.mjs"
curl --fail --silent --show-error --location \
  "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$API_SOURCE_REF/backend/android-db/server/server.mjs" \
  -o "$NEW_API"
[ -s "$NEW_API" ] || die "Source API DB058 kosong."
[ "$(git_blob_sha "$NEW_API")" = "$API_BLOB_SHA" ] || die "Checksum API DB058 tidak cocok."
node --check "$NEW_API" || die "Syntax API DB058 gagal."
grep -q "androiddb_v0_admin_delete_rental" "$NEW_API" || die "RPC archive belum ada di API DB058."

mkdir -p "$BACKUP_DIR"
API_BACKUP="$BACKUP_DIR/server.mjs.before-admin-rental-058.$STAMP"
cp -p "$API_FILE" "$API_BACKUP"
chmod 600 "$API_BACKUP"
API_CHANGED="0"
if [ "$API_LOCAL_SHA" != "$API_BLOB_SHA" ]; then
  cp "$NEW_API" "$API_FILE.new"
  chmod 600 "$API_FILE.new"
  mv -f "$API_FILE.new" "$API_FILE"
  API_CHANGED="1"
fi
node --check "$API_FILE" || {
  [ "$API_CHANGED" = "0" ] || cp -p "$API_BACKUP" "$API_FILE"
  die "Syntax API terpasang gagal; source sebelumnya dipulihkan bila file berubah."
}

log "Mengaktifkan route DB058 dengan restart API 8789 (PostgreSQL/Agent tidak disentuh)..."
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME"; then
  if [ "$API_CHANGED" = "1" ]; then
    cp -p "$API_BACKUP" "$API_FILE"
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    die "Restart API gagal. Source lama dipulihkan; cek service sebelum memakai Admin."
  fi
  die "Restart API gagal. Source file DB058 tidak diubah; cek service sebelum memakai Admin."
fi
health="$(wait_health)" || {
  if [ "$API_CHANGED" = "1" ]; then
    cp -p "$API_BACKUP" "$API_FILE"
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    die "Health setelah aktivasi gagal. Source lama dipulihkan; DB058 function tetap aman terpasang."
  fi
  die "Health setelah restart API gagal. Source DB058 tetap terpasang; DB058 function tetap aman."
}
log "API DB058 aktif. Health OK: $health"
log "Backup source API: $API_BACKUP"
log "Tidak ada rental CONNECTED/reservasi aktif/STOP tertunda pada preflight. PostgreSQL dan Agent tidak direstart."
