#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom 059: add public Partner referral registration RPC.
# Function-only additive migration; no tables/columns, no Coin or rental data writes.
TAG="[STAR-DESK-PARTNER-PUBLIC-059]"
REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="c5801ccfcdee3c2394796830095a70c5f8fbc796"
EXPECTED_SERVER_BLOB="efc1e896bcf468576a364d2caabc44fe3e00535e"
EXPECTED_MIGRATION_BLOB="688823caab8e81498ea3dfc3f25753a4bc665459"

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
TMP_DIR=""
SERVER_BACKUP=""
DB_BACKUP=""
FUNCTION_EXISTED="false"

log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT INT TERM

case "$MODE" in
  --audit|--apply) ;;
  *) die "Gunakan --audit atau --apply." ;;
esac

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

for bin in psql pg_isready pg_dump pg_restore node curl sha1sum sha256sum sv grep date mkdir cp mv chmod mktemp rm readlink seq awk wc tr; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia di Termux."
done

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Script tidak menyalakan PostgreSQL."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap. Tidak ada restart otomatis."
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
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak terdeteksi."
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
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
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
SCHEMA_VERSION="${META%%|*}"
case "$SCHEMA_VERSION" in
  androiddb_v0_*) ;;
  *) die "Schema bukan baseline Android DB v0: $META" ;;
esac
[ "$META" = "$SCHEMA_VERSION|$RUNTIME_ROLE|$API_DB_USER" ] || die "Role runtime/login tidak cocok: $META"

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs DB harus 1 Coin = Rp10; ditemukan $COIN_CONFIG."

for relation in androiddb_v0.partner_profiles androiddb_v0.partner_registration_requests androiddb_v0.partner_member_attributions androiddb_v0.partner_audit_events androiddb_v0.rental_accounts; do
  EXISTS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$relation') IS NOT NULL")"
  [ "$EXISTS" = "t" ] || die "Relasi Partner wajib tidak ditemukan: $relation"
done
PARTNER_RPC="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_partner_register_client(text,text,text,text)') IS NOT NULL")"
[ "$PARTNER_RPC" = "t" ] || die "RPC Partner 041 tidak ditemukan."

FUNCTION_EXISTED="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_partner_public_register_client(text,text,text,text)') IS NOT NULL")"
if [ "$FUNCTION_EXISTED" = "t" ]; then
  EXISTING_MARKER="$(psql_admin -d "$DB_NAME" -Atqc "SELECT obj_description(to_regprocedure('api.androiddb_v0_partner_public_register_client(text,text,text,text)')::oid,'pg_proc')")"
  [ "$EXISTING_MARKER" = "STAR_DESK_PARTNER_PUBLIC_REFERRAL_REGISTRATION_059" ] || die "RPC public referral sudah ada tetapi marker versinya bukan migration 059; tidak dioverwrite."
fi
HEALTH="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 4 "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
printf '%s' "$HEALTH" | grep -q '"api":"online"' || die "Health API 8789 tidak online."
printf '%s' "$HEALTH" | grep -q '"database":"online"' || die "Health database API 8789 tidak online."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/partner-public-059.XXXXXX")"

git_blob_sha(){
  local file="$1" size
  size="$(wc -c < "$file" | tr -d '[:space:]')"
  { printf 'blob %s\0' "$size"; cat "$file"; } | sha1sum | awk '{print $1}'
}
download_pinned(){
  local path="$1" expected="$2" destination="$3" actual
  curl -4 --fail --location --silent --show-error \
    "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/$path" -o "$destination"
  [ -s "$destination" ] || die "Download source kosong: $path"
  actual="$(git_blob_sha "$destination")"
  [ "$actual" = "$expected" ] || die "Git blob SHA tidak cocok untuk $path."
}

NEW_SERVER="$TMP_DIR/server.mjs"
MIGRATION="$TMP_DIR/059_partner_public_referral_registration.sql"
log "Memeriksa source immutable $SOURCE_REF..."
download_pinned "backend/android-db/server/server.mjs" "$EXPECTED_SERVER_BLOB" "$NEW_SERVER"
download_pinned "backend/android-db/migrations/059_partner_public_referral_registration.sql" "$EXPECTED_MIGRATION_BLOB" "$MIGRATION"
node --check "$NEW_SERVER" || die "server.mjs sumber gagal node --check."
grep -Fq 'androiddb_v0_partner_public_register_client: { auth: null' "$NEW_SERVER" || die "Public Partner RPC tidak ditemukan pada API source."
grep -Fq 'consumePartnerPublicRegistrationRate' "$NEW_SERVER" || die "Fixed-window referral rate-limit API tidak ditemukan."
grep -Fq 'consumePartnerPublicRegistrationGlobalRate' "$NEW_SERVER" || die "Global public registration rate-limit API tidak ditemukan."
if grep -Eiq 'CREATE[[:space:]]+TABLE|ALTER[[:space:]]+TABLE|ADD[[:space:]]+COLUMN|DROP[[:space:]]+TABLE' "$MIGRATION"; then
  die "Migration bukan function-only; script menolak perubahan tabel/kolom."
fi
grep -Fq 'CREATE OR REPLACE FUNCTION api.androiddb_v0_partner_public_register_client' "$MIGRATION" || die "Function SQL tidak ditemukan."

log "AUDIT OK: DB=$DB_NAME schema=$SCHEMA_VERSION Coin=$COIN_CONFIG API=$API_PORT."
log "Partner tables/RPC ada; fungsi pendaftaran publik saat ini: $FUNCTION_EXISTED."
log "Source API dan migration lolos verifikasi Git blob SHA."
if [ "$MODE" = "--audit" ]; then
  log "AUDIT-ONLY selesai. Tidak ada DB, file API, atau service yang diubah."
  log "Untuk APPLY, jalankan script yang sama dengan argumen --apply."
  exit 0
