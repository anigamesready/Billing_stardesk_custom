#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom 034 — fixed AniCoin denomination: 1 Coin = Rp10.
# Scope: ONLY stardesk_custom_v0 and its already-installed API service (8789).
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
SOURCE_REF="${ANI_STARDESK_SOURCE_REF:-32e56af65fb8f8640e3b0b55d99d021144a75a7e}"

log(){ printf '[STAR-DESK-COIN-RP10-034] %s\n' "$*"; }
die(){ printf '[STAR-DESK-COIN-RP10-034] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl tar readlink date sv grep chmod find rm cp; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "ANI_STARDESK_SOURCE_REF wajib SHA 40 karakter."
[ "$SOURCE_REF" != "0000000000000000000000000000000000000000" ] || die "SOURCE_REF updater belum dipatok ke commit rilis."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap."
[ -s "$SERVER_DIR/server.mjs" ] && [ -s "$ENV_FILE" ] || die "API StarDesk Custom existing tidak ditemukan."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom tidak ditemukan."
grep -q '^PORT=8789$' "$ENV_FILE" || die "API target bukan port 8789."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom harus sedang run."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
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

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  "androiddb_v0_031_stardesk_coin_sessions|$RUNTIME_ROLE|$API_DB_USER") DB_LEVEL=31; DB_RP10_READY=0 ;;
  "androiddb_v0_032_stardesk_host_state_recovery|$RUNTIME_ROLE|$API_DB_USER") DB_LEVEL=32; DB_RP10_READY=0 ;;
  "androiddb_v0_033_remote_session_reservation_recovery|$RUNTIME_ROLE|$API_DB_USER") DB_LEVEL=33; DB_RP10_READY=0 ;;
  "androiddb_v0_034_anicoin_nominal_x100|$RUNTIME_ROLE|$API_DB_USER") DB_LEVEL=34; DB_RP10_READY=0 ;;
  "androiddb_v0_034_anicoin_rp10|$RUNTIME_ROLE|$API_DB_USER") DB_LEVEL=34; DB_RP10_READY=1 ;;
  *) die "DB harus versi 031, 032, 033, atau 034 StarDesk Custom (termasuk marker x100 lama). Metadata: $META" ;;
esac

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-coin-rp10-034.XXXXXX")"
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
MIGRATION="$SOURCE_ROOT/backend/android-db/migrations/034_anicoin_rp10.sql"
NEW_SERVER="$SOURCE_ROOT/backend/android-db/server/server.mjs"
[ -s "$MIGRATION_032" ] && [ -s "$MIGRATION_033" ] && [ -s "$MIGRATION" ] && [ -s "$NEW_SERVER" ] ||
  die "Paket migration 032/033/034 atau API baru tidak lengkap."
grep -q "coin_price_rupiah" "$MIGRATION" || die "Migration tidak mengenali denomination multiplier."
grep -q "androiddb_v0_coin_response_metadata" "$MIGRATION" || die "Migration tidak menyediakan metadata Coin."
grep -q "androiddb_v0_coin_response_metadata" "$NEW_SERVER" || die "API belum menggunakan metadata Coin x100."
node --check "$NEW_SERVER" || die "Syntax API baru tidak valid."

PRECHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regclass('androiddb_v0.coin_unit_config') IS NOT NULL
  AND to_regclass('androiddb_v0.coin_wallets') IS NOT NULL
  AND to_regclass('androiddb_v0.coin_lots') IS NOT NULL
  AND to_regclass('androiddb_v0.coin_ledger') IS NOT NULL
  AND to_regclass('androiddb_v0.coin_topup_orders') IS NOT NULL
  AND to_regclass('androiddb_v0.pc_coin_rates') IS NOT NULL
  AND to_regclass('androiddb_v0.rental_pcs') IS NOT NULL
  AND to_regclass('androiddb_v0.coin_rental_sessions') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_request_session(text,uuid,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_coin_create_topup(text,bigint,text)') IS NOT NULL")"
[ "$PRECHECK" = "t" ] || die "Schema Coin dasar 031–034 tidak lengkap. Database tidak diubah."


DB_BACKUP=""
STAMP="$(date +%Y%m%d-%H%M%S)"
if [ "$DB_RP10_READY" -ne 1 ]; then
  BACKUP_DIR="$APP_DIR/backups/database"
  mkdir -p "$BACKUP_DIR"
  DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-coin-rp10-034.$STAMP.dump"
  log "Membuat backup database StarDesk Custom sebelum migrasi 032–034..."
  pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
    --format=custom --no-owner --no-acl --file="$DB_BACKUP"
  [ -s "$DB_BACKUP" ] || die "Backup database kosong/gagal."
  pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup tidak lolos pemeriksaan arsip."
  chmod 600 "$DB_BACKUP"
fi

if [ "$DB_LEVEL" -eq 31 ]; then
  LIVE="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
    (SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status='connected')
    ||'|'||
    (SELECT count(*) FROM androiddb_v0.agent_devices WHERE coalesce(stardesk_session_active,false))")"
  [ "$LIVE" = "0|0" ] || die "Masih ada sesi Coin/StarDesk ACTIVE ($LIVE). Akhiri sesi nyata dahulu; migration 032 tidak diterapkan. Backup: $DB_BACKUP"
  log "Menerapkan migration 032 pada baseline 031..."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION_032"; } |
    psql_admin -d "$DB_NAME" >/dev/null
  psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_032_stardesk_host_state_recovery',
    source_ref=:'source_ref'
WHERE singleton AND runtime_role='$RUNTIME_ROLE' AND api_login_role='$API_DB_USER';
SQL
  DB_LEVEL=32
fi

if [ "$DB_LEVEL" -eq 32 ]; then
  log "Menerapkan migration 033 pada baseline 032..."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION_033"; } |
    psql_admin -d "$DB_NAME" >/dev/null
  psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_033_remote_session_reservation_recovery',
    source_ref=:'source_ref'
WHERE singleton AND runtime_role='$RUNTIME_ROLE' AND api_login_role='$API_DB_USER';
SQL
  DB_LEVEL=33
fi

HOST_SCHEMA_CHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regclass('androiddb_v0.agent_devices') IS NOT NULL
  AND to_regclass('androiddb_v0.stardesk_pairings') IS NOT NULL
  AND EXISTS(SELECT 1 FROM information_schema.columns
    WHERE table_schema='androiddb_v0' AND table_name='agent_devices'
      AND column_name='stardesk_session_state')
  AND to_regprocedure('api.androiddb_v0_remote_cancel_session(text,uuid,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_host_readiness(text)') IS NOT NULL")"
[ "$HOST_SCHEMA_CHECK" = "t" ] || die "Schema Host Recovery 033 belum lengkap. Backup DB: $DB_BACKUP"

if [ "$DB_RP10_READY" -eq 1 ]; then
  CURRENT="$(psql_admin -d "$DB_NAME" -Atqc \
    "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
  [ "$CURRENT" = "100|10" ] || die "Metadata Rp10 tidak konsisten dengan konfigurasi Coin: $CURRENT"
  log "Database sudah memakai 1 Coin = Rp10. Tidak ada konversi saldo ulang."
else
  log "Menerapkan migration 034 Rp10/Coin satu kali dalam transaksi database..."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } |
    psql_admin -d "$DB_NAME" >/dev/null
  CURRENT="$(psql_admin -d "$DB_NAME" -Atqc \
    "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
  [ "$CURRENT" = "100|10" ] || die "Post-check kurs Rp10 gagal: $CURRENT ; backup: $DB_BACKUP"
  DB_LEVEL=34
