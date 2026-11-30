#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom one-copy DB installer/upgrader.
# Fixed scope: stardesk_custom_v0 + API 8789 + stardesk-custom-v0-api only.
# Never starts/stops PostgreSQL; never touches the legacy Ani Games DB/API 8788 or relay.

[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/pkg" ] || { echo "STOP: khusus Termux Android." >&2; exit 1; }
[ -r /dev/tty ] || { echo "STOP: jalankan dari terminal interaktif Termux." >&2; exit 1; }
[ -n "$ANI_STARDESK_SOURCE_REF" ] || { echo "STOP: isi ANI_STARDESK_SOURCE_REF dengan SHA commit 40 karakter." >&2; exit 1; }
[[ "$ANI_STARDESK_SOURCE_REF" =~ ^[0-9a-f]{40}$ ]] || { echo "STOP: source ref wajib SHA lowercase 40 karakter." >&2; exit 1; }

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
TMP_DIR=""
DB_BACKUP=""
API_BACKUP=""
SERVICE_WAS_RUNNING=0
SERVICE_STOPPED=0
API_REPLACED=0
SUCCESS=0

log(){ printf '[STAR-DESK-038] %s\n' "$*"; }
die(){ printf '[STAR-DESK-038] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

restore_api(){
  if [ "$API_REPLACED" = "1" ] && [ -n "$API_BACKUP" ] && [ -s "$API_BACKUP" ]; then
    cp -p "$API_BACKUP" "$SERVER_DIR/server.mjs" || true
    chmod 600 "$SERVER_DIR/server.mjs" 2>/dev/null || true
    API_REPLACED=0
    log "Source API sebelumnya dipulihkan."
  fi
}
restart_old_service(){
  if [ "$SERVICE_STOPPED" = "1" ] && [ "$SERVICE_WAS_RUNNING" = "1" ]; then
    "$PREFIX/bin/sv" up "$SERVICE_NAME" >/dev/null 2>&1 || true
    SERVICE_STOPPED=0
  fi
}
cleanup(){
  rc=$?
  if [ "$SUCCESS" != "1" ]; then
    restore_api
    restart_old_service
    [ -z "$DB_BACKUP" ] || log "Backup DB untuk pemulihan manual: $DB_BACKUP"
  fi
  [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"
  return "$rc"
}
trap cleanup EXIT

for bin in psql pg_dump pg_restore pg_isready node npm curl tar sha256sum readlink date mkdir cp chmod grep cut awk sv find tr seq; do
  command -v "$bin" >/dev/null 2>&1 || die "Program Termux belum tersedia: $bin"
done
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux existing tidak ditemukan. Installer tidak menjalankan initdb."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap; installer tidak akan menyalakan/restart PostgreSQL."
NODE_MAJOR="$(node -p 'Number(process.versions.node.split(".")[0])')"
[ "$NODE_MAJOR" -ge 20 ] || die "Node.js 20+ diperlukan."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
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
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "PostgreSQL merespons dari cluster yang berbeda."
CLUSTER_MAJOR="$(tr -d '[:space:]' < "$PGDATA/PG_VERSION")"
SERVER_MAJOR="$(psql_admin -d postgres -Atqc "SELECT current_setting('server_version_num')::int / 10000")"
[ "$CLUSTER_MAJOR" = "$SERVER_MAJOR" ] || die "Major version PostgreSQL berbeda (data=$CLUSTER_MAJOR server=$SERVER_MAJOR)."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-v038.XXXXXX")"
ARCHIVE="$TMP_DIR/source.tar.gz"
log "Mengambil source immutable $ANI_STARDESK_SOURCE_REF..."
curl --fail --location --retry 2 --silent --show-error \
  "https://codeload.github.com/anigamesready/Billing_stardesk_custom/tar.gz/$ANI_STARDESK_SOURCE_REF" \
  -o "$ARCHIVE"
tar -tzf "$ARCHIVE" >/dev/null || die "Arsip source tidak valid."
tar -xzf "$ARCHIVE" -C "$TMP_DIR"
SOURCE_ROOT="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -print -quit)"
[ -n "$SOURCE_ROOT" ] || die "Arsip source kosong."

for file in \
  backend/android-db/server/server.mjs \
  backend/android-db/termux/install-stardesk-custom-v0.sh \
  backend/android-db/migrations/032_stardesk_host_state_recovery.sql \
  backend/android-db/migrations/033_remote_session_reservation_recovery.sql \
  backend/android-db/migrations/034_anicoin_rp10.sql \
  backend/android-db/migrations/035_admin_unified_agent_tariff.sql \
  backend/android-db/migrations/036_native_coin_rp10.sql \
  backend/android-db/migrations/037_reseller_admin_reporting.sql \
  backend/android-db/migrations/038_partner_admin_reporting.sql; do
  [ -s "$SOURCE_ROOT/$file" ] || die "Source atau migration wajib hilang: $file"
done
NEW_SERVER="$SOURCE_ROOT/backend/android-db/server/server.mjs"
node --check "$NEW_SERVER" || die "Syntax API kandidat tidak valid."
for route in \
  create_reseller \
  dashboard_billing_user \
  dashboard_billing_users \
  androiddb_v0_admin_reseller_profiles \
  androiddb_v0_admin_reseller_update_policy \
  androiddb_v0_admin_reseller_review_stock_order \
  androiddb_v0_admin_reseller_claims \
  androiddb_v0_admin_reseller_claim_action \
  androiddb_v0_admin_reseller_stock_orders \
  androiddb_v0_reseller_context \
  androiddb_v0_reseller_create_member \
  androiddb_v0_reseller_members \
  androiddb_v0_reseller_create_stock_order \
  androiddb_v0_reseller_sell_coin \
  androiddb_v0_reseller_claim_create \
  androiddb_v0_reseller_history \
  androiddb_v0_admin_reporting_summary \
  androiddb_v0_admin_reporting_rows \
  androiddb_v0_admin_report_export_audit \
  androiddb_v0_admin_partner_create \
  androiddb_v0_admin_partner_account \
  androiddb_v0_admin_partner_update \
  androiddb_v0_admin_partner_profiles \
  androiddb_v0_admin_partner_registrations \
  androiddb_v0_admin_partner_registration_review \
  androiddb_v0_admin_partner_claims \
  androiddb_v0_admin_partner_claim_action \
  androiddb_v0_admin_partner_reporting_summary \
  androiddb_v0_admin_partner_reporting_rows \
  androiddb_v0_partner_register_client \
  androiddb_v0_partner_registrations \
  androiddb_v0_partner_members \
  androiddb_v0_partner_context \
  androiddb_v0_partner_claim_create \
  androiddb_v0_partner_history; do
  grep -q "$route:" "$NEW_SERVER" || die "API allowlist tidak memiliki route $route."
done
grep -q 'if (name === "billing_login")' "$NEW_SERVER" || die "Handler login Billing Control/Reseller hilang."
grep -q 'billing_refresh_session' "$NEW_SERVER" || die "Handler refresh token Billing Control/Reseller hilang."

DB_EXISTS="$(psql_admin -d postgres -Atqc "SELECT 1 FROM pg_database WHERE datname='stardesk_custom_v0'")"
if [ "$DB_EXISTS" != "1" ]; then
  log "Database belum ada; memeriksa konflik instalasi parsial..."
  for role in "$DB_OWNER_ROLE" "$RUNTIME_ROLE" "$API_DB_USER"; do
    role_exists="$(psql_admin -d postgres -Atqc "SELECT 1 FROM pg_roles WHERE rolname='$role'")"
    [ "$role_exists" != "1" ] || die "Role $role sudah ada tetapi DB belum ada. Audit manual diperlukan."
  done
  [ ! -e "$APP_DIR" ] || die "Folder StarDesk sudah ada tetapi DB belum ada. Tidak ditimpa."
  [ ! -e "$SERVICE_DIR" ] || die "Service StarDesk sudah ada tetapi DB belum ada. Tidak ditimpa."
  if (echo >"/dev/tcp/127.0.0.1/$API_PORT") >/dev/null 2>&1; then
    die "Port API 8789 sedang dipakai proses lain."
  fi
  log "Memasang baseline 000–031 menggunakan installer resmi StarDesk yang sudah diaudit..."
  ANI_STARDESK_SOURCE_REF="$ANI_STARDESK_SOURCE_REF" bash "$SOURCE_ROOT/backend/android-db/termux/install-stardesk-custom-v0.sh"
  DB_EXISTS="$(psql_admin -d postgres -Atqc "SELECT 1 FROM pg_database WHERE datname='stardesk_custom_v0'")"
  [ "$DB_EXISTS" = "1" ] || die "Baseline installer tidak menghasilkan database StarDesk."
fi

[ -d "$APP_DIR" ] && [ -s "$ENV_FILE" ] && [ -d "$SERVICE_DIR" ] || die "DB ada tetapi folder/.env/service StarDesk tidak lengkap."
for role in "$DB_OWNER_ROLE" "$RUNTIME_ROLE" "$API_DB_USER"; do
  role_exists="$(psql_admin -d postgres -Atqc "SELECT 1 FROM pg_roles WHERE rolname='$role'")"
  [ "$role_exists" = "1" ] || die "Role wajib $role tidak ditemukan."
done
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='stardesk_custom_v0'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik role $DB_OWNER_ROLE."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  "androiddb_v0_031_stardesk_coin_sessions|$RUNTIME_ROLE|$API_DB_USER") CURRENT="031" ;;
  "androiddb_v0_032_stardesk_host_state_recovery|$RUNTIME_ROLE|$API_DB_USER") CURRENT="032" ;;
  "androiddb_v0_033_remote_session_reservation_recovery|$RUNTIME_ROLE|$API_DB_USER") CURRENT="033" ;;
  "androiddb_v0_034_anicoin_rp10|$RUNTIME_ROLE|$API_DB_USER") CURRENT="034" ;;
  "androiddb_v0_035_admin_unified_agent_tariff|$RUNTIME_ROLE|$API_DB_USER") CURRENT="035" ;;
  "androiddb_v0_036_coin_native_rp10|$RUNTIME_ROLE|$API_DB_USER") CURRENT="036" ;;
  "androiddb_v0_037_reseller_admin_reporting|$RUNTIME_ROLE|$API_DB_USER") CURRENT="037" ;;
  "androiddb_v0_038_partner_admin_reporting|$RUNTIME_ROLE|$API_DB_USER") CURRENT="038" ;;
  *) die "Schema marker tidak dikenal atau DB bukan target StarDesk: $META" ;;