fi

printf '%s\n' "Script akan menambah satu SQL function (tanpa tabel/kolom), memperbarui server.mjs, dan restart hanya API StarDesk Custom 8789."
printf '%s\n' "Ketik APPLY-PARTNER-PUBLIC-059 untuk lanjut:"
IFS= read -r confirmation </dev/tty
[ "$confirmation" = "APPLY-PARTNER-PUBLIC-059" ] || die "Konfirmasi tidak cocok. Tidak ada perubahan."

BACKUP_DIR="$APP_DIR/backups/partner-public-registration"
API_BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$BACKUP_DIR" "$API_BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-partner-public-059.$STAMP.dump"
SERVER_BACKUP="$API_BACKUP_DIR/server.mjs.before-partner-public-059.$STAMP"
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -f "$DB_BACKUP" "$DB_NAME"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB gagal pemeriksaan pg_restore --list."
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
chmod 600 "$DB_BACKUP" "$DB_BACKUP.sha256"

cp -p "$API_FILE" "$SERVER_BACKUP"
[ -s "$SERVER_BACKUP" ] || die "Backup server.mjs gagal."
chmod 600 "$SERVER_BACKUP"

rollback_api(){
  cp -p "$SERVER_BACKUP" "$API_FILE"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  if [ "$FUNCTION_EXISTED" = "f" ]; then
    psql_admin -d "$DB_NAME" -c "DROP FUNCTION IF EXISTS api.androiddb_v0_partner_public_register_client(text,text,text,text)" >/dev/null 2>&1 || true
  fi
}

log "Menerapkan function-only SQL 059..."
if ! psql_admin -d "$DB_NAME" -f "$MIGRATION"; then
  die "Migration gagal; transaksi SQL seharusnya rollback. API dan service tidak diubah."
fi
NEW_FUNCTION="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_partner_public_register_client(text,text,text,text)') IS NOT NULL AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_partner_public_register_client(text,text,text,text)','EXECUTE') AND obj_description(to_regprocedure('api.androiddb_v0_partner_public_register_client(text,text,text,text)')::oid,'pg_proc')='STAR_DESK_PARTNER_PUBLIC_REFERRAL_REGISTRATION_059'")"
[ "$NEW_FUNCTION" = "t" ] || {
  [ "$FUNCTION_EXISTED" = "t" ] || psql_admin -d "$DB_NAME" -c "DROP FUNCTION IF EXISTS api.androiddb_v0_partner_public_register_client(text,text,text,text)" >/dev/null 2>&1 || true
  die "Postflight function/grant gagal. API lama belum diubah."
}

NEW_STAGE="$API_DIR/server.partner-public-059.tmp.mjs"
cp "$NEW_SERVER" "$NEW_STAGE"
chmod 600 "$NEW_STAGE"
if ! node --check "$NEW_STAGE"; then
  [ "$FUNCTION_EXISTED" = "t" ] || psql_admin -d "$DB_NAME" -c "DROP FUNCTION IF EXISTS api.androiddb_v0_partner_public_register_client(text,text,text,text)" >/dev/null 2>&1 || true
  die "API staging gagal node --check. API lama tetap aktif."
fi
mv -f "$NEW_STAGE" "$API_FILE" || {
  [ "$FUNCTION_EXISTED" = "t" ] || psql_admin -d "$DB_NAME" -c "DROP FUNCTION IF EXISTS api.androiddb_v0_partner_public_register_client(text,text,text,text)" >/dev/null 2>&1 || true
  die "Tidak dapat memasang API baru."
}

if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME"; then
  rollback_api
  die "Restart API gagal. File API dipulihkan."
fi

HEALTH=""
for attempt in $(seq 1 20); do
  HEALTH="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 4 \
    "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
  if printf '%s' "$HEALTH" | grep -q '"api":"online"' &&
     printf '%s' "$HEALTH" | grep -q '"database":"online"' &&
     "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then
    break
  fi
  sleep 1
done
if ! printf '%s' "$HEALTH" | grep -q '"api":"online"' ||
   ! printf '%s' "$HEALTH" | grep -q '"database":"online"'; then
  rollback_api
  die "Health API/DB gagal. File API dipulihkan; function DB dihapus bila sebelumnya belum ada."
fi

RESPONSE="$TMP_DIR/public-rpc-invalid.json"
HTTP_CODE="$(curl --silent --show-error --connect-timeout 2 --max-time 6 \
  -o "$RESPONSE" -w '%{http_code}' \
  -X POST "http://127.0.0.1:$API_PORT/rest/v1/rpc/androiddb_v0_partner_public_register_client" \
  -H 'Content-Type: application/json' \
  -d '{"p_referral_code":"","p_client_code":"","p_client_name":"","p_phone_number":""}' || true)"
if [ "$HTTP_CODE" != "400" ] || ! grep -q 'PARTNER_REFERRAL_CODE_INVALID' "$RESPONSE"; then
  rollback_api
  die "Route public RPC tidak lolos validasi negatif (HTTP $HTTP_CODE). File API dipulihkan."
fi

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || {
  rollback_api
  die "Service API tidak aktif setelah postflight."
}
API_HASH="$(sha256sum "$API_FILE" | awk '{print $1}')"
log "BERHASIL: function 059 aktif; API 8789 sehat; validasi RPC publik lolos tanpa membuat akun."
log "Tidak ada tabel, kolom, wallet, lot, ledger, top-up, referral commission, pairing, Worker atau Relay yang diubah."
log "API SHA256: $API_HASH"
log "Backup API: $SERVER_BACKUP"
log "Backup DB: $DB_BACKUP"
log "Hanya service $SERVICE_NAME yang direstart."