fi
POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regprocedure('api.androiddb_v0_coin_response_metadata(jsonb)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_session_status(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_coin_create_topup(text,bigint,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_admin_set_device_custom_rate(text,uuid,text,integer,integer)') IS NOT NULL
  AND (SELECT coin_scale=100 AND coin_price_rupiah=10
       FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)")"
[ "$POSTCHECK" = "t" ] || die "Post-check fungsi/schema 034 gagal. Backup DB: ${DB_BACKUP:-none}"

# Always keep a copy of the API currently installed on the Redmi.
API_BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$API_BACKUP_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
API_BACKUP="$API_BACKUP_DIR/server.mjs.before-coin-rp10-034.$STAMP"
cp -p "$SERVER_DIR/server.mjs" "$API_BACKUP"
chmod 600 "$API_BACKUP"
cp "$NEW_SERVER" "$SERVER_DIR/server.mjs"
chmod 600 "$SERVER_DIR/server.mjs"
if ! node --check "$SERVER_DIR/server.mjs"; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  die "Syntax API baru gagal; file API sebelumnya dipulihkan. Backup API: $API_BACKUP"
fi

log "Restart hanya service stardesk-custom-v0-api..."
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Restart API baru gagal; API sebelumnya dipulihkan. Backup API: $API_BACKUP"
fi

if ! curl --fail --silent --connect-timeout 2 --max-time 8 \
    "http://127.0.0.1:$API_PORT/health" >"$TMP_DIR/health.json"; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Health API gagal; API sebelumnya dipulihkan. DB 034 tetap terpasang dan tidak dikalikan ulang. Backup API: $API_BACKUP"
fi

rpc_route_check(){
  local rpc="$1" body="$TMP_DIR/rpc-$rpc.json" status
  status="$(curl --silent --connect-timeout 2 --max-time 8 -o "$body" -w '%{http_code}' \
    -X POST -H 'content-type: application/json' --data '{}' \
    "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" 2>/dev/null || true)"
  [ "$status" = "401" ] && grep -q 'AUTH_REQUIRED' "$body"
}
for rpc in androiddb_v0_remote_dashboard androiddb_v0_remote_coin_wallet androiddb_v0_remote_coin_history \
  androiddb_v0_remote_coin_create_topup androiddb_v0_remote_session_status \
  androiddb_v0_admin_dashboard androiddb_v0_admin_agent_list; do
  if ! rpc_route_check "$rpc"; then
    cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    die "RPC preflight $rpc gagal; API lama dipulihkan. DB 034 tetap terpasang. Backup API: $API_BACKUP"
  fi
done

psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_034_anicoin_rp10',
    source_ref=:'source_ref'
WHERE singleton
  AND runtime_role='$RUNTIME_ROLE'
  AND api_login_role='$API_DB_USER';
SQL

chmod 600 "$ENV_FILE"
log "BERHASIL: denomination x100, presisi x100, API, health, dan 7 RPC preflight lulus."
[ -z "${DB_BACKUP:-}" ] || log "Backup database: $DB_BACKUP"
log "Backup API lama: $API_BACKUP"
log "Rupiah, durasi sewa, tanggal lot, dan masa berlaku tidak diubah."
log "Migrasi 032/033 dijalankan hanya bila metadata menunjukkan masih perlu; conversion 034 selalu satu kali, restart PostgreSQL, Legacy API, relay, Supabase, atau Cloudflare Worker."
