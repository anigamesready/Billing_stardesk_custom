#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB 042: Agent Stop + Coin meter continuity.
# Adds only the 042 DB function patch. Does not modify server.mjs, API 8789,
# legacy Billing DB/API, Coin balances/lots, reseller or partner records.

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || {
  printf '[STAR-DESK-AGENT-042] STOP: Khusus Termux Android.\n' >&2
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

# Immutable Git commit with migration 042 and its QA contract.
SOURCE_REF="f3e0035daa2ec418a7c9e87474d7c023bb63d918"
EXPECTED_MIGRATION_BLOB="9efbb27489a0051427905ef9e9da4f89eec18d4e"
EXPECTED_API_BLOB="812f51b1c4d2b8ac74f5886bec035278bc13dc99"
ALTERNATE_API_BLOB="f412f9d0c0466193b2b98a7c4e5efe57d4003790"

log(){ printf '[STAR-DESK-AGENT-042] %s\n' "$*"; }
die(){ printf '[STAR-DESK-AGENT-042] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
git_blob_sha(){
  local file="$1" size
  size="$(wc -c < "$file" | tr -d '[:space:]')"
  { printf 'blob %s\0' "$size"; cat "$file"; } | sha1sum | awk '{print $1}'
}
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

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl tar sha1sum sv grep date mkdir cp rm mv chmod mktemp find wc tr awk readlink; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "Source commit pin tidak valid."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Script tidak menyalakan PostgreSQL."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap. Script tidak me-restart PostgreSQL."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API StarDesk Custom tidak ditemukan."
grep -q "^PORT=$API_PORT$" "$ENV_FILE" || die "API target bukan port khusus StarDesk Custom 8789."
export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API StarDesk Custom harus aktif."

# Refuse to proceed if the required DB040 RPC routes are not in the local API.
for rpc in androiddb_v0_agent_pending_stop androiddb_v0_agent_confirm_stop androiddb_v0_agent_stardesk_session_event_v2; do
  grep -q "$rpc" "$API_FILE" || die "Route $rpc tidak ditemukan di API lokal. Jangan pasang Agent 0.3.0 sebelum API DB040 diperbaiki."
done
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
  "androiddb_v0_040_remote_coin_session_safety|$RUNTIME_ROLE|$API_DB_USER"|
  "androiddb_v0_041_partner_admin_reporting_recovery|$RUNTIME_ROLE|$API_DB_USER"|
  "androiddb_v0_042_agent_stop_meter_continuity|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline DB wajib 040, 041 partner/admin reporting recovery, atau 042; ditemukan: $META." ;;
esac

# DB 041 may contain later Admin/Partner changes. Before taking a backup or
# applying DDL, prove the two target Agent RPC definitions still have the
# exact 032-era markers that migration 042 safely rewrites. If they differ,
# stop without touching the database.
TICK_MARKERS="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  position(E'IF coalesce(d.stardesk_session_state,\\x27unknown\\x27)<>\\x27active\\x27 THEN' IN pg_get_functiondef('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)'::regprocedure))>0
  AND position(E'IF clock_timestamp()-s.last_billed_at>interval \\\x2745 seconds\\\x27 THEN' IN pg_get_functiondef('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)'::regprocedure))>0
")"
[ "$TICK_MARKERS" = "t" ] || die "DB tick function tidak cocok dengan marker migration 042. Tidak ada perubahan dilakukan."

EVENT_MARKER="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT position('ELSIF event_name='||quote_literal('monitor_lost')||' THEN' IN
  pg_get_functiondef('api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)'::regprocedure))>0
")"
[ "$EVENT_MARKER" = "t" ] || die "DB Agent event function tidak cocok dengan marker migration 042. Tidak ada perubahan dilakukan."
COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Konfigurasi Coin bukan 1|10; ditemukan $COIN_CONFIG."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-agent-042.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
ARCHIVE="$TMP_DIR/source.tar.gz"
log "Mengambil source migration 042 dari commit immutable $SOURCE_REF..."
curl --fail --location --silent --show-error \
  "https://codeload.github.com/anigamesready/Billing_stardesk_custom/tar.gz/$SOURCE_REF" -o "$ARCHIVE"
tar -tzf "$ARCHIVE" >/dev/null
tar -xzf "$ARCHIVE" -C "$TMP_DIR"
SOURCE_ROOT="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -print -quit)"
[ -n "$SOURCE_ROOT" ] || die "Arsip source tidak memiliki root directory."
SOURCE_MIGRATION="$SOURCE_ROOT/backend/android-db/migrations/042_agent_stop_meter_continuity.sql"
SOURCE_API="$SOURCE_ROOT/backend/android-db/server/server.mjs"
[ -s "$SOURCE_MIGRATION" ] && [ -s "$SOURCE_API" ] || die "Migration/API tidak ditemukan pada source pin."
[ "$(git_blob_sha "$SOURCE_MIGRATION")" = "$EXPECTED_MIGRATION_BLOB" ] || die "Checksum migration 042 tidak cocok."
API_SOURCE_BLOB="$(git_blob_sha "$SOURCE_API")"
[ "$API_SOURCE_BLOB" = "$EXPECTED_API_BLOB" ] || [ "$API_SOURCE_BLOB" = "$ALTERNATE_API_BLOB" ] || die "API source pin tidak cocok dengan DB040/041 RPC contract."
grep -q "continue_until_agent_disconnect_confirmation" "$SOURCE_MIGRATION" || die "Meter continuity patch tidak ditemukan."
grep -q "ANDROIDDB_V0_COIN_METER_CONTINUITY_MARKER_MISSING" "$SOURCE_MIGRATION" || die "Guard patch tick tidak ditemukan."
node --check "$SOURCE_API" || die "server.mjs source pin tidak lolos syntax check."

if [ "$META" = "androiddb_v0_042_agent_stop_meter_continuity|$RUNTIME_ROLE|$API_DB_USER" ]; then
  log "Migration 042 sudah tercatat. Menjalankan post-check tanpa mengulang perubahan."
else
  STAMP="$(date +%Y%m%d-%H%M%S)"
  BACKUP_DIR="$APP_DIR/backups/database"
  mkdir -p "$BACKUP_DIR"
  DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-agent-stop-meter-042.$STAMP.dump"
  log "Membuat backup DB sebelum migration: $DB_BACKUP"
  pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
    --format=custom --no-owner --no-acl --file="$DB_BACKUP"
  [ -s "$DB_BACKUP" ] || die "Backup DB gagal/kosong."
  pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak lolos verifikasi."
  chmod 600 "$DB_BACKUP"

  log "Menerapkan migration 042 pada database $DB_NAME..."
  {
    printf "SET lock_timeout='10s';\n"
    printf "SET statement_timeout='10min';\n"
    printf "SET ROLE %s;\n" "$DB_OWNER_ROLE"
    cat "$SOURCE_MIGRATION"
  } | psql_admin -d "$DB_NAME"
fi

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  (SELECT schema_version='androiddb_v0_042_agent_stop_meter_continuity'
     AND runtime_role='$RUNTIME_ROLE' AND api_login_role='$API_DB_USER'
   FROM private.stardesk_custom_install_meta WHERE singleton)
  AND to_regprocedure('api.androiddb_v0_agent_pending_stop(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_confirm_stop(text,uuid,uuid)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)') IS NOT NULL
  AND (
    SELECT (
      length(pg_get_functiondef('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)'::regprocedure))
      - length(replace(pg_get_functiondef('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)'::regprocedure),'IF FALSE THEN',''))
    ) / length('IF FALSE THEN') = 2
  )
  AND position('continue_until_agent_disconnect_confirmation' IN
    pg_get_functiondef('api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)'::regprocedure)) > 0
  AND (SELECT coin_scale=1 AND coin_price_rupiah=10
       FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)
")"
[ "$POSTCHECK" = "t" ] || die "Post-check migration 042 gagal. Periksa log; backup tersedia di $APP_DIR/backups/database."

psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET source_ref=:'source_ref'
WHERE singleton
  AND schema_version='androiddb_v0_042_agent_stop_meter_continuity'
  AND runtime_role='$RUNTIME_ROLE'
  AND api_login_role='$API_DB_USER';
SQL

wait_health || die "API/DB health check gagal setelah migration. API tidak diubah oleh script."
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API tidak lagi berjalan."

# Confirm that the live API exposes each protected DB040 Stop RPC and rejects
# unauthenticated calls with AUTH_REQUIRED (not RPC_NOT_ALLOWED).
for rpc in \
  androiddb_v0_agent_pending_stop \
  androiddb_v0_agent_confirm_stop \
  androiddb_v0_agent_stardesk_session_event_v2; do
  RESPONSE="$TMP_DIR/rpc-$rpc.json"
  CODE="$(curl --silent --show-error --connect-timeout 2 --max-time 5 \
    -o "$RESPONSE" -w '%{http_code}' \
    -X POST "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" \
    -H 'Content-Type: application/json' -d '{}')"
  [ "$CODE" = "401" ] || die "RPC $rpc tidak masuk allowlist (HTTP $CODE)."
  grep -q 'AUTH_REQUIRED' "$RESPONSE" || die "RPC $rpc tidak mengembalikan AUTH_REQUIRED."
done

log "BERHASIL: DB 042 aktif. Meter tidak berhenti hanya karena host_state UNKNOWN atau UI monitor timeout."
log "Sesi CONNECTED tetap ditagih sampai Agent berhasil melakukan Disconnect dan RPC confirm_stop disetujui DB."
log "API 8789, PostgreSQL, legacy Billing API, wallet/lot, Partner/Reseller dan Worker tidak disentuh."
log "Source commit: $SOURCE_REF"
