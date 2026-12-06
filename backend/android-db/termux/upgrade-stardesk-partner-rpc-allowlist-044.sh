#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# API-only fix for Partner "RPC_NOT_ALLOWED" on the existing DB044 + Remote 045 install.
# Adds six auth=billing routes to the already installed API map.
# No schema migration, database write, wallet/session change, Worker, Relay or pairing change.

log(){ printf '[PARTNER-RPC-044] %s\n' "$*"; }
die(){ printf '[PARTNER-RPC-044] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "\${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="6b92701de9f26bdaa2d071a6172b8d4ff75fa9de"
EXPECTED_PATCHER_BLOB="9c5003e5c3a8f900606356a5d1f40cee65c4c68f"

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
SERVICE_RUN_FILE="$SERVICE_DIR/run"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
STAMP="$(date +%Y%m%d-%H%M%S)"
TMP_DIR=""

for bin in psql pg_isready node curl sha1sum sha256sum sv grep date mkdir cp mv chmod mktemp rm readlink awk wc tr cmp; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia di Termux."
done
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum aktif."
[ -d "$SERVICE_DIR" ] && [ -s "$SERVICE_RUN_FILE" ] || die "Service StarDesk Custom API tidak ditemukan."
[ -s "$API_FILE" ] && [ -s "$ENV_FILE" ] || die "server.mjs atau .env tidak ditemukan."
grep -Fq "$ENV_FILE" "$SERVICE_RUN_FILE" || die "Service tidak menunjuk ke .env StarDesk Custom yang diharapkan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die "PORT di .env harus tepat satu."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API bukan port StarDesk Custom 8789."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "API StarDesk Custom harus sedang berjalan."
node --check "$API_FILE" || die "server.mjs yang sedang aktif tidak lolos node --check."
curl --fail --silent --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" -o /dev/null || die "Health API 8789 gagal sebelum perbaikan."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [file,dbName,dbUser]=process.argv.slice(2);
const entries=readFileSync(file,"utf8").split(/\r?\n/).filter(x=>/^\s*(?:export\s+)?DATABASE_URL\s*=/.test(x));
if(entries.length!==1)process.exit(2);
const raw=entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/,"").trim().replace(/^(['"])(.*)\1$/,"$2");
try{
  const u=new URL(raw),db=decodeURIComponent(u.pathname.replace(/^\/+/,""));
  const host=u.hostname.toLowerCase();
  process.stdout.write(db===dbName&&decodeURIComponent(u.username)===dbUser&&
    ["127.0.0.1","localhost","::1"].includes(host)&&(!u.port||u.port==="5432")?"t":"f");
}catch{process.stdout.write("f")}
NODE
)" || die "DATABASE_URL service tidak dapat diverifikasi."
[ "$DB_URL_OK" = "t" ] || die "API bukan ke stardesk_v0_login pada database lokal stardesk_custom_v0."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
    "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
[ "$EXPECTED_PGDATA" = "$(readlink -f "$SERVER_PGDATA")" ] || die "Cluster PostgreSQL aktif tidak sesuai."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik StarDesk Custom."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
EXPECTED_META="androiddb_v0_044_admin_daily_rental_pc_schedule|REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045|$RUNTIME_ROLE|$API_DB_USER"
[ "$META" = "$EXPECTED_META" ] || die "Baseline DB tidak cocok. Diperlukan DB044 + Remote 045 yang sudah aktif; ditemukan: $META"

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Konfigurasi Coin bukan native scale 1 / Rp10."

PARTNER_SQL="
api.androiddb_v0_partner_register_client(text,text,text,text)
api.androiddb_v0_partner_registrations(text,integer)
api.androiddb_v0_partner_members(text,integer)
api.androiddb_v0_partner_context(text)
api.androiddb_v0_partner_claim_create(text,bigint,text,text)
api.androiddb_v0_partner_history(text,integer)
"
for signature in $PARTNER_SQL; do
  FOUND="$(psql_admin -d "$DB_NAME" -Atqc \
    "SELECT to_regprocedure('$signature') IS NOT NULL AND has_function_privilege('$RUNTIME_ROLE',to_regprocedure('$signature'),'EXECUTE')")"
  [ "$FOUND" = "t" ] || die "Fungsi/grant Partner 041 belum tersedia: $signature. API tidak diubah."
done

TMP_DIR="$(mktemp -d "$PREFIX/tmp/partner-rpc-044.XXXXXX")"
cleanup(){ [ -z "\${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
PATCHER="$TMP_DIR/patch-partner-rpc-allowlist.mjs"
NEW_SERVER="$TMP_DIR/server.mjs"
download_patcher(){
  curl -4 --fail --location --silent --show-error \
    "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/backend/android-db/termux/patch-partner-rpc-allowlist.mjs" \
    -o "$PATCHER"
  [ -s "$PATCHER" ] || die "Patch helper kosong."
  ACTUAL="$({ printf 'blob %s\0' "$(wc -c < "$PATCHER" | tr -d '[:space:]')"; cat "$PATCHER"; } | sha1sum | awk '{print $1}')"
  [ "$ACTUAL" = "$EXPECTED_PATCHER_BLOB" ] || die "Checksum patch helper tidak cocok."
}
download_patcher
log "DB044 + Remote 045 terverifikasi; enam fungsi Partner 041 dan grants runtime tersedia."
log "Menambahkan enam entri auth=billing ke RPC allowlist tanpa mengganti bagian API lainnya."
node "$PATCHER" "$API_FILE" "$NEW_SERVER" || die "Patch allowlist gagal; file API aktif tidak diubah."
node --check "$NEW_SERVER" || die "server.mjs staging gagal node --check."

API_BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$API_BACKUP_DIR"
SERVER_BACKUP="$API_BACKUP_DIR/server.mjs.before-partner-rpc-allowlist-044.$STAMP"
cp -p "$API_FILE" "$SERVER_BACKUP"
[ -s "$SERVER_BACKUP" ] || die "Backup API gagal."
chmod 600 "$SERVER_BACKUP"
sha256sum "$SERVER_BACKUP" > "$SERVER_BACKUP.sha256"
chmod 600 "$SERVER_BACKUP.sha256"

if cmp -s "$API_FILE" "$NEW_SERVER"; then
  log "Enam Partner RPC sudah tercantum tepat. Tidak perlu restart."
else
  NEW_SERVER_STAGE="$API_DIR/server.partner-rpc-044.tmp.mjs"
  cp "$NEW_SERVER" "$NEW_SERVER_STAGE"
  chmod 600 "$NEW_SERVER_STAGE"
  node --check "$NEW_SERVER_STAGE" || die "File API staging tidak valid."

  restore_api(){
    cp -p "$SERVER_BACKUP" "$API_FILE"
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  }
  rollback_and_stop(){
    restore_api
    die "$1 File API lama dipulihkan. Backup: $SERVER_BACKUP"
  }

  mv -f "$NEW_SERVER_STAGE" "$API_FILE" || rollback_and_stop "Gagal memasang allowlist Partner."
  node --check "$API_FILE" || rollback_and_stop "API baru gagal node --check."
  log "Restart hanya service API StarDesk Custom port 8789..."
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" || rollback_and_stop "Restart API gagal."
fi

HEALTH=""
for attempt in $(seq 1 20); do
  HEALTH="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 4 \
    "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
  if printf '%s' "$HEALTH" | grep -q '"api":"online"' &&
     printf '%s' "$HEALTH" | grep -q '"database":"online"'; then break; fi
  sleep 1
done
if ! printf '%s' "$HEALTH" | grep -q '"api":"online"' ||
   ! printf '%s' "$HEALTH" | grep -q '"database":"online"'; then
  if [ -f "$SERVER_BACKUP" ] && ! cmp -s "$API_FILE" "$SERVER_BACKUP"; then
    cp -p "$SERVER_BACKUP" "$API_FILE"
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  fi
  die "Health API/DB gagal setelah patch; API lama dipulihkan bila file berubah."
fi

PROTECTED_RPCS="
androiddb_v0_partner_register_client
androiddb_v0_partner_registrations
androiddb_v0_partner_members
androiddb_v0_partner_context
androiddb_v0_partner_claim_create
androiddb_v0_partner_history
"
for rpc in $PROTECTED_RPCS; do
  RESPONSE="$TMP_DIR/rpc-$rpc.json"
  CODE="$(curl --silent --show-error --connect-timeout 2 --max-time 5 \
    -o "$RESPONSE" -w '%{http_code}' \
    -X POST "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" \
    -H 'Content-Type: application/json' -d '{}' || true)"
  if [ "$CODE" != "401" ] || ! grep -q 'AUTH_REQUIRED' "$RESPONSE"; then
    if ! cmp -s "$API_FILE" "$SERVER_BACKUP"; then
      cp -p "$SERVER_BACKUP" "$API_FILE"
      "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    fi
    die "RPC $rpc belum lolos allowlist/auth probe (HTTP $CODE); API lama dipulihkan bila patch mengubah file."
  fi
done

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom API tidak berjalan."
API_HASH="$(sha256sum "$API_FILE" | awk '{print $1}')"
log "BERHASIL: enam Partner RPC dikenal dan dilindungi auth=billing."
log "Tes tanpa token pada keenam RPC mendapat HTTP 401 AUTH_REQUIRED; bukan RPC_NOT_ALLOWED."
log "Schema DB tetap v044; Remote public Coin/time 045 tidak disentuh."
log "Tidak ada migration, saldo, lot, ledger, rental session, PC, pairing, Worker atau Relay yang diubah."
log "Hanya API 8789 yang direstart bila patch baru dipasang."
log "API SHA256: $API_HASH"
log "Backup API: $SERVER_BACKUP"
log "Backup checksum: $SERVER_BACKUP.sha256"
