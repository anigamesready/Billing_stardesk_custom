#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

log(){ printf '[STAR-DESK-OWNER-PRO-047] %s\n' "$*"; }
die(){ printf '[STAR-DESK-OWNER-PRO-047] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="c35ad2864d86e552a1aa47587bd240c2d91cc9d4"
EXPECTED_SERVER_BLOB="9f606d0aea7d10a5c06d4104ea54932bd3fa2560"
EXPECTED_046_BLOB="4fd29769169a9717fc422c8becdee5b53d955f23"
EXPECTED_047_BLOB="9715bb030d37d700e35d0e4247306f25f172ab3c"
EXPECTED_PREFLIGHT_BLOB="5e283d91e85aa33c886a333f6c5464ce09452a06"
EXPECTED_POSTFLIGHT_BLOB="c4eaa7592de52388d6f0c832edffaab845ba7d83"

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
STAMP="$(date +%Y%m%d-%H%M%S)"
TMP_DIR=""
DB_BACKUP=""
SERVER_BACKUP=""

for bin in psql pg_isready pg_dump pg_restore node curl sha1sum sha256sum sv grep date mkdir cp mv chmod mktemp rm readlink seq awk wc tr; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia di Termux."
done

psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum aktif; script tidak akan menyalakan/restart PostgreSQL."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API/.env StarDesk Custom tidak ditemukan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die "PORT di .env harus didefinisikan tepat satu kali."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API lokal bukan port khusus StarDesk Custom 8789."
export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API StarDesk Custom harus sudah berjalan."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath, expectedDb, expectedUser] = process.argv.slice(2);
const lines = readFileSync(envPath, "utf8").split(/\r?\n/);
const entries = lines.filter(line => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(line));
if (entries.length !== 1) process.exit(2);
const raw = entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/, "").trim().replace(/^(['"])(.*)\1$/, "$2");
try {
  const url = new URL(raw);
  const db = decodeURIComponent(url.pathname.replace(/^\/+/, ""));
  const user = decodeURIComponent(url.username);
  const host = url.hostname.toLowerCase();
  const localHost = ["127.0.0.1","localhost","::1"].includes(host);
  const localPort = !url.port || url.port === "5432";
  process.stdout.write(db===expectedDb && user===expectedUser && localHost && localPort ? "t" : "f");
} catch { process.stdout.write("f"); }
NODE
)" || die "DATABASE_URL di service tidak dapat diverifikasi."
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

[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] || die "Database $DB_NAME tidak ditemukan."
[ "$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")" = "$DB_OWNER_ROLE" ] || die "Owner database bukan $DB_OWNER_ROLE."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role DB owner tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role runtime tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$API_DB_USER' AND rolcanlogin")" = "1" ] || die "Role API login tidak sesuai."

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
case "$META" in
  "androiddb_v0_044_admin_daily_rental_pc_schedule|ADMIN_DAILY_RENTAL_PC_SCHEDULE_044|$RUNTIME_ROLE|$API_DB_USER"|"androiddb_v0_044_admin_daily_rental_pc_schedule|REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline wajib DB044 native Coin, opsional Remote 045. Ditemukan: $META" ;;
esac
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")" = "1|10" ] || die "Kurs DB bukan 1 Coin = Rp10."

