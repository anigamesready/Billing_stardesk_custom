#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB056 — one WoL Relay may serve multiple PCs.
# DB-only: no API source, login, Coin, session guard, Agent, relay token,
# Cloudflare Worker, PostgreSQL service, or legacy API/port 8788 changes.
TAG="[STAR-DESK-WOL-MULTI-PC-056]"
log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/sv" ] || die "Jalankan dari Termux Android."

APP_DIR="$HOME/ani-games-stardesk-custom-v0"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
SERVER_DIR="$APP_DIR/server"
ENV_FILE="$SERVER_DIR/.env"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
PG_ADMIN_USER=""
RUN_MODE="${1:---audit}"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-wol-multi-pc-056.$STAMP.dump"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/wol-multi-pc-056.XXXXXX")"

SOURCE_REF="2e7df1ecd0d996679064d974bf174c2c56ad5d6f"
EXPECTED_MIGRATION_BLOB="867d7507ff27e6560745e87080e3c8117b6622d9"
MIGRATION_PATH="backend/android-db/migrations/056_wol_relay_multi_pc_binding.sql"

cleanup(){ [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT INT TERM
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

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

case "$RUN_MODE" in
  --audit|--apply) ;;
  *) die "Gunakan --audit atau --apply." ;;
esac

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/sv" ] || die "Jalankan dari Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready curl sha1sum sv grep readlink date mkdir chmod mktemp rm wc tr awk; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -s "$ENV_FILE" ] && [ -s "$SERVER_DIR/server.mjs" ] || die "API StarDesk Custom tidak ditemukan."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API lokal bukan port khusus StarDesk Custom 8789."
export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API harus sedang run."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Script tidak menyalakan PostgreSQL."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap. Tidak ada restart otomatis."
health_check || die "API 8789 atau database belum sehat. Tidak ada perubahan."

for candidate in "$(id -un)" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres \
      -Atqc "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
ACTUAL_PGDATA="$(readlink -f "$(psql_admin -d postgres -Atqc 'SHOW data_directory')")"
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik $DB_OWNER_ROLE."
ROLE_COUNT="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname IN ('$DB_OWNER_ROLE','$RUNTIME_ROLE','$API_DB_USER')")"
[ "$ROLE_COUNT" = "3" ] || die "Role khusus StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
EXPECTED_META="androiddb_v0_048_agent_pulse_request_batch|AGENT_PULSE_REQUEST_BATCH_048|$RUNTIME_ROLE|$API_DB_USER"
[ "$META" = "$EXPECTED_META" ] || die "Metadata instalasi berbeda dari baseline StarDesk Custom: $META"

OBJECTS_OK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regclass('androiddb_v0.rental_pcs') IS NOT NULL AND
  to_regclass('androiddb_v0.wol_relays') IS NOT NULL AND
  to_regclass('androiddb_v0.wol_relay_pair_codes') IS NOT NULL AND
  to_regclass('androiddb_v0.wol_relay_binding_events') IS NOT NULL AND
  to_regclass('androiddb_v0.audit_events') IS NOT NULL AND
  to_regprocedure('api.androiddb_v0_agent_pair_wol_relay(text,text)') IS NOT NULL")"
[ "$OBJECTS_OK" = "t" ] || die "Objek DB049 WoL Multi-Relay tidak lengkap."

PAIR_OWNER="$(psql_admin -d "$DB_NAME" -Atqc "SELECT pg_get_userbyid(proowner) FROM pg_proc WHERE oid='api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure")"
[ "$PAIR_OWNER" = "$DB_OWNER_ROLE" ] || die "Owner RPC pairing bukan $DB_OWNER_ROLE."

ACTOR_DEF="$(psql_admin -d "$DB_NAME" -Atqc "SELECT pg_get_constraintdef(c.oid) FROM pg_constraint c WHERE c.conrelid='androiddb_v0.audit_events'::regclass AND c.contype='c' AND pg_get_constraintdef(c.oid) ILIKE '%actor_family%'")"
[ -n "$ACTOR_DEF" ] || die "CHECK actor_family tidak ditemukan."
for family in admin client host system agent; do
  printf '%s' "$ACTOR_DEF" | grep -qi "$family" || die "Constraint actor_family belum memuat $family (pastikan DB051 telah diterapkan)."
