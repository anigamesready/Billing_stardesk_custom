#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB064: per-session Remote Coin usage history.
# Read-only audit by default. Applies one function migration only; no API restart.
TAG="[STAR-DESK-DB064-COIN-USAGE]"
REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="5d06c0d59d6ed0f2eb8bd4707780db3b1109cdea"
MIGRATION_BLOB="34ef8cae3581018f5a3d7f9218def0a05399b70b"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
API_DIR="$APP_DIR/server"
API_FILE="$API_DIR/server.mjs"
ENV_FILE="$API_DIR/.env"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
MODE="${1:---audit}"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/db064-coin-usage"
TMP_DIR=""

log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
cleanup(){ [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT INT TERM

case "$MODE" in --audit|--apply) ;; *) die "Gunakan --audit atau --apply." ;; esac
[ "$#" -le 1 ] || die "Satu mode saja."
[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/sv" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_isready pg_dump pg_restore node curl sha1sum sha256sum sv grep date mkdir cp chmod mktemp rm readlink seq awk wc tr; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API/.env tidak ditemukan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die "PORT harus tepat satu kali."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API bukan port 8789."
if grep -q '^ANI_BIND=' "$ENV_FILE"; then grep -qx 'ANI_BIND=127.0.0.1' "$ENV_FILE" || die "API bukan loopback."; fi
export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API harus aktif."
node --check "$API_FILE" || die "Syntax API lokal gagal."
ROUTE_COUNT="$(grep -Fc 'androiddb_v0_remote_coin_history:' "$API_FILE" || true)"
[ "$ROUTE_COUNT" = "1" ] || die "Route Remote coin history di API lokal tidak tepat satu kali."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath,expectedDb,expectedUser]=process.argv.slice(2);
const entries=readFileSync(envPath,"utf8").split(/\r?\n/).filter(line=>/^\s*(?:export\s+)?DATABASE_URL\s*=/.test(line));
if(entries.length!==1)process.exit(2);
const raw=entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/,"").trim().replace(/^(['"])(.*)\1$/,"$2");
try{
 const url=new URL(raw),db=decodeURIComponent(url.pathname.replace(/^\/+/,'')),user=decodeURIComponent(url.username);
 const host=url.hostname.toLowerCase(),localHost=["127.0.0.1","localhost","::1"].includes(host),localPort=!url.port||url.port==="5432";
 process.stdout.write(db===expectedDb&&user===expectedUser&&localHost&&localPort?"t":"f");
}catch{process.stdout.write("f");}
NODE
)" || die "DATABASE_URL tidak dapat diverifikasi."
[ "$DB_URL_OK" = "t" ] || die "DATABASE_URL bukan DB lokal stardesk_custom_v0."

for candidate in "$OS_DB_USER" postgres; do
 if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then PG_ADMIN_USER="$candidate"; break; fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."
PG_MAJOR="$(tr -d '\r\n ' < "$PGDATA/PG_VERSION")"
SERVER_VERSION_NUM="$(psql_admin -d postgres -Atqc "SHOW server_version_num")"
SERVER_MAJOR="$(printf '%s' "$SERVER_VERSION_NUM" | awk '{print substr($0,1,2)}')"
[ "$PG_MAJOR" = "$SERVER_MAJOR" ] || die "Major PostgreSQL tidak cocok."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] || die "Database tidak ditemukan."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Owner database bukan $DB_OWNER_ROLE."
ROLE_OK="$(psql_admin -d postgres -Atqc "SELECT (SELECT NOT rolsuper AND NOT rolcanlogin FROM pg_roles WHERE rolname='$DB_OWNER_ROLE') AND (SELECT NOT rolsuper AND NOT rolcanlogin FROM pg_roles WHERE rolname='$RUNTIME_ROLE') AND (SELECT NOT rolsuper AND rolcanlogin FROM pg_roles WHERE rolname='$API_DB_USER')")"
[ "$ROLE_OK" = "t" ] || die "Role database tidak sesuai."

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
EXPECTED_META="androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER"
[ "$META" = "$EXPECTED_META" ] || die "Baseline DB058–062 tidak cocok: $META."
COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Native Coin harus scale=1 dan Rp10/Coin."

DB063_CHECK="$(psql_admin -d "$DB_NAME" -Atqc "
 SELECT to_regclass('androiddb_v0.coin_expiry_policy') IS NOT NULL
   AND obj_description('api.androiddb_v0_remote_coin_expiry_policy(text)'::regprocedure,'pg_proc')='STAR_DESK_COIN_EXPIRY_POLICY_REMOTE_READ_063'
   AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_remote_coin_expiry_policy(text)','EXECUTE')
 ")"
[ "$DB063_CHECK" = "t" ] || die "DB063 nominal Coin expiry baseline belum lengkap."

REQUIRED_OBJECTS="$(psql_admin -d "$DB_NAME" -Atqc "
 SELECT to_regclass('androiddb_v0.coin_rental_sessions') IS NOT NULL
    AND to_regclass('androiddb_v0.coin_session_billing_events') IS NOT NULL
    AND to_regclass('androiddb_v0.coin_unit_config') IS NOT NULL
    AND to_regprocedure('private.androiddb_v0_get_client(text)') IS NOT NULL
    AND to_regprocedure('api.androiddb_v0_remote_coin_history(text,integer)') IS NOT NULL
    AND EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='androiddb_v0' AND table_name='coin_rental_sessions' AND column_name='debited_coin_units')
    AND EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='androiddb_v0' AND table_name='coin_rental_sessions' AND column_name='connected_at')
    AND EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='androiddb_v0' AND table_name='coin_rental_sessions' AND column_name='ended_at')
    AND EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='androiddb_v0' AND table_name='coin_rental_sessions' AND column_name='termination_status')
 ")"
