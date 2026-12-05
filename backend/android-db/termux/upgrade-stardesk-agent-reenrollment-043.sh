#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB 043: preserve revoked Agent history while allowing
# one Owner-approved replacement Agent to be paired to the same rental PC.
# Database-only patch for the isolated StarDesk Custom PostgreSQL on port 5432;
# the API remains on 8789 and is not modified or restarted.

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || {
  printf '[STAR-DESK-AGENT-043] STOP: Khusus Termux Android.\n' >&2
  exit 1
}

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

SOURCE_REF="87c05d0430156c6a57abfb28348a5d0a73f874f8"

log(){ printf '[STAR-DESK-AGENT-043] %s\n' "$*"; }
die(){ printf '[STAR-DESK-AGENT-043] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
wait_health(){
  local attempt body
  for attempt in $(seq 1 20); do
    body="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 4 \
      "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
    if printf '%s' "$body" | grep -q '"api":"online"' &&
       printf '%s' "$body" | grep -q '"database":"online"' &&
       "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then
      return 0
    fi
    sleep 1
  done
  return 1
}

[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready curl sha256sum sv grep readlink date mkdir rm tar find wc chmod; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "Commit sumber migration tidak valid."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan; script tidak menyalakan DB."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap; script tidak me-restart DB."
[ -d "$SERVICE_DIR" ] || die "Service API StarDesk Custom tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API StarDesk Custom tidak ditemukan."
grep -q "^PORT=$API_PORT$" "$ENV_FILE" || die "API target bukan port khusus StarDesk Custom 8789."
grep -q "androiddb_v0_admin_agent_pair_manual" "$API_FILE" || die "RPC pairing manual Agent tidak ditemukan."
grep -q "androiddb_v0_agent_enroll_request" "$API_FILE" || die "RPC enrollment Agent tidak ditemukan."
export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "API StarDesk Custom harus aktif."
wait_health || die "API 8789 atau database tidak sehat."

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
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."

DB_EXISTS="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_EXISTS" = "1" ] || die "Database $DB_NAME tidak ditemukan."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Owner database bukan $DB_OWNER_ROLE."
ROLE_CHECK="$(psql_admin -d postgres -Atqc "
SELECT
  (SELECT NOT rolsuper AND NOT rolcanlogin FROM pg_roles WHERE rolname='$DB_OWNER_ROLE')
  AND (SELECT NOT rolsuper AND NOT rolcanlogin FROM pg_roles WHERE rolname='$RUNTIME_ROLE')
  AND (SELECT NOT rolsuper AND rolcanlogin FROM pg_roles WHERE rolname='$API_DB_USER')
")"
[ "$ROLE_CHECK" = "t" ] || die "Role StarDesk Custom tidak sesuai isolation boundary."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  "androiddb_v0_042_agent_stop_meter_continuity|$RUNTIME_ROLE|$API_DB_USER"|"androiddb_v0_043_agent_reenrollment_after_revoke|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline DB wajib 042 Agent Stop + meter continuity; ditemukan: $META." ;;
esac
COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs DB harus tetap 1 Coin = Rp10; ditemukan $COIN_CONFIG."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-agent-043.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
MIGRATION="$TMP_DIR/043_agent_reenrollment_after_revoke.sql"
log "Mengambil migration 043 dari commit immutable $SOURCE_REF..."
curl --fail --location --silent --show-error \
  "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$SOURCE_REF/backend/android-db/migrations/043_agent_reenrollment_after_revoke.sql" \
  -o "$MIGRATION"
[ -s "$MIGRATION" ] || die "Migration 043 kosong."
grep -q "agent_devices_rental_pc_id_key" "$MIGRATION" || die "Migration tidak memiliki guard constraint PC lama."
grep -q "WHERE revoked_at IS NULL" "$MIGRATION" || die "Migration tidak membatasi satu Agent aktif per PC."
grep -q "ANDROIDDB_V0_AGENT_PC_ACTIVE_DUPLICATE" "$MIGRATION" || die "Preflight duplicate aktif tidak ditemukan."

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-agent-reenrollment-043.$STAMP.dump"
log "Membuat backup DB sebelum perubahan: $DB_BACKUP"
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB gagal/kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak lolos pemeriksaan."
chmod 600 "$DB_BACKUP"

log "Menerapkan migration 043. Record Agent revoked tetap disimpan; saldo/rental tidak disentuh."
{ printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } | psql_admin -d "$DB_NAME"

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='androiddb_v0.agent_devices'::regclass
      AND conname='agent_devices_rental_pc_id_key'
  )
  AND EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE schemaname='androiddb_v0'
      AND indexname='androiddb_v0_agent_devices_one_active_pc_uidx'
      AND indexdef ILIKE '%UNIQUE INDEX%'
      AND indexdef ILIKE '%WHERE (revoked_at IS NULL)%'
  )
  AND (SELECT coin_scale=1 AND coin_price_rupiah=10
       FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)
")"
[ "$POSTCHECK" = "t" ] || die "Post-check migration 043 gagal. Backup tersimpan di $DB_BACKUP."

psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_043_agent_reenrollment_after_revoke',
    source_ref=:'source_ref'
WHERE singleton
  AND runtime_role='$RUNTIME_ROLE'
  AND api_login_role='$API_DB_USER';
SQL

log "Migration 043 berhasil. API 8789 tidak perlu diubah/restart."
log "Satu Agent non-revoked tetap dijaga per rental PC; record revoked lama dipertahankan."
log "Backup database: $DB_BACKUP"