esac

# Parse the existing private .env without executing/sourcing it.
node --input-type=module - "$ENV_FILE" <<'NODE'
import fs from "node:fs";
const p=process.argv[2];
const env=Object.fromEntries(fs.readFileSync(p,"utf8").split(/\r?\n/).filter(x=>x&&!x.trim().startsWith("#")).map(x=>{
  const i=x.indexOf("="); return i<0?[x,""]:[x.slice(0,i),x.slice(i+1)];
}));
const u=new URL(env.DATABASE_URL||"");
if (!["127.0.0.1","localhost","::1"].includes(u.hostname) ||
    (u.port||"5432")!=="5432" ||
    decodeURIComponent(u.pathname.slice(1))!=="stardesk_custom_v0" ||
    env.PORT!=="8789" || env.ANI_BIND!=="127.0.0.1") {
  throw new Error("STAR_DESK_API_ENV_TARGET_MISMATCH");
}
NODE

if [ "$CURRENT" = "031" ] || [ "$CURRENT" = "032" ] || [ "$CURRENT" = "033" ]; then
  COIN_SCALE="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
  [ "$COIN_SCALE" = "100" ] || die "Schema 031–033 harus coin_scale=100; ditemukan $COIN_SCALE."
elif [ "$CURRENT" = "034" ] || [ "$CURRENT" = "035" ]; then
  COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
  [ "$COIN_CONFIG" = "100|10" ] || die "Schema 034–035 harus coin_scale=100/Rp10; ditemukan $COIN_CONFIG."