for relation in androiddb_v0.partner_profiles androiddb_v0.coin_session_billing_events androiddb_v0.coin_lots androiddb_v0.coin_wallets androiddb_v0.coin_rental_sessions androiddb_v0.rental_pcs; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$relation') IS NOT NULL")" = "t" ] || die "Relasi wajib tidak ditemukan: $relation"
done
for fn in private.androiddb_v0_require_partner\(text\) private.androiddb_v0_require_admin\(text\) private.androiddb_v0_coin_projected_end_at\(uuid\) api.androiddb_v0_remote_dashboard\(text\); do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('$fn') IS NOT NULL")" = "t" ] || die "Function wajib tidak ditemukan: $fn"
done
OWNER_TABLES="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='androiddb_v0' AND c.relkind IN ('r','p') AND c.relname IN ('owner_pc_assignments','owner_fee_policies','owner_pc_revenue_ledger','owner_claim_requests','owner_audit_events')")"
[ "$OWNER_TABLES" = "0" ] || die "Owner Pro schema sudah ada/parsial ($OWNER_TABLES dari 5 tabel). Jangan rerun; audit postflight dahulu."
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_trigger WHERE tgname='androiddb_v0_owner_revenue_after_coin_billing' AND NOT tgisinternal")" = "0" ] || die "Trigger Owner Pro sudah ada tanpa tabel; perlu audit manual."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/owner-pro-047.XXXXXX")"
cleanup(){ [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT

download_pinned(){
  local path="$1" expected="$2" dest="$3" actual
  curl -4 --fail --location --silent --show-error \
    "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/$path" -o "$dest"
  [ -s "$dest" ] || die "Download source kosong: $path"
  actual="$({ printf 'blob %s\0' "$(wc -c < "$dest" | tr -d '[:space:]')"; cat "$dest"; } | sha1sum | awk '{print $1}')"
  [ "$actual" = "$expected" ] || die "Hash Git blob tidak cocok untuk $path."
}

log "Mengambil source immutable $SOURCE_REF dan memverifikasi Git blob..."
NEW_SERVER="$TMP_DIR/server.mjs"
MIGRATION_046="$TMP_DIR/046_owner_pro_pc_revenue_claims.sql"
MIGRATION_047="$TMP_DIR/047_coin_meter_total_lots_fifo_projection.sql"
PREFLIGHT="$TMP_DIR/preflight.sql"
POSTFLIGHT="$TMP_DIR/postflight.sql"
download_pinned "backend/android-db/server/server.mjs" "$EXPECTED_SERVER_BLOB" "$NEW_SERVER"
download_pinned "backend/android-db/migrations/046_owner_pro_pc_revenue_claims.sql" "$EXPECTED_046_BLOB" "$MIGRATION_046"
download_pinned "backend/android-db/migrations/047_coin_meter_total_lots_fifo_projection.sql" "$EXPECTED_047_BLOB" "$MIGRATION_047"
download_pinned "backend/android-db/deploy/owner-pro-046-047/preflight.sql" "$EXPECTED_PREFLIGHT_BLOB" "$PREFLIGHT"
download_pinned "backend/android-db/deploy/owner-pro-046-047/postflight.sql" "$EXPECTED_POSTFLIGHT_BLOB" "$POSTFLIGHT"
node --check "$NEW_SERVER" || die "server.mjs baru gagal node --check."
for rpc in androiddb_v0_owner_context androiddb_v0_owner_pc_list androiddb_v0_owner_active_sessions androiddb_v0_owner_reports androiddb_v0_owner_history androiddb_v0_owner_claim_create androiddb_v0_admin_owner_directory androiddb_v0_admin_owner_fee_get androiddb_v0_admin_owner_fee_set androiddb_v0_admin_owner_assign_pc androiddb_v0_admin_owner_unassign_pc androiddb_v0_admin_owner_claims androiddb_v0_admin_owner_claim_action; do
  grep -Fq "$rpc:" "$NEW_SERVER" || die "RPC Owner Pro $rpc tidak ada di API source."
done

BASE_RPCS="androiddb_v0_admin_dashboard androiddb_v0_agent_heartbeat androiddb_v0_admin_partner_profiles androiddb_v0_admin_partner_claims androiddb_v0_admin_pc_schedule androiddb_v0_admin_daily_rental_report androiddb_v0_admin_reporting_summary androiddb_v0_admin_partner_reporting_summary androiddb_v0_agent_confirm_stop androiddb_v0_agent_stardesk_session_event_v2"
for rpc in $BASE_RPCS; do
  grep -Fq "$rpc:" "$NEW_SERVER" || die "RPC StarDesk existing $rpc tidak ada di API source baru."
done
grep -Fq 'name === "androiddb_v0_agent_sync_stardesk_pairing"' "$NEW_SERVER" || die "Route pairing Agent existing tidak ada di API source baru."
for rpc in $BASE_RPCS; do
  grep -Fq "$rpc:" "$API_FILE" || die "API terpasang saat ini tidak memuat RPC baseline $rpc; stop agar tidak menimpa source yang berbeda."
done
grep -Fq 'name === "androiddb_v0_agent_sync_stardesk_pairing"' "$API_FILE" || die "API terpasang saat ini tidak memuat route pairing Agent; stop untuk audit manual."

log "Menjalankan preflight DB read-only..."
psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$PREFLIGHT"

DB_BACKUP_DIR="$APP_DIR/backups/database"
API_BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$DB_BACKUP_DIR" "$API_BACKUP_DIR"
DB_BACKUP="$DB_BACKUP_DIR/stardesk_custom_v0.before-owner-pro-046-047.$STAMP.dump"
SERVER_BACKUP="$API_BACKUP_DIR/server.mjs.before-owner-pro-046-047.$STAMP"
[ ! -e "$DB_BACKUP" ] && [ ! -e "$SERVER_BACKUP" ] || die "Nama file backup sudah ada; jalankan ulang pada waktu berbeda."
log "Membuat full custom-format backup database StarDesk Custom..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -f "$DB_BACKUP" "$DB_NAME"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB gagal diverifikasi."
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
chmod 600 "$DB_BACKUP" "$DB_BACKUP.sha256"
log "Backup DB terverifikasi: $DB_BACKUP"

log "Menerapkan DB046 Owner Pro..."
psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_046"
log "Menerapkan DB047 Coin Meter multi-lot..."
psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_047"
log "Memeriksa postflight schema, RPC grants, trigger dan helper..."
psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$POSTFLIGHT"

log "Membuat backup API sebelum penggantian..."
cp -p "$API_FILE" "$SERVER_BACKUP"
[ -s "$SERVER_BACKUP" ] || die "Backup server.mjs gagal."
chmod 600 "$SERVER_BACKUP"
NEW_SERVER_STAGE="$API_DIR/server.ownerpro047.tmp.mjs"
cp "$NEW_SERVER" "$NEW_SERVER_STAGE"
chmod 600 "$NEW_SERVER_STAGE"
node --check "$NEW_SERVER_STAGE" || die "File API staging gagal node --check."

restore_api(){
  cp -p "$SERVER_BACKUP" "$API_FILE"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
}
rollback_and_stop(){
  restore_api
  die "$1 API lama dipulihkan. DB046/047 tetap additive; backup DB: $DB_BACKUP"
}
mv -f "$NEW_SERVER_STAGE" "$API_FILE" || rollback_and_stop "Tidak bisa memasang API baru."
node --check "$API_FILE" || rollback_and_stop "API baru gagal node --check."

log "Restart hanya service $SERVICE_NAME (port 8789), PostgreSQL tidak disentuh..."
"$PREFIX/bin/sv" restart "$SERVICE_NAME" || rollback_and_stop "Restart API gagal."

HEALTH=""
for attempt in $(seq 1 20); do
  HEALTH="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 4 "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
  if printf '%s' "$HEALTH" | grep -q '"api":"online"' && printf '%s' "$HEALTH" | grep -q '"database":"online"'; then break; fi
  sleep 1
done
if ! printf '%s' "$HEALTH" | grep -q '"api":"online"' || ! printf '%s' "$HEALTH" | grep -q '"database":"online"'; then
  rollback_and_stop "Health API/database gagal di port 8789."
fi

OWNER_RPCS="
androiddb_v0_admin_dashboard
androiddb_v0_agent_heartbeat
androiddb_v0_admin_partner_profiles
androiddb_v0_admin_partner_claims
androiddb_v0_admin_pc_schedule
androiddb_v0_admin_daily_rental_report
androiddb_v0_admin_reporting_summary
androiddb_v0_admin_partner_reporting_summary
androiddb_v0_agent_confirm_stop
androiddb_v0_agent_stardesk_session_event_v2
androiddb_v0_agent_sync_stardesk_pairing
androiddb_v0_owner_context
androiddb_v0_owner_pc_list
androiddb_v0_owner_active_sessions
androiddb_v0_owner_reports
androiddb_v0_owner_history
androiddb_v0_owner_claim_create
androiddb_v0_admin_owner_directory
androiddb_v0_admin_owner_fee_get
androiddb_v0_admin_owner_fee_set
androiddb_v0_admin_owner_assign_pc
androiddb_v0_admin_owner_unassign_pc
androiddb_v0_admin_owner_claims
androiddb_v0_admin_owner_claim_action
"
for rpc in $OWNER_RPCS; do
  RESPONSE="$TMP_DIR/rpc-$rpc.json"
  CODE="$(curl --silent --show-error --connect-timeout 2 --max-time 5 -o "$RESPONSE" -w '%{http_code}' \
    -X POST "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" \
    -H 'Content-Type: application/json' -d '{}' || true)"
  [ "$CODE" = "401" ] || rollback_and_stop "Owner RPC $rpc gagal protected-route test (HTTP $CODE)."
  grep -q 'AUTH_REQUIRED' "$RESPONSE" || rollback_and_stop "Owner RPC $rpc tidak menolak request tanpa token."
done

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || rollback_and_stop "Service API tidak lagi berjalan."
API_HASH="$(sha256sum "$API_FILE" | awk '{print $1}')"
RPC_COUNT="$(printf '%s\n' "$OWNER_RPCS" | grep -c .)"
log "BERHASIL: DB046 + DB047 aktif; API 8789 sehat; $RPC_COUNT Owner RPC protected-route checks lolos."
log "DB backup: $DB_BACKUP"
log "DB backup SHA256: $(cat "$DB_BACKUP.sha256")"
log "API backup: $SERVER_BACKUP"
log "API SHA256: $API_HASH"
log "PostgreSQL, DB lama, API 8788, Relay/Worker, pairing dan Coin debit FIFO tidak di-restart/diubah."
log "Pasang APK SAFE-TEST setelah tes login Admin/Owner dan RPC live dinyatakan lulus."
