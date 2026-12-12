#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

log(){ printf '[STAR-DESK-AGENT-SLEEP-048] %s\n' "$*"; }
die(){ printf '[STAR-DESK-AGENT-SLEEP-048] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="61a39cbd50a65c3a066008274f2d4547a4d74c27"
EXPECTED_048_BLOB="ee5aa190e51fa47be10197c34f3693cf76588d2c"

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
ACTIVE_COIN_SESSIONS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')")"
ACTIVE_REMOTE_SESSIONS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM remote_play.sessions WHERE status IN ('starting','active') AND settled_at IS NULL")"
[ "$ACTIVE_COIN_SESSIONS" = "0" ] || die "Ada $ACTIVE_COIN_SESSIONS sesi Coin requested/connected. Akhiri sesi dulu."
[ "$ACTIVE_REMOTE_SESSIONS" = "0" ] || die "Ada $ACTIVE_REMOTE_SESSIONS sesi Remote Play aktif. Tunggu selesai sebelum update."

TMP_DIR=""
DB_BACKUP=""

for bin in psql pg_isready pg_dump pg_restore node curl sha1sum sha256sum sv grep date mkdir chmod mktemp rm readlink wc tr awk; do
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
  *) die "Baseline DB044/045 dan Agent DB027 wajib sudah terpasang. Ditemukan: $META" ;;
esac
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")" = "1|10" ] || die "Kurs DB bukan 1 Coin = Rp10."

for relation in androiddb_v0.agent_commands androiddb_v0.agent_devices androiddb_v0.coin_rental_sessions remote_play.sessions; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$relation') IS NOT NULL")" = "t" ] || die "Relasi Windows Agent wajib tidak ditemukan: $relation"
done
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)') IS NOT NULL")" = "t" ] || die "RPC Agent enqueue tidak ditemukan."
OLD_COMMAND_CONSTRAINT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_constraint WHERE conrelid='androiddb_v0.agent_commands'::regclass AND conname='agent_commands_command_check' AND contype='c' AND pg_get_constraintdef(oid) ILIKE '%shutdown%' AND pg_get_constraintdef(oid) NOT ILIKE '%sleep%'")"
NEW_COMMAND_CONSTRAINT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_constraint WHERE conrelid='androiddb_v0.agent_commands'::regclass AND conname='androiddb_v0_agent_commands_command_check' AND contype='c' AND pg_get_constraintdef(oid) ILIKE '%sleep%'")"
AGENT_ENQUEUE_FN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT pg_get_functiondef('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure)")" || die "RPC Agent enqueue tidak ditemukan."
if [ "$OLD_COMMAND_CONSTRAINT" = "1" ] && [ "$NEW_COMMAND_CONSTRAINT" = "0" ]; then
  if printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "'sleep'"; then
    die "Fungsi Agent sudah memuat Sleep tetapi constraint lama masih ada; kondisi parsial perlu audit."
    exit 1
  fi
elif [ "$OLD_COMMAND_CONSTRAINT" = "0" ] && [ "$NEW_COMMAND_CONSTRAINT" = "1" ] &&
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION" &&
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "interval '7 days'" &&
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "ANDROIDDB_V0_AGENT_OFFLINE" &&
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "ANDROIDDB_V0_AGENT_NOT_FOUND"; then
  if printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION"; then
    log "DB048 sudah terpasang lengkap; migration akan memverifikasi idempotensi tanpa mengubah antrean."
  else
    log "DB048 versi sebelumnya terdeteksi; hanya body RPC yang akan di-upgrade, antrean tetap dipertahankan."
  fi
else
  die "DB048 berada pada kondisi campuran/tidak dikenal; jangan rerun tanpa audit."
  exit 1
fi
grep -Fq 'androiddb_v0_admin_agent_enqueue_command:' "$API_FILE" || die "API StarDesk Custom tidak memuat route Agent enqueue."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/agent-sleep-048.XXXXXX")"
cleanup(){ [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
MIGRATION="$TMP_DIR/048_agent_sleep_command.sql"

log "Mengambil migration DB048 dari commit immutable dan memverifikasi SHA Git..."
curl -4 --fail --location --silent --show-error \
  "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/backend/android-db/migrations/048_agent_sleep_command.sql" \
  -o "$MIGRATION"
[ -s "$MIGRATION" ] || die "Migration DB048 kosong."
ACTUAL_BLOB="$({ printf 'blob %s\0' "$(wc -c < "$MIGRATION" | tr -d '[:space:]')"; cat "$MIGRATION"; } | sha1sum | awk '{print $1}')"
[ "$ACTUAL_BLOB" = "$EXPECTED_048_BLOB" ] || die "SHA Git blob migration DB048 tidak cocok."

DB_BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$DB_BACKUP_DIR"
DB_BACKUP="$DB_BACKUP_DIR/stardesk_custom_v0.before-agent-sleep-048.$STAMP.dump"
[ ! -e "$DB_BACKUP" ] || die "File backup tujuan sudah ada; jalankan ulang pada waktu berbeda."
log "Membuat full custom-format backup DB sebelum migration..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -f "$DB_BACKUP" "$DB_NAME"
[ -s "$DB_BACKUP" ] || die "Backup database kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database gagal diverifikasi."
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
chmod 600 "$DB_BACKUP" "$DB_BACKUP.sha256"
log "Backup terverifikasi: $DB_BACKUP"

log "Menerapkan migration DB048 (hanya allowlist Sleep pada antrean Agent)..."
psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION"

[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_constraint WHERE conrelid='androiddb_v0.agent_commands'::regclass AND conname='androiddb_v0_agent_commands_command_check' AND contype='c' AND pg_get_constraintdef(oid) ILIKE '%sleep%'")" = "1" ] || die "Postflight gagal: constraint Sleep tidak terpasang."
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT CASE WHEN position('sleep' IN pg_get_functiondef('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure))>0 AND position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN pg_get_functiondef('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure))>0 THEN 't' ELSE 'f' END")" = "t" ] || die "Postflight gagal: fungsi enqueue Sleep/Remote Play guard tidak terpasang."
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')")" = "t" ] || die "Postflight gagal: grant runtime hilang."

log "DB048 BERHASIL. Tidak ada service yang direstart; PostgreSQL dan API tetap berjalan."
log "Backup: $DB_BACKUP"
log "Checksum: $DB_BACKUP.sha256"
log "Lanjutkan dengan Agent Desktop 0.3.2 dan Admin APK 0.5.4 setelah build terverifikasi."