else
  COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
  [ "$COIN_CONFIG" = "1|10" ] || die "Schema 036–038 harus coin_scale=1/Rp10; ditemukan $COIN_CONFIG."
fi

if [ "$CURRENT" != "036" ] && [ "$CURRENT" != "037" ] && [ "$CURRENT" != "038" ]; then
  ACTIVE_COIN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')")"
  [ "$ACTIVE_COIN" = "0" ] || die "Ada $ACTIVE_COIN sesi Coin aktif. Akhiri sesi sebelum migrasi native Coin 036."
fi

SERVICE_STATUS="$("$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 || true)"
case "$SERVICE_STATUS" in
  run:*) SERVICE_WAS_RUNNING=1 ;;
  down:*) SERVICE_WAS_RUNNING=0 ;;
  *) die "Status service API StarDesk tidak dikenal: $SERVICE_STATUS" ;;
esac
if [ "$SERVICE_WAS_RUNNING" = "1" ]; then
  curl --fail --silent --show-error --connect-timeout 2 --max-time 5 \
    "http://127.0.0.1:$API_PORT/health" >/dev/null || die "API StarDesk tidak sehat sebelum upgrade."
  "$PREFIX/bin/sv" down "$SERVICE_NAME" >/dev/null 2>&1 || die "Gagal menghentikan service API StarDesk secara terkontrol."
  SERVICE_STOPPED=1
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
API_BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$BACKUP_DIR" "$API_BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-038.$STAMP.dump"
API_BACKUP="$API_BACKUP_DIR/server.mjs.before-038.$STAMP"
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB gagal diverifikasi."
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
chmod 600 "$DB_BACKUP" "$DB_BACKUP.sha256"
cp -p "$SERVER_DIR/server.mjs" "$API_BACKUP"
chmod 600 "$API_BACKUP"

