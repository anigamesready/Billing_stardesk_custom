#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB059: final power-context blocks Sleep during rental preparation.
# Audit-only by default. Does not patch/restart API or PostgreSQL.
TAG="[STAR-DESK-AGENT-POWER-CONTEXT-059]"
REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="a01aede43ff5f7734ff1bccf804a14c0f189f54e"
EXPECTED_SQL_BLOB="fe9b701263aa23c272a672fa0f2e542b678a07c6"
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/agent-power-context-059"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0-before-agent-power-context-059-$STAMP.dump"
FUNCTION_BACKUP="$BACKUP_DIR/power-context-before-agent-power-context-059-$STAMP.sql"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/agent-power-context-059.XXXXXX")"
RUN_MODE="--audit"
[ "$#" -eq 0 ] || RUN_MODE="$1"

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
api_health_ok(){ curl -4 -fsS --max-time 3 "http://127.0.0.1:8789/health" >/dev/null 2>&1; }

[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/sv" ] || die "Khusus Termux Android."
for bin in psql pg_dump pg_restore pg_isready curl sha1sum sha256sum node awk wc tr grep mkdir date mktemp rm cp seq; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum aktif; script tidak menyalakan/restart PostgreSQL."
[ -s "$APP_DIR/server/server.mjs" ] || die "Source API StarDesk Custom tidak ditemukan."
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom harus sudah berjalan."
api_health_ok || die "API health endpoint /health port 8789 tidak sehat; tidak ada perubahan."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak terdeteksi."
psql_admin -d postgres -Atqc "SELECT 1" >/dev/null || die "Koneksi administrasi PostgreSQL gagal."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] || die "Database tidak ditemukan."
[ "$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")" = "$DB_OWNER_ROLE" ] || die "Owner database tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role DB owner tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role runtime tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$API_DB_USER' AND rolcanlogin AND rolinherit AND NOT rolsuper")" = "1" ] || die "Role API login tidak sesuai."

EXPECTED_META="androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER"
META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
[ "$META" = "$EXPECTED_META" ] || die "Baseline DB056/057 mismatch: $META"

for relation in androiddb_v0.agent_devices androiddb_v0.coin_rental_sessions androiddb_v0.agent_power_policies remote_play.sessions; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$relation') IS NOT NULL")" = "t" ] || die "Relasi wajib tidak ditemukan: $relation"
done
for signature in "api.androiddb_v0_agent_session_context(text)" "api.androiddb_v0_agent_power_context(text)"; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('$signature') IS NOT NULL")" = "t" ] || die "Function wajib tidak ditemukan: $signature"
done

POWER_STATE="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  (to_regclass('androiddb_v0.agent_power_policies') IS NOT NULL)::text
  ||'|'||
  (position('v_coin_session_pending' IN pg_get_functiondef('api.androiddb_v0_agent_power_context(text)'::regprocedure))>0)::text
  ||'|'||
  (position('request_expires_at' IN pg_get_functiondef('api.androiddb_v0_agent_power_context(text)'::regprocedure))>0)::text
  ||'|'||
  (position('coin_session_pending' IN pg_get_functiondef('api.androiddb_v0_agent_power_context(text)'::regprocedure))>0)::text
")"
ACTIVE_COIN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')")"
ACTIVE_REMOTE="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM remote_play.sessions WHERE status IN ('starting','active') AND settled_at IS NULL")"

log "Baseline: $META"
log "DB059 state (policy table|request pending probe|expiry check|returned field): $POWER_STATE"
log "Coin requested/connected: $ACTIVE_COIN"
log "Remote Play starting/active unsettled: $ACTIVE_REMOTE"
log "API /health port 8789: OK"

if [ "$POWER_STATE" = "true|true|true|true" ]; then
  log "DB059 sudah terpasang dan terverifikasi. Tidak ada perubahan."
  exit 0
fi
if [ "$RUN_MODE" = "--audit" ]; then
  log "AUDIT-ONLY selesai. DB tidak diubah."
  log "Perlu menerapkan migration DB059 untuk memblokir Sleep saat reservasi rental masih requested."
  exit 0
fi
[ "$RUN_MODE" = "--apply" ] || die "Argumen hanya --audit atau --apply."
[ "$ACTIVE_COIN" = "0" ] || die "Masih ada Coin requested/connected; tunggu semua sesi selesai sebelum DB059."
[ "$ACTIVE_REMOTE" = "0" ] || die "Masih ada Remote Play belum settled; tunggu semua sesi selesai sebelum DB059."

