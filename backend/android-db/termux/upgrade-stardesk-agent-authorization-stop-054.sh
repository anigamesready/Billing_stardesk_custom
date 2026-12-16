#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB054 — queue durable STOP when renter authorization is revoked.
# DB/API/Cloudflare are never restarted or reconfigured by this updater.
log(){ printf '[STAR-DESK-AGENT-AUTH-054] %s\n' "$*"; }
die(){ printf '[STAR-DESK-AGENT-AUTH-054] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "${PREFIX:-}" ] && [ -x "${PREFIX:-}/bin/sv" ] || die "Jalankan dari Termux Android."

APP_DIR="$HOME/ani-games-stardesk-custom-v0"
SERVER_DIR="$APP_DIR/server"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
PG_HOST="127.0.0.1"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
PG_ADMIN_USER=""
RUN_MODE="--audit"
[ "$#" -eq 0 ] || RUN_MODE="$1"

# Immutable commit that introduced DB054, plus its exact Git blob SHA-1.
SOURCE_REF="7074328e14b09bcb58fb26058d08ae49497aac89"
EXPECTED_MIGRATION_BLOB="d67fdf8c083da5bc4b2595e3dd243144678af71f"

psql_admin(){ psql -X -h "$PG_HOST" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
git_blob_sha(){
  local file="$1" size
  size="$(wc -c < "$file" | tr -d '[:space:]')"
  { printf 'blob %s\0' "$size"; cat "$file"; } | sha1sum | awk '{print $1}'
}
health_check(){
  local body
  body="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 6 "http://127.0.0.1:$API_PORT/health")" || return 1
  printf '%s' "$body" | grep -q '"api":"online"' &&
    printf '%s' "$body" | grep -q '"database":"online"'
}

case "$RUN_MODE" in --audit|--apply) ;; *) die "Mode tidak dikenal. Gunakan --audit atau --apply." ;; esac

for bin in psql pg_dump pg_restore pg_isready curl node sha1sum sv grep readlink date mkdir chmod mktemp rm wc tr awk; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -s "$SERVER_DIR/server.mjs" ] && [ -s "$SERVER_DIR/.env" ] || die "API StarDesk Custom tidak ditemukan."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
grep -qx "PORT=$API_PORT" "$SERVER_DIR/.env" || die "API bukan port StarDesk Custom 8789."
grep -qx 'ANI_BIND=127.0.0.1' "$SERVER_DIR/.env" || die "API tidak terikat ke loopback 127.0.0.1."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API harus sedang run."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Script tidak menyalakannya."
pg_isready -h "$PG_HOST" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap. Script tidak me-restart PostgreSQL."
health_check || die "API 8789 atau database belum sehat. Tidak ada perubahan."

for candidate in "$(id -un)" u0_a149 postgres; do
  if psql -X -h "$PG_HOST" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
       "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."

DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik $DB_OWNER_ROLE."
ROLE_CHECK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname IN ('$DB_OWNER_ROLE','$RUNTIME_ROLE','$API_DB_USER')")"
[ "$ROLE_CHECK" = "3" ] || die "Role khusus StarDesk Custom tidak lengkap."
META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
[ "$META" = "$RUNTIME_ROLE|$API_DB_USER" ] || die "Metadata DB bukan instalasi StarDesk Custom yang diharapkan."

OBJECTS_OK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT to_regclass('androiddb_v0.rental_accounts') IS NOT NULL
 AND to_regclass('androiddb_v0.client_sessions') IS NOT NULL
 AND to_regclass('androiddb_v0.coin_rental_sessions') IS NOT NULL
 AND to_regclass('androiddb_v0.agent_stop_commands') IS NOT NULL
 AND to_regprocedure('private.androiddb_v0_enqueue_agent_stop(uuid,uuid,text,jsonb)') IS NOT NULL
 AND to_regprocedure('api.androiddb_v0_agent_pending_stop(text)') IS NOT NULL
 AND to_regprocedure('api.androiddb_v0_agent_confirm_stop(text,uuid,uuid)') IS NOT NULL
")"
[ "$OBJECTS_OK" = "t" ] || die "DB040/042 durable STOP domain belum terpasang lengkap."
AUDIT_OWNER="$(psql_admin -d "$DB_NAME" -Atqc "SELECT pg_get_userbyid(relowner) FROM pg_class WHERE oid='androiddb_v0.coin_rental_sessions'::regclass")"
[ "$AUDIT_OWNER" = "$DB_OWNER_ROLE" ] || die "Owner tabel Coin session tidak cocok."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-agent-auth-054.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT

MIGRATION="$TMP_DIR/054_agent_authorization_revocation_stop.sql"
MIGRATION_JSON="$TMP_DIR/054_agent_authorization_revocation_stop.json"
MIGRATION_URL="https://api.github.com/repos/anigamesready/Billing_stardesk_custom/contents/backend/android-db/migrations/054_agent_authorization_revocation_stop.sql?ref=$SOURCE_REF"
log "Mengunduh migration DB054 dari GitHub API pada commit immutable..."
curl --fail --location --silent --show-error --connect-timeout 10 --max-time 60 \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "$MIGRATION_URL" -o "$MIGRATION_JSON"
node - "$MIGRATION_JSON" "$MIGRATION" <<'NODE' || die "GitHub API tidak mengembalikan isi migration base64. DB tidak disentuh."
const fs = require("node:fs");
const [inputPath, outputPath] = process.argv.slice(2);
const payload = JSON.parse(fs.readFileSync(inputPath, "utf8"));
if (payload.encoding !== "base64" || typeof payload.content !== "string" || !payload.content.trim()) {
  process.exit(2);
}
fs.writeFileSync(outputPath, Buffer.from(payload.content.replace(/\s/g, ""), "base64"));
NODE
[ -s "$MIGRATION" ] || die "Migration DB054 kosong."
[ "$(git_blob_sha "$MIGRATION")" = "$EXPECTED_MIGRATION_BLOB" ] || die "Checksum migration DB054 tidak cocok."
grep -q "AGENT_AUTH_STOP_054_REQUIRES_DB040_STOP_DOMAIN" "$MIGRATION" || die "Guard preflight DB054 tidak ditemukan."
grep -q "androiddb_v0_rental_disable_session_stop" "$MIGRATION" || die "Trigger penonaktifan akun tidak ditemukan."
grep -q "androiddb_v0_client_session_revoke_session_stop" "$MIGRATION" || die "Trigger pencabutan client session tidak ditemukan."

PENDING_CONFLICTS="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT count(*)
FROM androiddb_v0.coin_rental_sessions s
JOIN androiddb_v0.rental_accounts r ON r.id=s.rental_account_id
JOIN androiddb_v0.client_sessions c ON c.id=s.client_session_id
WHERE s.status='connected'
  AND (r.status<>'active' OR c.revoked_at IS NOT NULL)
  AND EXISTS (
    SELECT 1 FROM androiddb_v0.agent_stop_commands a
    WHERE a.agent_device_id=s.agent_device_id
      AND a.status='pending'
      AND a.session_id IS DISTINCT FROM s.id
  )
")"
[ "$PENDING_CONFLICTS" = "0" ] || die "Ada sesi yang konflik dengan STOP pending lama. Tidak ada baris STOP yang diubah; audit manual diperlukan."

DB054_INSTALLED="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  to_regprocedure('private.androiddb_v0_request_authorization_stop(uuid,text,jsonb)') IS NOT NULL
  AND EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='androiddb_v0.rental_accounts'::regclass AND tgname='androiddb_v0_rental_disable_session_stop' AND NOT tgisinternal)
  AND EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='androiddb_v0.client_sessions'::regclass AND tgname='androiddb_v0_client_session_revoke_session_stop' AND NOT tgisinternal)
")"
log "AUDIT DB054_INSTALLED=$DB054_INSTALLED PENDING_STOP_SESSION_CONFLICTS=$PENDING_CONFLICTS"
if [ "$RUN_MODE" = "--audit" ]; then
  log "AUDIT-ONLY selesai. Database belum diubah."
  exit 0
fi
[ -r /dev/tty ] || die "Mode APPLY harus dijalankan dari terminal interaktif Termux."
printf '%s\\n' "Ketik APPLY-STAR-DESK-AUTH-054 untuk lanjut:"
IFS= read -r confirmation </dev/tty
[ "$confirmation" = "APPLY-STAR-DESK-AUTH-054" ] || die "Konfirmasi tidak cocok. DB tidak disentuh."

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-agent-auth-054.$STAMP.dump"
log "Membuat backup database sebelum perubahan: $DB_BACKUP"
pg_dump -h "$PG_HOST" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database gagal/kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database tidak lolos verifikasi."
chmod 600 "$DB_BACKUP"

log "Menerapkan hanya trigger durable STOP untuk pencabutan izin pada $DB_NAME..."
{ printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } | psql_admin -d "$DB_NAME"

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='androiddb_v0.rental_accounts'::regclass AND tgname='androiddb_v0_rental_disable_session_stop' AND NOT tgisinternal)
  AND EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='androiddb_v0.client_sessions'::regclass AND tgname='androiddb_v0_client_session_revoke_session_stop' AND NOT tgisinternal)
  AND to_regprocedure('private.androiddb_v0_request_authorization_stop(uuid,text,jsonb)') IS NOT NULL
")"
[ "$POSTCHECK" = "t" ] || die "Post-check trigger authorization STOP gagal."

UNPROTECTED="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT count(*)
FROM androiddb_v0.coin_rental_sessions s
JOIN androiddb_v0.rental_accounts r ON r.id=s.rental_account_id
JOIN androiddb_v0.client_sessions c ON c.id=s.client_session_id
WHERE s.status='connected'
  AND (r.status<>'active' OR c.revoked_at IS NOT NULL)
  AND NOT EXISTS (
    SELECT 1 FROM androiddb_v0.agent_stop_commands a
    WHERE a.agent_device_id=s.agent_device_id
      AND a.session_id=s.id AND a.status='pending'
  )
")"
[ "$UNPROTECTED" = "0" ] || die "Masih ada sesi CONNECTED tanpa durable STOP untuk izin yang sudah dicabut."

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "API service tidak lagi run setelah migration."
health_check || die "Health API/DB gagal setelah migration."

log "BERHASIL: akun disabled dan client session revoked kini membuat durable STOP."
log "Sesi tetap CONNECTED dan Coin meter tetap berjalan sampai Agent membuktikan StarDesk terputus."
log "Tidak ada restart API/PostgreSQL, tidak ada perubahan Cloudflare, Agent identity, relay, tarif, atau Coin."
log "Backup database: $DB_BACKUP"