apply_migration(){
  file="$1"
  [ -s "$file" ] || die "File migration tidak ditemukan: $file"
  log "Menerapkan $(basename "$file")..."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$file"; } | psql_admin -d "$DB_NAME" >/dev/null
}
set_meta(){
  version="$1"
  psql_admin -d "$DB_NAME" -v schema_version="$version" -v source_ref="$ANI_STARDESK_SOURCE_REF" <<'SQL' >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version=:'schema_version',source_ref=:'source_ref'
WHERE singleton AND runtime_role='stardesk_v0_runtime'
  AND api_login_role='stardesk_v0_login';
SQL
  found="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton")"
  [ "$found" = "$version" ] || die "Metadata gagal diperbarui ke $version."
}

while [ "$CURRENT" != "038" ]; do
  case "$CURRENT" in
    031)
      apply_migration "$SOURCE_ROOT/backend/android-db/migrations/032_stardesk_host_state_recovery.sql"
      set_meta "androiddb_v0_032_stardesk_host_state_recovery"
      CURRENT="032"
      ;;
    032)
      apply_migration "$SOURCE_ROOT/backend/android-db/migrations/033_remote_session_reservation_recovery.sql"
      set_meta "androiddb_v0_033_remote_session_reservation_recovery"
      CURRENT="033"
      ;;
    033)
      apply_migration "$SOURCE_ROOT/backend/android-db/migrations/034_anicoin_rp10.sql"
      set_meta "androiddb_v0_034_anicoin_rp10"
      CURRENT="034"
      ;;
    034)
      apply_migration "$SOURCE_ROOT/backend/android-db/migrations/035_admin_unified_agent_tariff.sql"
      set_meta "androiddb_v0_035_admin_unified_agent_tariff"
      CURRENT="035"
      ;;
    035)
      apply_migration "$SOURCE_ROOT/backend/android-db/migrations/036_native_coin_rp10.sql"
      CURRENT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT CASE WHEN schema_version='androiddb_v0_036_coin_native_rp10' THEN '036' ELSE 'INVALID' END FROM private.stardesk_custom_install_meta WHERE singleton")"
      [ "$CURRENT" = "036" ] || die "Migration 036 tidak mengubah schema marker dengan benar."
      ;;
    036)
      apply_migration "$SOURCE_ROOT/backend/android-db/migrations/037_reseller_admin_reporting.sql"
      CURRENT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT CASE WHEN schema_version='androiddb_v0_037_reseller_admin_reporting' THEN '037' ELSE 'INVALID' END FROM private.stardesk_custom_install_meta WHERE singleton")"
      [ "$CURRENT" = "037" ] || die "Migration 037 tidak mengubah schema marker dengan benar."
      ;;
    037)
      apply_migration "$SOURCE_ROOT/backend/android-db/migrations/038_partner_admin_reporting.sql"
      CURRENT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT CASE WHEN schema_version='androiddb_v0_038_partner_admin_reporting' THEN '038' ELSE 'INVALID' END FROM private.stardesk_custom_install_meta WHERE singleton")"
      [ "$CURRENT" = "038" ] || die "Migration 038 tidak mengubah schema marker dengan benar."
      ;;
    *) die "Schema marker tidak dapat dilanjutkan: $CURRENT" ;;
  esac