done

INDEX_STATE="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('androiddb_v0.androiddb_v0_wol_relay_one_pc_uq') IS NOT NULL")"
PAIR_GUARD_STATE="$(psql_admin -d "$DB_NAME" -Atqc "SELECT position('WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC' IN pg_get_functiondef('api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure))>0")"
log "DB target: $DB_NAME | metadata: DB048 baseline marker (rilis DB055 tetap dipertahankan)."
log "Batas satu-PC-per-relay index ada: $INDEX_STATE | guard pairing lama ada: $PAIR_GUARD_STATE"
log "Tidak ada perubahan pada pairing/token existing, Agent, Coin, sesi, API, Cloudflare, atau port 8788."

MIGRATION="$TMP_DIR/056_wol_relay_multi_pc_binding.sql"
MIGRATION_URL="https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$SOURCE_REF/$MIGRATION_PATH"
curl --fail --location --silent --show-error --connect-timeout 10 --max-time 60 "$MIGRATION_URL" -o "$MIGRATION"
[ -s "$MIGRATION" ] || die "Migration DB056 kosong."
[ "$(git_blob_sha "$MIGRATION")" = "$EXPECTED_MIGRATION_BLOB" ] || die "Checksum migration DB056 tidak cocok."
log "Source migration DB056 lolos verifikasi SHA-1 Git blob."

if [ "$RUN_MODE" = "--audit" ]; then
  log "AUDIT-ONLY selesai. Database, file API, Agent, dan service tidak diubah."
  exit 0
fi

printf '%s\n' "Perubahan akan menghapus hanya batas satu-relay-satu-PC dan mengganti RPC pairing."
printf '%s\n' "Backup DB wajib dibuat; API/PostgreSQL tidak akan di-restart."
printf '%s\n' "Ketik APPLY-STAR-DESK-WOL-MULTI-PC-056 untuk lanjut:"
IFS= read -r confirmation </dev/tty
[ "$confirmation" = "APPLY-STAR-DESK-WOL-MULTI-PC-056" ] || die "Konfirmasi tidak cocok. Database tidak disentuh."

mkdir -p "$BACKUP_DIR"
log "Membuat backup PostgreSQL custom sebelum perubahan..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database gagal/kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database tidak lolos verifikasi."
chmod 600 "$DB_BACKUP"
log "Backup terverifikasi: $DB_BACKUP"

log "Menerapkan DB056 dalam satu transaksi PostgreSQL..."
{ printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } | psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regclass('androiddb_v0.androiddb_v0_wol_relay_one_pc_uq') IS NULL AND
  position('WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC' IN pg_get_functiondef('api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure))=0 AND
  position('FOR UPDATE' IN pg_get_functiondef('api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure))>0 AND
  has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_agent_pair_wol_relay(text,text)','EXECUTE')")"
[ "$POSTCHECK" = "t" ] || die "Post-check DB056 gagal. Backup tersedia: $DB_BACKUP."

META_AFTER="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
[ "$META_AFTER" = "$EXPECTED_META" ] || die "Metadata instalasi berubah tanpa izin. Backup tersedia: $DB_BACKUP."
health_check || die "API/DB health gagal setelah migrasi. API tidak akan di-restart otomatis."

log "BERHASIL: satu WoL Relay sekarang dapat dipasangkan ke beberapa PC."
log "Setiap PC tetap menyimpan satu relay terpilih; revokasi relay tetap melepas seluruh PC yang terikat."
log "Agent Desktop dan API tidak perlu rebuild/restart untuk perubahan pairing database ini."
log "API 8789 dan PostgreSQL tidak di-restart. Legacy port 8788 tidak disentuh."
log "Backup database: $DB_BACKUP"
