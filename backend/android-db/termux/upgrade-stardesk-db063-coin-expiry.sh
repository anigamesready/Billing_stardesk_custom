#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB063: Owner-editable nominal Coin expiry policy.
# Additive only. Does not replay DB058-062 or rewrite existing Coin/rental data.
TAG="[STAR-DESK-DB063-COIN-EXPIRY]"
REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="d9273adc2d04d7defde7373d5220665405c81315"
MIGRATION_BLOB="f8e15e914f0ee20b46f20c6659c73eba44c611bd"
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
MODE="$*"
[ -n "$MODE" ] || MODE="--audit"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/db063-coin-expiry"
TMP_DIR=""

log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
cleanup(){ [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT INT TERM

case "$MODE" in --audit|--apply|--activate-api) ;; *) die "Gunakan --audit, --apply, atau --activate-api." ;; esac
[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/sv" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_isready pg_dump pg_restore node curl sha1sum sha256sum sv grep date mkdir cp mv chmod mktemp rm readlink seq awk wc tr; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API/.env tidak ditemukan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die "PORT harus tepat satu kali."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API bukan port 8789."
if grep -q '^ANI_BIND=' "$ENV_FILE"; then grep -qx 'ANI_BIND=127.0.0.1' "$ENV_FILE" || die "API bukan loopback."; fi
export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API harus aktif."
node --check "$API_FILE" || die "Syntax API lokal gagal."

wait_health(){
  local attempt body
  for attempt in $(seq 1 12); do
    body="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
    if printf '%s' "$body" | grep -q '"api":"online"' &&
       printf '%s' "$body" | grep -q '"database":"online"' &&
       "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then printf '%s' "$body"; return 0; fi
    sleep 1
  done
  return 1
}
wait_health >/dev/null || die "Health API/database tidak online."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath,expectedDb,expectedUser]=process.argv.slice(2);
const entries=readFileSync(envPath,"utf8").split(/\r?\n/).filter(line=>/^\s*(?:export\s+)?DATABASE_URL\s*=/.test(line));
if(entries.length!==1)process.exit(2);
const raw=entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/,"").trim().replace(/^(['"])(.*)\1$/,"$2");
try{
 const url=new URL(raw), db=decodeURIComponent(url.pathname.replace(/^\/+/,"")), user=decodeURIComponent(url.username);
 const host=url.hostname.toLowerCase(), localHost=["127.0.0.1","localhost","::1"].includes(host), localPort=!url.port||url.port==="5432";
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
[ "$META" = "$EXPECTED_META" ] || die "Baseline DB058-062 tidak cocok: $META."
COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs native harus scale=1 dan Rp10/Coin."

BASELINE_OK="$(psql_admin -d "$DB_NAME" -Atqc "
 SELECT to_regprocedure('api.androiddb_v0_admin_delete_rental(text,uuid)') IS NOT NULL
    AND to_regprocedure('api.androiddb_v0_partner_public_register_client(text,text,text,text)') IS NOT NULL
    AND to_regprocedure('api.androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric)') IS NOT NULL
    AND to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NOT NULL
    AND position('REMOTE_PC_INVENTORY_060' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0
    AND position('PARTNER_COMMISSION_RATE_062' IN coalesce(obj_description(to_regprocedure('private.androiddb_v0_partner_commission_on_topup()')::oid,'pg_proc'),''))>0
")"
[ "$BASELINE_OK" = "t" ] || die "DB058–DB062 baseline tidak lengkap."

DB063_OBJECT_COUNT="$(psql_admin -d "$DB_NAME" -Atqc "
 SELECT (to_regclass('androiddb_v0.coin_expiry_policy') IS NOT NULL)::int
      + (to_regprocedure('api.androiddb_v0_admin_coin_expiry_policy_get(text)') IS NOT NULL)::int
      + (to_regprocedure('api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)') IS NOT NULL)::int
      + (to_regprocedure('api.androiddb_v0_remote_coin_expiry_policy(text)') IS NOT NULL)::int
      + (CASE WHEN to_regprocedure('api.androiddb_v0_remote_coin_create_topup(text,bigint,text)') IS NOT NULL
          AND obj_description(to_regprocedure('api.androiddb_v0_remote_coin_create_topup(text,bigint,text)')::oid,'pg_proc')='STAR_DESK_COIN_EXPIRY_POLICY_TOPUP_063' THEN 1 ELSE 0 END)
")"
if [ "$DB063_OBJECT_COUNT" = "5" ]; then
 DB063_CHECK="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT EXISTS(SELECT 1 FROM androiddb_v0.coin_expiry_policy WHERE singleton IS TRUE AND day_5000=3 AND day_10000=5 AND day_20000=7 AND day_30000=15 AND day_40000=21 AND day_over_40000=28 AND max_days=28)
   AND obj_description('api.androiddb_v0_admin_coin_expiry_policy_get(text)'::regprocedure,'pg_proc')='STAR_DESK_COIN_EXPIRY_POLICY_ADMIN_GET_063'
   AND obj_description('api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)'::regprocedure,'pg_proc')='STAR_DESK_COIN_EXPIRY_POLICY_ADMIN_SET_063'
   AND obj_description('api.androiddb_v0_remote_coin_expiry_policy(text)'::regprocedure,'pg_proc')='STAR_DESK_COIN_EXPIRY_POLICY_REMOTE_READ_063'
   AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_admin_coin_expiry_policy_get(text)','EXECUTE')
   AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_admin_coin_expiry_policy_set(text,integer,integer,integer,integer,integer,integer)','EXECUTE')
   AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_remote_coin_expiry_policy(text)','EXECUTE')
   AND NOT has_table_privilege('$RUNTIME_ROLE','androiddb_v0.coin_expiry_policy','SELECT')
 ")"
 [ "$DB063_CHECK" = "t" ] || die "DB063 postflight/default tidak lengkap."
 DB063_STATE="APPLIED"
elif [ "$DB063_OBJECT_COUNT" = "0" ]; then
 DB063_STATE="READY"
else
 die "DB063 terpasang parsial ($DB063_OBJECT_COUNT/5). Tidak dioverwrite."
fi

COUNTS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT (SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status='connected'),(SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status='requested' AND request_expires_at>clock_timestamp()),(SELECT count(*) FROM androiddb_v0.agent_stop_commands WHERE status='pending')")"
IFS='|' read -r CONNECTED REQUESTED PENDING_STOP <<EOF_COUNTS
$COUNTS
EOF_COUNTS

API_ROUTE_STATE="$(node --input-type=module - "$API_FILE" <<'NODE'
import {readFileSync} from "node:fs";
const source=readFileSync(process.argv[2],"utf8");
const keys=["androiddb_v0_admin_coin_expiry_policy_get:","androiddb_v0_admin_coin_expiry_policy_set:","androiddb_v0_remote_coin_expiry_policy:"];
const counts=keys.map(k=>source.split(k).length-1);
if(counts.every(n=>n===1))process.stdout.write("READY");
else if(counts.every(n=>n===0))process.stdout.write("MISSING");
else process.stdout.write("PARTIAL");
NODE
)"
[ "$API_ROUTE_STATE" != "PARTIAL" ] || die "API DB063 routes parsial/duplikat."

log "DB=$DB_NAME; metadata=$META; Coin=$COIN_CONFIG; DB063=$DB063_STATE; API routes=$API_ROUTE_STATE"
log "CONNECTED=$CONNECTED REQUESTED=$REQUESTED PENDING_STOP=$PENDING_STOP"

if [ "$MODE" = "--audit" ]; then log "AUDIT-ONLY selesai. Tidak ada database/API/session yang diubah."; exit 0; fi
require_idle(){
 [ "$CONNECTED" = "0" ] || die "CONNECTED=$CONNECTED; DB063 ditahan."
 [ "$REQUESTED" = "0" ] || die "REQUESTED=$REQUESTED; DB063 ditahan."
 [ "$PENDING_STOP" = "0" ] || die "PENDING_STOP=$PENDING_STOP; DB063 ditahan."
}
TMP_DIR="$(mktemp -d "$PREFIX/tmp/db063-coin-expiry.XXXXXX")"

if [ "$MODE" = "--apply" ]; then
 require_idle
 [ "$DB063_STATE" = "READY" ] || { log "DB063 sudah APPLIED; tidak ada SQL dijalankan."; exit 0; }
 MIGRATION="$TMP_DIR/063_coin_expiry_policy_settings.sql"
 curl -4 --fail --silent --show-error --location "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/backend/android-db/migrations/063_coin_expiry_policy_settings.sql" -o "$MIGRATION"
 [ -s "$MIGRATION" ] || die "Migration kosong."
 SIZE="$(wc -c < "$MIGRATION" | tr -d '[:space:]')"
 ACTUAL_BLOB="$( { printf 'blob %s\0' "$SIZE"; cat "$MIGRATION"; } | sha1sum | awk '{print $1}')"
 [ "$ACTUAL_BLOB" = "$MIGRATION_BLOB" ] || die "Git blob SHA migration tidak cocok."
 grep -q "STAR_DESK_COIN_EXPIRY_POLICY_TOPUP_063" "$MIGRATION" || die "Marker DB063 tidak ditemukan."
 printf '%s\n' "DB063 hanya mengubah expiry top-up baru; Rp10 tetap 1 Coin."
 printf '%s\n' "Order, lot, wallet, ledger dan session existing tidak ditulis ulang."
 printf '%s\n' "Ketik APPLY-DB063-COIN-EXPIRY untuk backup dan apply:"
 IFS= read -r CONFIRMATION </dev/tty
 [ "$CONFIRMATION" = "APPLY-DB063-COIN-EXPIRY" ] || die "Konfirmasi tidak cocok."
 mkdir -p "$APP_DIR/backups/db063-coin-expiry"
 DB_BACKUP="$APP_DIR/backups/db063-coin-expiry/stardesk_custom_v0.before-db063.$STAMP.dump"
 pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" --format=custom --no-owner --no-acl --file="$DB_BACKUP"
 [ -s "$DB_BACKUP" ] || die "Backup kosong."
 pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup tidak valid."
 chmod 600 "$DB_BACKUP"
 sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
 chmod 600 "$DB_BACKUP.sha256"
 log "Menerapkan hanya DB063."
 psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION"
 POSTFLIGHT="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT EXISTS(SELECT 1 FROM androiddb_v0.coin_expiry_policy WHERE singleton IS TRUE AND day_5000=3 AND day_10000=5 AND day_20000=7 AND day_30000=15 AND day_40000=21 AND day_over_40000=28 AND max_days=28)
   AND obj_description('api.androiddb_v0_remote_coin_create_topup(text,bigint,text)'::regprocedure,'pg_proc')='STAR_DESK_COIN_EXPIRY_POLICY_TOPUP_063'
   AND obj_description('api.androiddb_v0_remote_coin_expiry_policy(text)'::regprocedure,'pg_proc')='STAR_DESK_COIN_EXPIRY_POLICY_REMOTE_READ_063'
   AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_remote_coin_expiry_policy(text)','EXECUTE')
   AND NOT has_table_privilege('$RUNTIME_ROLE','androiddb_v0.coin_expiry_policy','SELECT')
 ")"
 [ "$POSTFLIGHT" = "t" ] || die "DB063 postflight gagal; backup: $DB_BACKUP"
 log "DB063 POSTFLIGHT PASS. Backup: $DB_BACKUP. API belum direstart."
 exit 0
fi

if [ "$MODE" = "--activate-api" ]; then
 require_idle
 [ "$DB063_STATE" = "APPLIED" ] || die "DB063 belum terpasang."
 [ "$API_ROUTE_STATE" != "READY" ] || { log "Tiga route RPC DB063 sudah ada. API tidak direstart."; exit 0; }
 API_BACKUP_DIR="$APP_DIR/backups/api-db063"
 mkdir -p "$API_BACKUP_DIR"
 API_BACKUP="$API_BACKUP_DIR/server.mjs.before-db063.$STAMP"
 cp -p "$API_FILE" "$API_BACKUP"
 chmod 600 "$API_BACKUP"
 node --input-type=module - "$API_FILE" <<'NODE'
import {readFileSync,writeFileSync} from "node:fs";
const file=process.argv[2]; let source=readFileSync(file,"utf8");
const routes=[
'  androiddb_v0_admin_coin_expiry_policy_get: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_coin_expiry_policy_get($1::text) AS result", args: [] },',
'  androiddb_v0_admin_coin_expiry_policy_set: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_coin_expiry_policy_set($1::text,$2::integer,$3::integer,$4::integer,$5::integer,$6::integer,$7::integer) AS result", args: ["p_day_5000","p_day_10000","p_day_20000","p_day_30000","p_day_40000","p_day_over_40000"] },',
'  androiddb_v0_remote_coin_expiry_policy: { auth: "remote_client", sql: "SELECT api.androiddb_v0_remote_coin_expiry_policy($1::text) AS result", args: [] },'
];
const keys=["androiddb_v0_admin_coin_expiry_policy_get:","androiddb_v0_admin_coin_expiry_policy_set:","androiddb_v0_remote_coin_expiry_policy:"];
const counts=keys.map(k=>source.split(k).length-1);
if(counts.every(n=>n===1)){console.log("Routes already present.");process.exit(0);}
if(counts.some(n=>n!==0))throw new Error("DB063 routes partial/duplicate.");
const anchor='  androiddb_v0_admin_dashboard: { auth: "admin", sql: "SELECT api.androiddb_v0_coin_response_metadata(api.androiddb_v0_admin_dashboard($1::text,$2::integer)) AS result", args: ["p_limit"] },';
if(source.split(anchor).length!==2)throw new Error("Admin dashboard RPC insertion anchor not unique.");
source=source.replace(anchor,anchor+"\n"+routes.join("\n"));
writeFileSync(file,source,"utf8");
console.log("Inserted three DB063 routes.");
NODE
 if ! node --check "$API_FILE"; then cp -p "$API_BACKUP" "$API_FILE"; die "Syntax API gagal; API lama dipulihkan."; fi
 for route in androiddb_v0_admin_coin_expiry_policy_get androiddb_v0_admin_coin_expiry_policy_set androiddb_v0_remote_coin_expiry_policy; do
  if [ "$(grep -Fc "$route:" "$API_FILE")" != "1" ]; then cp -p "$API_BACKUP" "$API_FILE"; die "Route $route gagal; API dipulihkan."; fi
 done
 "$PREFIX/bin/sv" restart "$SERVICE_NAME"
 if ! wait_health >/dev/null; then
  cp -p "$API_BACKUP" "$API_FILE"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" || true
  wait_health >/dev/null || true
  die "Health gagal; API lama dipulihkan dari $API_BACKUP."
 fi
 log "API DB063 aktif; hanya service API 8789 direstart. Backup API: $API_BACKUP"
 exit 0
fi