done

# Record the exact immutable source commit after all migrations complete.
psql_admin -d "$DB_NAME" -v source_ref="$ANI_STARDESK_SOURCE_REF" <<'SQL' >/dev/null
UPDATE private.stardesk_custom_install_meta
SET source_ref=:'source_ref'
WHERE singleton AND schema_version='androiddb_v0_038_partner_admin_reporting';
SQL

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
 (SELECT schema_version='androiddb_v0_038_partner_admin_reporting' FROM private.stardesk_custom_install_meta WHERE singleton)
 AND (SELECT coin_scale=1 AND coin_price_rupiah=10 FROM androiddb_v0.coin_unit_config WHERE singleton)
 AND to_regclass('androiddb_v0.reseller_profiles') IS NOT NULL
 AND to_regclass('androiddb_v0.reseller_stock_wallets') IS NOT NULL
 AND to_regclass('androiddb_v0.reseller_stock_lots') IS NOT NULL
 AND to_regclass('androiddb_v0.reseller_sales') IS NOT NULL
 AND to_regclass('androiddb_v0.reseller_commission_ledger') IS NOT NULL
 AND to_regclass('androiddb_v0.reseller_claim_requests') IS NOT NULL
 AND to_regclass('androiddb_v0.report_export_audit') IS NOT NULL
 AND to_regclass('androiddb_v0.partner_profiles') IS NOT NULL
 AND to_regclass('androiddb_v0.partner_registration_requests') IS NOT NULL
 AND to_regclass('androiddb_v0.partner_member_attributions') IS NOT NULL
 AND to_regclass('androiddb_v0.partner_commission_ledger') IS NOT NULL
 AND to_regclass('androiddb_v0.partner_claim_requests') IS NOT NULL
 AND to_regprocedure('api.androiddb_v0_reseller_sell_coin(text,text,numeric,text)') IS NOT NULL
 AND to_regprocedure('api.androiddb_v0_admin_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)') IS NOT NULL
 AND to_regprocedure('api.androiddb_v0_admin_report_export_audit(text,text,timestamptz,timestamptz,jsonb,jsonb,text,text)') IS NOT NULL
 AND to_regprocedure('api.androiddb_v0_partner_context(text)') IS NOT NULL
 AND to_regprocedure('api.androiddb_v0_partner_register_client(text,text,text,text)') IS NOT NULL
 AND to_regprocedure('api.androiddb_v0_admin_partner_registration_review(text,uuid,text,text)') IS NOT NULL
 AND to_regprocedure('api.androiddb_v0_admin_partner_reporting_rows(text,text,timestamptz,timestamptz,integer,integer)') IS NOT NULL
 AND (SELECT relrowsecurity FROM pg_class WHERE oid='androiddb_v0.reseller_stock_wallets'::regclass)
 AND NOT has_table_privilege('stardesk_v0_runtime','androiddb_v0.reseller_stock_wallets','SELECT')
 AND NOT has_table_privilege('stardesk_v0_login','androiddb_v0.reseller_stock_wallets','SELECT')
 AND (SELECT relrowsecurity FROM pg_class WHERE oid='androiddb_v0.partner_registration_requests'::regclass)
 AND NOT has_table_privilege('stardesk_v0_runtime','androiddb_v0.partner_registration_requests','SELECT')
 AND NOT has_table_privilege('stardesk_v0_login','androiddb_v0.partner_commission_ledger','SELECT')