[ "$REQUIRED_OBJECTS" = "t" ] || die "DB064 required source objects/columns are incomplete."

DB064_MARKER="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coalesce(obj_description('api.androiddb_v0_remote_coin_history(text,integer)'::regprocedure,'pg_proc'),'')")"
if [ "$DB064_MARKER" = "STAR_DESK_REMOTE_COIN_USAGE_HISTORY_064" ]; then
 DB064_PRIVS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_remote_coin_history(text,integer)','EXECUTE') AND has_function_privilege('$API_DB_USER','api.androiddb_v0_remote_coin_history(text,integer)','EXECUTE')")"
 [ "$DB064_PRIVS" = "t" ] || die "DB064 marker ada tetapi privilege RPC belum lengkap."
 DB064_STATE="APPLIED"
elif [ -z "$DB064_MARKER" ]; then
 DB064_STATE="READY"
else
 die "RPC history memiliki marker tidak dikenal: $DB064_MARKER."
fi

COUNTS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT (SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status='connected'),(SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status='requested' AND request_expires_at>clock_timestamp()),(SELECT count(*) FROM androiddb_v0.agent_stop_commands WHERE status='pending')")"
IFS='|' read -r CONNECTED REQUESTED PENDING_STOP <<EOF_COUNTS
$COUNTS
EOF_COUNTS

log "DB=$DB_NAME; metadata=$META; Coin=$COIN_CONFIG; DB063=APPLIED; DB064=$DB064_STATE"
log "CONNECTED=$CONNECTED REQUESTED=$REQUESTED PENDING_STOP=$PENDING_STOP; API route already exists; API will not be restarted."

if [ "$MODE" = "--audit" ]; then
 log "AUDIT-ONLY selesai. Tidak ada database/API/session yang diubah."
 exit 0
fi

[ "$CONNECTED" = "0" ] || die "CONNECTED=$CONNECTED; DB064 apply ditahan."
[ "$REQUESTED" = "0" ] || die "REQUESTED=$REQUESTED; DB064 apply ditahan."
[ "$PENDING_STOP" = "0" ] || die "PENDING_STOP=$PENDING_STOP; DB064 apply ditahan."
[ "$DB064_STATE" = "READY" ] || { log "DB064 sudah APPLIED; tidak ada SQL dijalankan."; exit 0; }

TMP_DIR="$(mktemp -d "$PREFIX/tmp/db064-coin-usage.XXXXXX")"
MIGRATION="$TMP_DIR/064_remote_coin_session_usage_history.sql"
curl -4 --fail --silent --show-error --location "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/backend/android-db/migrations/064_remote_coin_session_usage_history.sql" -o "$MIGRATION"
[ -s "$MIGRATION" ] || die "Migration kosong."
SIZE="$(wc -c < "$MIGRATION" | tr -d '[:space:]')"
ACTUAL_BLOB="$( { printf 'blob %s\0' "$SIZE"; cat "$MIGRATION"; } | sha1sum | awk '{print $1}')"
[ "$ACTUAL_BLOB" = "$MIGRATION_BLOB" ] || die "Git blob SHA migration tidak cocok."
grep -q "STAR_DESK_REMOTE_COIN_USAGE_HISTORY_064" "$MIGRATION" || die "Marker DB064 tidak ditemukan."
grep -q "termination_status='confirmed'" "$MIGRATION" || die "Guard Agent-confirmed STOP tidak ditemukan."

printf '%s\n' "DB064 hanya menambahkan total Coin per sesi selesai ke payload riwayat Remote."
printf '%s\n' "Tidak mengubah billing tick, potong Coin, FIFO, lot, wallet, ledger, tarif, expiry, atau timer."
printf '%s\n' "Session baru tampil hanya sesudah Agent mengonfirmasi STOP. API 8789 tidak direstart."
printf '%s\n' "Ketik APPLY-DB064-COIN-USAGE untuk membuat backup dan menerapkan satu migrasi:"
IFS= read -r CONFIRMATION </dev/tty
[ "$CONFIRMATION" = "APPLY-DB064-COIN-USAGE" ] || die "Konfirmasi tidak cocok."

mkdir -p "$BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-db064.$STAMP.dump"
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup tidak valid."
chmod 600 "$DB_BACKUP"
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
chmod 600 "$DB_BACKUP.sha256"
log "Backup terverifikasi: $DB_BACKUP"
log "Menerapkan hanya DB064."
psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION"

POSTFLIGHT="$(psql_admin -d "$DB_NAME" -Atqc "
 SELECT obj_description('api.androiddb_v0_remote_coin_history(text,integer)'::regprocedure,'pg_proc')='STAR_DESK_REMOTE_COIN_USAGE_HISTORY_064'
    AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_remote_coin_history(text,integer)','EXECUTE')
    AND has_function_privilege('$API_DB_USER','api.androiddb_v0_remote_coin_history(text,integer)','EXECUTE')
    AND (SELECT coin_scale=1 AND coin_price_rupiah=10 FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)
 ")"
[ "$POSTFLIGHT" = "t" ] || die "DB064 postflight gagal. Backup tersedia di $DB_BACKUP."
log "DB064 POSTFLIGHT PASS. API 8789 tidak direstart. Backup: $DB_BACKUP"
