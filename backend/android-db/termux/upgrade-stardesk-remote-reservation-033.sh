#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom 033: safe DB/API deployment for abandoned PLAY reservation recovery.
# Only targets stardesk_custom_v0 + its existing API service (8789).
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
SOURCE_REF="\${ANI_STARDESK_SOURCE_REF:-8932482b971503a18095d47d69bcb1be70584681}"

log(){ printf '[STAR-DESK-REMOTE-033] %s\n' "$*"; }
die(){ printf '[STAR-DESK-REMOTE-033] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "\${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl tar readlink date sv grep chmod find rm cp; do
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
  "androiddb_v0_031_stardesk_coin_sessions|$RUNTIME_ROLE|$API_DB_USER") DB_LEVEL=31 ;;
  "androiddb_v0_032_stardesk_host_state_recovery|$RUNTIME_ROLE|$API_DB_USER") DB_LEVEL=32 ;;
  "androiddb_v0_033_remote_session_reservation_recovery|$RUNTIME_ROLE|$API_DB_USER") DB_LEVEL=33 ;;
  *) die "Metadata DB bukan instalasi StarDesk Custom 031/032/033 yang diharapkan: $META" ;;
esac

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-remote-033.XXXXXX")"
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
MIGRATION_032="$SOURCE_ROOT/backend/android-db/migrations/032_stardesk_host_state_recovery.sql"
MIGRATION_033="$SOURCE_ROOT/backend/android-db/migrations/033_remote_session_reservation_recovery.sql"
NEW_SERVER="$SOURCE_ROOT/backend/android-db/server/server.mjs"
[ -s "$MIGRATION_032" ] && [ -s "$MIGRATION_033" ] && [ -s "$NEW_SERVER" ] || die "Paket migration/API tidak lengkap pada source yang dipin."
grep -q "androiddb_v0_remote_cancel_session" "$MIGRATION_033" || die "Migration 033 tidak memiliki pembatalan reservasi."
grep -q "androiddb_v0_remote_host_readiness" "$NEW_SERVER" || die "API belum memiliki RPC host readiness."
grep -q "androiddb_v0_remote_cancel_session" "$NEW_SERVER" || die "API belum memiliki RPC pembatalan reservasi."
node --check "$NEW_SERVER" || die "Syntax API baru tidak valid."

PRECHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regclass('androiddb_v0.agent_devices') IS NOT NULL
  AND to_regclass('androiddb_v0.coin_rental_sessions') IS NOT NULL
  AND to_regclass('androiddb_v0.stardesk_pairings') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_request_session(text,uuid,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_session_status(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)') IS NOT NULL")"
[ "$PRECHECK" = "t" ] || die "Baseline Coin 031 belum lengkap. Database tidak diubah."

if [ "$DB_LEVEL" -eq 31 ]; then
  LIVE="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
    (SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status='connected')
    ||'|'||
    (SELECT count(*) FROM androiddb_v0.agent_devices
     WHERE coalesce(stardesk_session_active,false)
        OR coalesce(stardesk_session_state,'unknown')='active')")"
  [ "$LIVE" = "0|0" ] || die "Masih ada sesi/host ACTIVE ($LIVE). Akhiri sesi nyata terlebih dahulu; 032 tidak diterapkan agar status rental aktif tidak disentuh."
fi

BACKUP_DIR="$APP_DIR/backups/database"
API_BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$BACKUP_DIR" "$API_BACKUP_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
DB_BACKUP=""
if [ "$DB_LEVEL" -lt 33 ]; then
  DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-remote-033.$STAMP.dump"
  log "Membuat backup database sebelum migration..."
  pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
    --format=custom --no-owner --no-acl --file="$DB_BACKUP"
  [ -s "$DB_BACKUP" ] || die "Backup DB kosong/gagal."
  pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak lolos pemeriksaan arsip."
  chmod 600 "$DB_BACKUP"
fi

if [ "$DB_LEVEL" -eq 31 ]; then
  log "Menerapkan migration 032 pada baseline 031 (tidak menjalankan ulang 031)..."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION_032"; } |
    psql_admin -d "$DB_NAME" >/dev/null
  META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton")"
  [ "$META" = "androiddb_v0_031_stardesk_coin_sessions" ] ||
    die "Schema 032 diterapkan, tetapi metadata belum 031 seperti yang diharapkan; backup: $DB_BACKUP"
fi

if [ "$DB_LEVEL" -lt 33 ]; then
  log "Menerapkan migration 033 pada database StarDesk Custom..."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION_033"; } |
    psql_admin -d "$DB_NAME" >/dev/null
fi

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  EXISTS(SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='agent_devices'
      AND column_name='stardesk_session_state')
  AND to_regprocedure('api.androiddb_v0_remote_cancel_session(text,uuid,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_host_readiness(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_session_status(text)') IS NOT NULL")"
[ "$POSTCHECK" = "t" ] || die "Post-check schema 033 gagal. Jangan jalankan ulang; backup DB: $DB_BACKUP"

# Deploy API with an immediate file rollback path. The DB migrations are additive.
API_BACKUP="$API_BACKUP_DIR/server.mjs.before-remote-033.$STAMP"
cp -p "$SERVER_DIR/server.mjs" "$API_BACKUP"
chmod 600 "$API_BACKUP"
cp "$NEW_SERVER" "$SERVER_DIR/server.mjs"
chmod 600 "$SERVER_DIR/server.mjs"
if ! node --check "$SERVER_DIR/server.mjs"; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  die "Syntax API gagal; API lama dipulihkan. Backup API: $API_BACKUP"
fi

log "Restart hanya service stardesk-custom-v0-api..."
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Restart API baru gagal; file API lama dipulihkan. Backup API: $API_BACKUP"
fi

if ! curl --fail --silent --connect-timeout 2 --max-time 8 \
    "http://127.0.0.1:$API_PORT/health" >"$TMP_DIR/health.json"; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Health API gagal; API lama dipulihkan. DB migration additive tetap ada. Backup API: $API_BACKUP ; backup DB: $DB_BACKUP"
fi

rpc_route_check(){
  local rpc="$1" body="$TMP_DIR/rpc-$rpc.json" status
  status="$(curl --silent --connect-timeout 2 --max-time 8 -o "$body" -w '%{http_code}' \
    -X POST -H 'content-type: application/json' --data '{}' \
    "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" 2>/dev/null || true)"
  [ "$status" = "401" ] && grep -q 'AUTH_REQUIRED' "$body"
}
for rpc in androiddb_v0_remote_cancel_session androiddb_v0_remote_host_readiness androiddb_v0_remote_session_status androiddb_v0_remote_dashboard; do
  if ! rpc_route_check "$rpc"; then
    cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    die "RPC preflight $rpc gagal; API lama dipulihkan. DB migration additive tetap ada. Backup API: $API_BACKUP ; backup DB: $DB_BACKUP"
  fi
done

psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_033_remote_session_reservation_recovery',
    source_ref=:'source_ref'
WHERE singleton
  AND runtime_role='$RUNTIME_ROLE'
  AND api_login_role='$API_DB_USER';
SQL

chmod 600 "$ENV_FILE"
log "BERHASIL: DB migration 033, API baru, health, dan 4 RPC preflight lulus."
[ -z "$DB_BACKUP" ] || log "Backup database: $DB_BACKUP"
log "Backup API lama: $API_BACKUP"
log "Tidak ada migration ulang 031, restart PostgreSQL, legacy API, relay, atau perubahan Supabase/Worker."