")"
[ "$POSTCHECK" = "t" ] || die "Post-check schema 038/Partner/RLS/native Coin gagal."

set -a
. "$ENV_FILE"
set +a
(cd "$SERVER_DIR" && node --input-type=module <<'NODE'
import pg from "pg";
const pool=new pg.Pool({connectionString:process.env.DATABASE_URL,max:1,connectionTimeoutMillis:5000});
try{
 // Keep the application login restricted to API RPC execution. Validate catalog
 // metadata only; schema/data/RLS integrity was already checked as local DB admin.
 const sql = "SELECT current_database() AS db,current_user AS login_role,"+
   "(SELECT rolcanlogin FROM pg_roles WHERE rolname=current_user) AS can_login,"+
   "to_regnamespace('androiddb_v0') IS NOT NULL AS coin_schema,"+
   "to_regprocedure('api.androiddb_v0_admin_dashboard(text,integer)') IS NOT NULL AS admin_rpc,"+
   "to_regprocedure('api.androiddb_v0_remote_login(text,text)') IS NOT NULL AS remote_rpc,"+
   "to_regprocedure('api.androiddb_v0_partner_context(text)') IS NOT NULL AS partner_rpc,"+
   "to_regprocedure('api.androiddb_v0_partner_register_client(text,text,text,text)') IS NOT NULL AS partner_register_rpc,"+
   "to_regprocedure('api.androiddb_v0_admin_partner_profiles(text)') IS NOT NULL AS partner_admin_rpc,"+
   "to_regprocedure('api.androiddb_v0_admin_partner_create(text,text,text)') IS NOT NULL AS partner_create_rpc,"+
   "to_regprocedure('api.androiddb_v0_admin_partner_reporting_summary(text,timestamptz,timestamptz)') IS NOT NULL AS partner_report_rpc";
 const r=await pool.query(sql);
 const x=r.rows[0];
 if(x.db!=="stardesk_custom_v0"||x.login_role!=="stardesk_v0_login"||x.can_login!==true||
    !x.coin_schema||!x.admin_rpc||!x.remote_rpc||!x.partner_rpc||
    !x.partner_register_rpc||!x.partner_admin_rpc||!x.partner_create_rpc||!x.partner_report_rpc)
   throw new Error("STAR_DESK_RUNTIME_DB_POSTCHECK_FAILED");
}finally{await pool.end();}
NODE
)

log "Memasang API RPC terbaru dari source commit yang sama..."
cp "$NEW_SERVER" "$SERVER_DIR/server.mjs"
chmod 600 "$SERVER_DIR/server.mjs"
API_REPLACED=1
node --check "$SERVER_DIR/server.mjs" || die "Syntax API baru gagal."
(cd "$SERVER_DIR" && npm run check) >/dev/null || die "npm run check gagal."

