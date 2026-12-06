#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB044 -> 045: anonymous Remote estimate + authenticated Partner RPC allowlist.
# Never edits wallet balances, Coin lots/ledger, rental sessions, tariffs, pairing, Worker or Relay data.

log(){ printf '[STAR-DESK-PARTNER-REMOTE-045] %s\n' "$*"; }
die(){ printf '[STAR-DESK-PARTNER-REMOTE-045] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="5eac0870dd0bdbf19d5309fe99095751bfa464b6"
EXPECTED_SERVER_BLOB="edb9f4456021cebe7eab0570adb7055f3b567e3f"
EXPECTED_MIGRATION_BLOB="5685779e262e013db99d257358268a915937111e"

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
ENV_FILE="$API_DIR/.env"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
DB_BACKUP=""
STAMP=""

for bin in psql pg_isready pg_dump pg_restore node curl sha1sum sha256sum sv grep date mkdir cp mv chmod mktemp rm readlink seq awk wc tr; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia di Termux."
done
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum aktif."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API StarDesk Custom atau .env tidak ditemukan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die "PORT di .env harus didefinisikan tepat satu kali."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API lokal bukan port khusus StarDesk Custom 8789."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom API harus sudah berjalan."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath, expectedDb, expectedUser] = process.argv.slice(2);
const lines = readFileSync(envPath, "utf8").split(/\r?\n/);
const entries = lines.filter(line => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(line));
if (entries.length !== 1) process.exit(2);
const raw = entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/, "").trim()
  .replace(/^(['"])(.*)\1$/, "$2");
try {
  const url = new URL(raw);
  const db = decodeURIComponent(url.pathname.replace(/^\/+/, ""));
  const user = decodeURIComponent(url.username);
  const host = url.hostname.toLowerCase();
  const localHost = ["127.0.0.1", "localhost", "::1"].includes(host);
  const localPort = !url.port || url.port === "5432";
  process.stdout.write(db === expectedDb && user === expectedUser && localHost && localPort ? "t" : "f");
} catch { process.stdout.write("f"); }
NODE
)" || die "DATABASE_URL service tidak dapat diverifikasi."
[ "$DB_URL_OK" = "t" ] || die "DATABASE_URL bukan stardesk_v0_login ke database lokal stardesk_custom_v0."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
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
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Owner database bukan $DB_OWNER_ROLE."
OWNER_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")"
RUNTIME_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")"
LOGIN_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$API_DB_USER' AND rolcanlogin")"
[ "$OWNER_OK" = "1" ] && [ "$RUNTIME_OK" = "1" ] && [ "$LOGIN_OK" = "1" ] || die "Role Owner/runtime/login StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  "androiddb_v0_044_admin_daily_rental_pc_schedule|$RUNTIME_ROLE|$API_DB_USER"|
  "androiddb_v0_045_partner_remote_estimate|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline harus tepat DB044 atau DB045 dengan role StarDesk Custom; ditemukan: $META" ;;
esac

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs DB harus 1 Coin = Rp10; ditemukan $COIN_CONFIG."

for relation in androiddb_v0.rental_pcs androiddb_v0.rental_accounts androiddb_v0.agent_devices androiddb_v0.coin_rental_sessions androiddb_v0.coin_wallets androiddb_v0.coin_lots; do
  EXISTS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$relation') IS NOT NULL")"
  [ "$EXISTS" = "t" ] || die "Relasi wajib tidak ditemukan: $relation"
done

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
    "SELECT CASE WHEN to_regprocedure('$signature') IS NOT NULL AND has_function_privilege('$RUNTIME_ROLE',to_regprocedure('$signature'),'EXECUTE') THEN 't' ELSE 'f' END")"
  [ "$FOUND" = "t" ] || die "SQL function/GRANT Partner 041 tidak tersedia: $signature"
done
REMOTE_FN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL")"
PROJECTED_FN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NOT NULL")"
[ "$REMOTE_FN" = "t" ] && [ "$PROJECTED_FN" = "t" ] || die "RPC Remote 040 atau helper proyeksi expiry/FIFO tidak tersedia."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/partner-remote-045.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT

download_pinned(){
  local path="$1" expected="$2" dest="$3" actual
  curl -4 --fail --location --silent --show-error \
    "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/$path" -o "$dest"
  [ -s "$dest" ] || die "Download source kosong: $path"
  actual="$({ printf 'blob %s\0' "$(wc -c < "$dest" | tr -d '[:space:]')"; cat "$dest"; } | sha1sum | awk '{print $1}')"
  [ "$actual" = "$expected" ] || die "Hash source tidak cocok untuk $path."
}

NEW_SERVER="$TMP_DIR/server.mjs"
MIGRATION="$TMP_DIR/045_partner_remote_public_pc_session_estimate.sql"
log "Mengambil source immutable $SOURCE_REF dan memverifikasi Git blob..."
download_pinned "backend/android-db/server/server.mjs" "$EXPECTED_SERVER_BLOB" "$NEW_SERVER"
download_pinned "backend/android-db/migrations/045_partner_remote_public_pc_session_estimate.sql" "$EXPECTED_MIGRATION_BLOB" "$MIGRATION"
node --check "$NEW_SERVER" || die "server.mjs sumber gagal node --check."
for rpc in androiddb_v0_partner_register_client androiddb_v0_partner_registrations androiddb_v0_partner_members androiddb_v0_partner_context androiddb_v0_partner_claim_create androiddb_v0_partner_history; do
  grep -Fq "$rpc:" "$NEW_SERVER" || die "RPC $rpc tidak ada di source API yang dipin."
done

if [ "$META" = "androiddb_v0_044_admin_daily_rental_pc_schedule|$RUNTIME_ROLE|$API_DB_USER" ]; then
  STAMP="$(date +%Y%m%d-%H%M%S)"
  BACKUP_DIR="$APP_DIR/backups/database"
  mkdir -p "$BACKUP_DIR"
  DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-partner-remote-045.$STAMP.dump"
  log "Membuat backup PostgreSQL sebelum migration 045..."
  pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -f "$DB_BACKUP" "$DB_NAME"
  [ -s "$DB_BACKUP" ] || die "Backup DB kosong."
  pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak lolos pg_restore --list."
  sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
  chmod 600 "$DB_BACKUP" "$DB_BACKUP.sha256"
  log "Backup DB tervalidasi: $DB_BACKUP"

  log "Menerapkan satu migration additive 045..."
  psql_admin -d "$DB_NAME" -f "$MIGRATION"
fi

NEW_META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton")"
[ "$NEW_META" = "androiddb_v0_045_partner_remote_estimate" ] || die "Schema marker bukan DB045."
PUBLIC_ESTIMATE_OK="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT position('public_session_estimate' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0")"
[ "$PUBLIC_ESTIMATE_OK" = "t" ] || die "Remote dashboard belum memuat public_session_estimate."
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")" = "1|10" ] || die "Postflight kurs Coin berubah/tidak sesuai."

