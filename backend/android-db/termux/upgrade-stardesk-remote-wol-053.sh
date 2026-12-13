#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

TAG="[STAR-DESK-REMOTE-WOL-053]"
log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux."
[ -r /dev/tty ] || die "Jalankan dari Termux interaktif."
BUNDLE_SOURCE_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
BUNDLE_PACKAGE_ROOT="$(cd "$BUNDLE_SOURCE_ROOT/.." && pwd)"
MANIFEST="$BUNDLE_PACKAGE_ROOT/SHA256SUMS.txt"

DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
API_DIR="$APP_DIR/server"
ENV_FILE="$API_DIR/.env"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0-before-remote-wol-053-$STAMP.dump"
SERVER_BACKUP="$BACKUP_DIR/server-files-before-remote-wol-053-$STAMP.tar.gz"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/remote-wol-053.XXXXXX")"
ROLLBACK_ENABLED=0
SERVER_CHANGED=0

cleanup(){ [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
rollback(){
  local original=$?
  if [ "$ROLLBACK_ENABLED" = "1" ]; then
    log "GAGAL. Memulihkan database dari backup terverifikasi dan file API sebelumnya..."
    if [ -s "$DB_BACKUP" ]; then
      pg_restore -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" --clean --if-exists --exit-on-error -d "$DB_NAME" "$DB_BACKUP" || log "PERINGATAN: pemulihan DB gagal; backup tetap disimpan di $DB_BACKUP"
    fi
    if [ "$SERVER_CHANGED" = "1" ] && [ -s "$SERVER_BACKUP" ]; then
      tar -xzf "$SERVER_BACKUP" -C "$APP_DIR" || log "PERINGATAN: pemulihan file API gagal; backup tetap disimpan."
    fi
    export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    log "Pemeriksaan pemulihan: $DB_BACKUP"
  fi
  cleanup
  exit "$original"
}
trap rollback EXIT INT TERM

for bin in psql pg_isready pg_dump pg_restore node curl sha256sum sha1sum sv grep date mkdir cp tar readlink awk wc tr cmp sleep; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia. Script tidak memasang/memperbarui paket."
done
[ -s "$MANIFEST" ] || die "SHA256SUMS.txt paket tidak ditemukan. Jangan jalankan paket yang tidak utuh."

verify_bundle_file(){
  local rel="$1"
  (cd "$BUNDLE_PACKAGE_ROOT" && grep -F "  $rel" "$MANIFEST" | sha256sum -c - >/dev/null) || die "SHA256 paket tidak cocok/entri tidak ada: $rel"
}
MIGRATIONS=(
  045_remote_public_pc_session_estimate.sql
  045_partner_remote_public_pc_session_estimate.sql
  046_owner_pro_pc_revenue_claims.sql
  047_coin_meter_total_lots_fifo_projection.sql
  048_agent_pulse_request_batch.sql
  049_androiddb_v0_wol_multirelay.sql
  050_agent_sleep_command.sql
  051_agent_hibernate_auto_power_policy.sql
  052_remote_client_wol_power_on.sql
  053_partner_first_five_topups_turnover.sql
)
for file in "${MIGRATIONS[@]}"; do
  verify_bundle_file "source/backend/android-db/migrations/$file"
  [ -s "$BUNDLE_SOURCE_ROOT/backend/android-db/migrations/$file" ] || die "Migrasi hilang: $file"
done
verify_bundle_file "source/backend/android-db/server/server.mjs"
verify_bundle_file "source/backend/android-db/server/agent-event-rate-limit.mjs"
node --check "$BUNDLE_SOURCE_ROOT/backend/android-db/server/server.mjs"
node --check "$BUNDLE_SOURCE_ROOT/backend/android-db/server/agent-event-rate-limit.mjs"

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL yang sudah berjalan tidak siap. Script tidak akan menyalakan/restart PostgreSQL."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_DIR/server.mjs" ] || die "API StarDesk Custom tidak lengkap."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die ".env harus memiliki tepat satu PORT."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "Port API bukan $API_PORT."
export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API StarDesk Custom harus sedang berjalan."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath, expectedDb, expectedUser] = process.argv.slice(2);
const entries = readFileSync(envPath,"utf8").split(/\r?\n/).filter(x => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(x));
if (entries.length !== 1) process.exit(2);
const raw = entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/,"").trim().replace(/^(['"])(.*)\1$/,"$2");
try {
 const u = new URL(raw);
 const db = decodeURIComponent(u.pathname.replace(/^\/+\/,""));
 const host = u.hostname.toLowerCase();
 process.stdout.write(db===expectedDb && decodeURIComponent(u.username)===expectedUser &&
   ["127.0.0.1","localhost","::1"].includes(host) && (!u.port || u.port==="5432") ? "t":"f");
} catch { process.stdout.write("f"); }
NODE
)" || die "DATABASE_URL lokal tidak dapat diverifikasi."
[ "$DB_URL_OK" = "t" ] || die "DATABASE_URL bukan login lokal stardesk_v0_login ke stardesk_custom_v0."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
[ -n "$EXPECTED_PGDATA" ] || die "PGDATA Termux tidak dapat dipastikan."
for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."
ACTUAL_PGDATA="$(readlink -f "$(psql_admin -d postgres -Atqc 'SHOW data_directory')")"
[ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif berbeda dari PGDATA Termux."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] || die "Database target $DB_NAME tidak ditemukan."
[ "$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")" = "$DB_OWNER_ROLE" ] || die "Owner database target tidak cocok."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role runtime tidak cocok."
[ "$(psql_admin -d postgres -Atqc "SELECT CASE WHEN rolcanlogin AND rolinherit AND NOT rolsuper THEN 1 ELSE 0 END FROM pg_roles WHERE rolname='$API_DB_USER'")" = "1" ] || die "Role API login tidak cocok."

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
case "$META" in
  "androiddb_v0_044_admin_daily_rental_pc_schedule|ADMIN_DAILY_RENTAL_PC_SCHEDULE_044|$RUNTIME_ROLE|$API_DB_USER"|
  "androiddb_v0_044_admin_daily_rental_pc_schedule|REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045|$RUNTIME_ROLE|$API_DB_USER"|
  "androiddb_v0_048_agent_pulse_request_batch|AGENT_PULSE_REQUEST_BATCH_048|$RUNTIME_ROLE|$API_DB_USER"|
  "androiddb_v0_048_agent_pulse_request_batch|PARTNER_5_TOPUP_CAP_053|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline bukan DB044/045 atau rilis 048/053 terdukung. Ditemukan: $META" ;;
esac
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")" = "1|10" ] || die "Kurs wajib 1 Coin = Rp10."
for rel in androiddb_v0.rental_pcs androiddb_v0.agent_devices androiddb_v0.coin_wallets androiddb_v0.coin_lots androiddb_v0.coin_rental_sessions remote_play.sessions; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$rel') IS NOT NULL")" = "t" ] || die "Relasi wajib hilang: $rel"
done
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')")" = "0" ] || die "Masih ada sesi Coin aktif. Tidak ada perubahan dilakukan."
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM remote_play.sessions WHERE status IN ('starting','active') AND settled_at IS NULL")" = "0" ] || die "Masih ada sesi Remote Play aktif. Tidak ada perubahan dilakukan."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role owner tidak sesuai."

log "Target lolos preflight: database khusus StarDesk, API loopback:8789, service $SERVICE_NAME."
log "Tidak menyentuh Worker/secret Cloudflare, Relay pairing, Android APK, Agent pairing, legacy port 8788 atau database legacy."
log "Migrasi yang akan diperiksa/dijalankan berurutan: ${MIGRATIONS[*]}"
if [ "${1:-}" != "--apply" ]; then
  log "DRY-RUN SELESAI. Tidak ada database/file/service diubah. Jalankan ulang dengan --apply hanya saat siap."
  exit 0
fi
printf 'Ketik APPLY-STAR-DESK-053 untuk membuat backup dan menerapkan rilis: ' > /dev/tty
read -r CONFIRM < /dev/tty
[ "$CONFIRM" = "APPLY-STAR-DESK-053" ] || die "Konfirmasi tidak cocok; tidak ada perubahan."

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
log "Membuat backup PostgreSQL custom format..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -d "$DB_NAME" -f "$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database kosong."
pg_restore -l "$DB_BACKUP" >/dev/null || die "Backup PostgreSQL tidak dapat dibaca."
tar -czf "$SERVER_BACKUP" -C "$APP_DIR" server
[ -s "$SERVER_BACKUP" ] || die "Backup source API gagal."
ROLLBACK_ENABLED=1

apply_sql(){
  local file="$1"
  log "Menerapkan $file ke $DB_NAME..."
  psql_admin -d "$DB_NAME" -f "$BUNDLE_SOURCE_ROOT/backend/android-db/migrations/$file"
}
CURRENT_SOURCE="$(printf '%s' "$META" | cut -d'|' -f2)"
if [ "$CURRENT_SOURCE" = "ADMIN_DAILY_RENTAL_PC_SCHEDULE_044" ]; then
  apply_sql "045_remote_public_pc_session_estimate.sql"
  apply_sql "045_partner_remote_public_pc_session_estimate.sql"
fi
apply_sql "046_owner_pro_pc_revenue_claims.sql"
apply_sql "047_coin_meter_total_lots_fifo_projection.sql"
apply_sql "048_agent_pulse_request_batch.sql"
apply_sql "049_androiddb_v0_wol_multirelay.sql"
apply_sql "050_agent_sleep_command.sql"
apply_sql "051_agent_hibernate_auto_power_policy.sql"
apply_sql "052_remote_client_wol_power_on.sql"
apply_sql "053_partner_first_five_topups_turnover.sql"

log "Memasang hanya dua file API yang berubah; .env, node_modules, Worker, secret dan Relay tidak disentuh."
cp "$BUNDLE_SOURCE_ROOT/backend/android-db/server/server.mjs" "$API_DIR/server.mjs.new"
cp "$BUNDLE_SOURCE_ROOT/backend/android-db/server/agent-event-rate-limit.mjs" "$API_DIR/agent-event-rate-limit.mjs.new"
mv "$API_DIR/server.mjs.new" "$API_DIR/server.mjs"
mv "$API_DIR/agent-event-rate-limit.mjs.new" "$API_DIR/agent-event-rate-limit.mjs"
SERVER_CHANGED=1
node --check "$API_DIR/server.mjs"
node --check "$API_DIR/agent-event-rate-limit.mjs"

log "Restart satu service target: $SERVICE_NAME"
"$PREFIX/bin/sv" restart "$SERVICE_NAME"
HEALTH_OK=0
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  if curl --fail --silent --show-error "http://127.0.0.1:$API_PORT/health" -o "$TMP_DIR/health.json"; then HEALTH_OK=1; break; fi
  sleep 2
done
[ "$HEALTH_OK" = "1" ] || die "Health API 8789 gagal; rollback DB dan file API akan dijalankan."
node --input-type=module - "$TMP_DIR/health.json" <<'NODE'
import { readFileSync } from "node:fs";
const data = JSON.parse(readFileSync(process.argv[2],"utf8"));
if (data.ok === false || data.status === "error") process.exit(1);
NODE
ROLLBACK_ENABLED=0
log "BERHASIL. DB/API StarDesk Custom diperbarui. Backup dipertahankan:"
log "  DB: $DB_BACKUP"
log "  API: $SERVER_BACKUP"
log "Tidak ada deployment Cloudflare atau perubahan pairing yang dilakukan."
cleanup
trap - EXIT INT TERM