if [ "$SERVICE_WAS_RUNNING" = "1" ]; then
  "$PREFIX/bin/sv" up "$SERVICE_NAME" >/dev/null 2>&1 || die "Gagal memulai API StarDesk."
  SERVICE_STOPPED=0
  HEALTH_OK=0
  for n in $(seq 1 30); do
    if curl --fail --silent --connect-timeout 2 --max-time 5 \
      "http://127.0.0.1:$API_PORT/health" -o "$TMP_DIR/health.json" 2>/dev/null \
      && grep -q '"api":"online"' "$TMP_DIR/health.json" \
      && grep -q '"database":"online"' "$TMP_DIR/health.json"; then
      HEALTH_OK=1; break
    fi
    sleep 1
  done
  [ "$HEALTH_OK" = "1" ] || die "Health API/DB gagal setelah upgrade."

  node --input-type=module <<'NODE'
const base="http://127.0.0.1:8789/rest/v1/rpc/";
const routes=[
 "create_reseller","dashboard_billing_user","dashboard_billing_users",
 "androiddb_v0_admin_reseller_profiles","androiddb_v0_admin_reseller_update_policy",
 "androiddb_v0_admin_reseller_review_stock_order","androiddb_v0_admin_reseller_claims",
 "androiddb_v0_admin_reseller_claim_action","androiddb_v0_admin_reseller_stock_orders",
 "androiddb_v0_reseller_context","androiddb_v0_reseller_create_member",
 "androiddb_v0_reseller_members","androiddb_v0_reseller_create_stock_order",
 "androiddb_v0_reseller_sell_coin","androiddb_v0_reseller_claim_create",
 "androiddb_v0_reseller_history","androiddb_v0_admin_reporting_summary",
 "androiddb_v0_admin_reporting_rows","androiddb_v0_admin_report_export_audit",
  "androiddb_v0_admin_partner_create","androiddb_v0_admin_partner_account",
  "androiddb_v0_admin_partner_update","androiddb_v0_admin_partner_profiles",
  "androiddb_v0_admin_partner_registrations","androiddb_v0_admin_partner_registration_review",
  "androiddb_v0_admin_partner_claims","androiddb_v0_admin_partner_claim_action",
  "androiddb_v0_admin_partner_reporting_summary","androiddb_v0_admin_partner_reporting_rows",
  "androiddb_v0_partner_register_client","androiddb_v0_partner_registrations",
  "androiddb_v0_partner_members","androiddb_v0_partner_context",
  "androiddb_v0_partner_claim_create","androiddb_v0_partner_history"
];
for(const name of routes){
 const response=await fetch(base+name,{method:"POST",headers:{"content-type":"application/json"},body:"{}"});
 const body=await response.json().catch(()=>({}));
 if(response.status===404 && body.message==="RPC_NOT_ALLOWED") throw new Error("API_RPC_ROUTE_MISSING:"+name);
 if(response.status>=500) throw new Error("API_RPC_PREFLIGHT_5XX:"+name+":"+response.status);
 if(response.status!==401 && response.status!==400 && response.status!==403) throw new Error("API_RPC_UNEXPECTED_STATUS:"+name+":"+response.status);
}
console.log("PASS: Admin, Partner, legacy Reseller, reporting, and Billing Control RPC routes are present in API allowlist.");
NODE
  log "API lokal sehat dan seluruh route Admin/Partner/legacy Reseller/Billing Control terdaftar."
else
  log "Service API sebelumnya memang down; source diperbarui tetapi service tetap down."
fi

API_REPLACED=0
SUCCESS=1
log "SELESAI: database $DB_NAME mencapai schema 038 Partner, Coin native 1=Rp10."
log "API lokal: http://127.0.0.1:$API_PORT/health"
log "Backup DB: $DB_BACKUP"
log "Checksum: $DB_BACKUP.sha256"
log "DB/API lama 8788, PostgreSQL service, dan Relay Agent tidak diubah."
log "Partner baru dapat dibuat dari menu Partner Admin; calon client baru aktif setelah verifikasi Admin."