for rpc in androiddb_v0_partner_register_client androiddb_v0_partner_registrations androiddb_v0_partner_members androiddb_v0_partner_context androiddb_v0_partner_claim_create androiddb_v0_partner_history; do
  grep -Fq "$rpc: { auth: \"billing\"" "$NEW_SERVER" || die "RPC Partner $rpc tidak dilindungi auth=billing."
done
for rpc in androiddb_v0_remote_dashboard androiddb_v0_remote_session_status; do
  grep -Fq "$rpc: { auth: \"remote_client\"" "$NEW_SERVER" || die "RPC Remote $rpc tidak dilindungi auth=remote_client."
done

STAMP="${STAMP:-$(date +%Y%m%d-%H%M%S)}"
API_BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$API_BACKUP_DIR"
SERVER_BACKUP="$API_BACKUP_DIR/server.mjs.before-partner-remote-045.$STAMP"
cp -p "$API_FILE" "$SERVER_BACKUP"
[ -s "$SERVER_BACKUP" ] || die "Backup server.mjs gagal."
chmod 600 "$SERVER_BACKUP"

NEW_SERVER_STAGE="$API_DIR/server.partner045.tmp.mjs"
cp "$NEW_SERVER" "$NEW_SERVER_STAGE"
chmod 600 "$NEW_SERVER_STAGE"
node --check "$NEW_SERVER_STAGE" || die "File API staging tidak valid."

restore_api(){
  cp -p "$SERVER_BACKUP" "$API_FILE"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
}
rollback_and_stop(){
  restore_api
  die "$1 API sebelumnya dipulihkan. DB045 additive tetap ada; backup DB: ${DB_BACKUP:-tidak ada perubahan DB pada run ini}."
}

mv -f "$NEW_SERVER_STAGE" "$API_FILE" || rollback_and_stop "Tidak bisa memasang server.mjs."
node --check "$API_FILE" || rollback_and_stop "API baru gagal node --check."

log "Restart hanya service StarDesk Custom API pada port 8789..."
"$PREFIX/bin/sv" restart "$SERVICE_NAME" || rollback_and_stop "Restart service gagal."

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
  rollback_and_stop "Health API/DB gagal pada port 8789."
fi

PROTECTED_RPCS="
androiddb_v0_partner_register_client
androiddb_v0_partner_registrations
androiddb_v0_partner_members
androiddb_v0_partner_context
androiddb_v0_partner_claim_create
androiddb_v0_partner_history
androiddb_v0_remote_dashboard
androiddb_v0_remote_session_status
"
for rpc in $PROTECTED_RPCS; do
  RESPONSE="$TMP_DIR/rpc-$rpc.json"
  CODE="$(curl --silent --show-error --connect-timeout 2 --max-time 5 \
    -o "$RESPONSE" -w '%{http_code}' \
    -X POST "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" \
    -H 'Content-Type: application/json' -d '{}' || true)"
  [ "$CODE" = "401" ] || rollback_and_stop "RPC $rpc gagal allowlist/auth test (HTTP $CODE)."
  grep -q 'AUTH_REQUIRED' "$RESPONSE" || rollback_and_stop "RPC $rpc tidak mengembalikan AUTH_REQUIRED."
done

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' ||
  rollback_and_stop "Service StarDesk Custom tidak lagi berjalan."

API_HASH="$(sha256sum "$API_FILE" | awk '{print $1}')"
log "BERHASIL: DB045 aktif; API 8789 sehat; 6 Partner RPC + 2 Remote RPC lolos AUTH_REQUIRED."
log "Schema: $NEW_META."
log "API backup: $SERVER_BACKUP"
log "API SHA256: $API_HASH"
log "DB backup: ${DB_BACKUP:-DB045 sudah aktif; tidak ada migrasi ulang.}"
log "Hanya API StarDesk Custom 8789 yang direstart. DB legacy, API 8787/8788, Worker/Relay secrets dan file pairing tidak disentuh."