SQL_FILE="$TMP_DIR/059_agent_power_context_pending_request_guard.sql"
SQL_JSON="$TMP_DIR/059-agent-power-context.json"
curl -4 --fail --location --silent --show-error \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/repos/$REPO/contents/backend/android-db/migrations/059_agent_power_context_pending_request_guard.sql?ref=$SOURCE_REF" \
  -o "$SQL_JSON"
node - "$SQL_JSON" "$SQL_FILE" <<'NODE' || die "GitHub tidak mengembalikan migration SQL base64."
const fs=require("node:fs");
const [inputPath,outputPath]=process.argv.slice(2);
const payload=JSON.parse(fs.readFileSync(inputPath,"utf8"));
if(payload.encoding!=="base64" || typeof payload.content!=="string" || !payload.content.trim()) process.exit(2);
fs.writeFileSync(outputPath,Buffer.from(payload.content.replace(/\s/g,""),"base64"));
NODE
[ -s "$SQL_FILE" ] || die "Migration DB059 kosong."
[ "$(git_blob_sha "$SQL_FILE")" = "$EXPECTED_SQL_BLOB" ] || die "Git blob SHA migration DB059 tidak cocok."

printf '%s\n' "DB059 hanya mengganti fungsi final power-context agar memeriksa reservasi Coin berstatus requested yang belum kedaluwarsa."
printf '%s\n' "Tidak ada perubahan API server.mjs, tidak ada restart API, tidak ada restart PostgreSQL."
printf '%s\n' "Script membuat custom-format backup DB + backup definisi fungsi lama sebelum migrasi."
printf '%s\n' "Ketik APPLY-AGENT-POWER-CONTEXT-059 untuk melanjutkan:"
IFS= read -r confirmation </dev/tty
[ "$confirmation" = "APPLY-AGENT-POWER-CONTEXT-059" ] || die "Konfirmasi tidak cocok. DB tidak diubah."

mkdir -p "$BACKUP_DIR"
log "Membuat backup PostgreSQL..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" \
  --format=custom --no-owner --no-privileges -d "$DB_NAME" -f "$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak valid."
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
psql_admin -d "$DB_NAME" -Atqc \
  "SELECT pg_get_functiondef('api.androiddb_v0_agent_power_context(text)'::regprocedure)" > "$FUNCTION_BACKUP"
[ -s "$FUNCTION_BACKUP" ] || die "Backup definisi power-context kosong."
sha256sum "$FUNCTION_BACKUP" > "$FUNCTION_BACKUP.sha256"
log "Backup DB: $DB_BACKUP"
log "Backup fungsi lama: $FUNCTION_BACKUP"

log "Menerapkan DB059 di bawah role owner..."
{ printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$SQL_FILE"; } |
  psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1

POST_META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
[ "$POST_META" = "$EXPECTED_META" ] || die "Metadata DB berubah setelah DB059; backup: $DB_BACKUP"
POST_STATE="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  (to_regclass('androiddb_v0.agent_power_policies') IS NOT NULL)::text
  ||'|'||
  (position('v_coin_session_pending' IN pg_get_functiondef('api.androiddb_v0_agent_power_context(text)'::regprocedure))>0)::text
  ||'|'||
  (position('request_expires_at' IN pg_get_functiondef('api.androiddb_v0_agent_power_context(text)'::regprocedure))>0)::text
  ||'|'||
  (position('coin_session_pending' IN pg_get_functiondef('api.androiddb_v0_agent_power_context(text)'::regprocedure))>0)::text
")"
[ "$POST_STATE" = "true|true|true|true" ] || die "DB059 postflight gagal: $POST_STATE. Backup: $DB_BACKUP"

GRANTS_OK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_agent_power_context(text)','EXECUTE')
  AND has_function_privilege('$API_DB_USER','api.androiddb_v0_agent_power_context(text)','EXECUTE')
")"
[ "$GRANTS_OK" = "t" ] || die "Grant RPC power-context belum lengkap."

service_running="$("$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 || true)"
case "$service_running" in run:*) ;; *) die "Service API berhenti setelah SQL; tidak ada restart otomatis. Status: $service_running" ;; esac
api_health_ok || die "API /health tidak sehat setelah DB059; API/PG tidak direstart oleh script."

log "BERHASIL: DB059 terpasang; final power-context kini memblokir requested Coin session yang masih berlaku."
log "Metadata DB056/057 dipertahankan: $META"
log "Rental, Coin lot/wallet/ledger, tarif, pairing dan API source tidak diubah."
log "API 8789 tetap berjalan; PostgreSQL tidak di-restart."
log "Backup DB: $DB_BACKUP"
log "Backup fungsi lama: $FUNCTION_BACKUP"
