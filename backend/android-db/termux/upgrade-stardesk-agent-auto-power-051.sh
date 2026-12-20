#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# Function/constraint-only DB051 updater for the current DB056/057 baseline.
# No rental rows, Coin records, API files, or services are changed.
TAG="[STAR-DESK-AGENT-POWER-051]"
REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="85cbf03a19459cc070c2ec51c20124853b713afc"
EXPECTED_SLEEP_BLOB="2690c0625b9da2b642c0a53040b99eb4e8b8b1cd"
EXPECTED_MIGRATION_BLOB="51cbfd33c9e90cb0d49daa5c79840ecffe8199ac"
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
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
BACKUP_DIR="$APP_DIR/backups/agent-power-051"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0-before-agent-power-051-$STAMP.dump"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/agent-power-051.XXXXXX")"
RUN_MODE="--apply"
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

[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/sv" ] || die "Khusus Termux Android."
for bin in psql pg_dump pg_restore pg_isready curl sha1sum sha256sum node awk wc tr grep mkdir date mktemp rm sv; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum aktif; script tidak menyalakan/restart PostgreSQL."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API/.env StarDesk Custom tidak ditemukan."
grep -q "androiddb_v0_admin_agent_enqueue_command" "$API_FILE" || die "API source tidak mengenali RPC Agent Admin."
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "API StarDesk Custom harus sudah berjalan."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak terdeteksi."
psql_admin -d postgres -Atqc "SELECT 1" >/dev/null || die "Koneksi administrasi PostgreSQL gagal."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] || die "Database $DB_NAME tidak ditemukan."
[ "$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")" = "$DB_OWNER_ROLE" ] || die "Owner database bukan $DB_OWNER_ROLE."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role DB owner tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role runtime tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$API_DB_USER' AND rolcanlogin AND rolinherit AND NOT rolsuper")" = "1" ] || die "Role API login tidak sesuai."

EXPECTED_META="androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER"
META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
[ "$META" = "$EXPECTED_META" ] || die "Baseline harus DB056/057. Ditemukan: $META. Tidak ada perubahan dilakukan."

for relation in androiddb_v0.agent_commands androiddb_v0.agent_devices androiddb_v0.coin_rental_sessions androiddb_v0.rental_pcs remote_play.sessions public.devices; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$relation') IS NOT NULL")" = "t" ] || die "Relasi wajib tidak ditemukan: $relation"
done
for signature in \
  "api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)" \
  "api.androiddb_v0_agent_heartbeat(text,text,text,text,text)" \
  "api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)"; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('$signature') IS NOT NULL")" = "t" ] || die "RPC/function wajib tidak ditemukan: $signature"
done

power_state_sql="
SELECT
  coalesce((SELECT pg_get_constraintdef(oid) ILIKE '%power_policy%'
    FROM pg_constraint
    WHERE conrelid='androiddb_v0.agent_commands'::regclass
      AND conname='androiddb_v0_agent_commands_command_check' AND contype='c'),false)::text
  ||'|'||
  (position('power_policy' IN pg_get_functiondef('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure))>0)::text
  ||'|'||
  (position('power_guard' IN pg_get_functiondef('api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure))>0)::text
  ||'|'||
  (position('androiddb_v0_agent_heartbeat' IN pg_get_functiondef('api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)'::regprocedure))>0)::text
"
POWER_STATE="$(psql_admin -d "$DB_NAME" -Atqc "$power_state_sql")"
ACTIVE_COIN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')")"
ACTIVE_REMOTE="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM remote_play.sessions WHERE status IN ('starting','active') AND settled_at IS NULL")"

log "Baseline: $META"
log "DB051 state (constraint|enqueue RPC|heartbeat power_guard|pulse wrapper): $POWER_STATE"
log "Sesi Coin requested/connected: $ACTIVE_COIN"
log "Sesi Remote Play starting/active belum settled: $ACTIVE_REMOTE"

if [ "$ACTIVE_COIN" != "0" ]; then
  psql_admin -d "$DB_NAME" -P pager=off -c "
    SELECT pc.display_name AS pc, d.computer_name, s.id AS session_id, s.status
    FROM androiddb_v0.coin_rental_sessions s
    JOIN androiddb_v0.agent_devices d ON d.id=s.agent_device_id
    JOIN androiddb_v0.rental_pcs pc ON pc.id=d.rental_pc_id
    WHERE s.status IN ('requested','connected') ORDER BY pc.display_name;"
fi
if [ "$ACTIVE_REMOTE" != "0" ]; then
  psql_admin -d "$DB_NAME" -P pager=off -c "
    SELECT d.device_name AS remote_pc, s.id AS session_id, s.status,
           s.started_at, s.deadline_at, s.last_client_heartbeat_at
    FROM remote_play.sessions s
    JOIN public.devices d ON d.id=s.device_id
    WHERE s.status IN ('starting','active') AND s.settled_at IS NULL
    ORDER BY s.started_at;"
  log "PENTING: pengaman DB051 memblokir Auto Sleep untuk seluruh organisasi selama ada sesi Remote Play aktif; relasi aman per-PC belum tersedia."
fi

if [ "$POWER_STATE" = "true|true|true|true" ]; then
  log "DB051 SUDAH TERPASANG dan pulse memanggil heartbeat. Database tidak diubah."
  log "Bila PC masih aktif, periksa sesi yang tercantum serta Windows powercfg /requests dari Agent 0.3.14."
  exit 0
fi
if [ "$RUN_MODE" = "--audit" ]; then
  log "AUDIT-ONLY selesai. Database tidak diubah."
  exit 0
fi
[ "$RUN_MODE" = "--apply" ] || die "Argumen hanya --audit atau --apply."

sleep_migration_file="$TMP_DIR/050_agent_sleep_command.sql"
sleep_migration_json="$TMP_DIR/sleep-migration.json"
migration_file="$TMP_DIR/051_agent_hibernate_auto_power_policy.sql"
migration_json="$TMP_DIR/power-migration.json"

curl -4 --fail --location --silent --show-error \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/repos/$REPO/contents/backend/android-db/migrations/050_agent_sleep_command.sql?ref=$SOURCE_REF" \
  -o "$sleep_migration_json"
curl -4 --fail --location --silent --show-error \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/repos/$REPO/contents/backend/android-db/migrations/051_agent_hibernate_auto_power_policy.sql?ref=$SOURCE_REF" \
  -o "$migration_json"

node - "$sleep_migration_json" "$sleep_migration_file" "$migration_json" "$migration_file" <<'NODE' || die "GitHub tidak mengembalikan isi migration base64."
const fs = require("node:fs");
const [sleepJson, sleepSql, powerJson, powerSql] = process.argv.slice(2);
for (const [inputPath, outputPath] of [[sleepJson, sleepSql], [powerJson, powerSql]]) {
  const payload = JSON.parse(fs.readFileSync(inputPath, "utf8"));
  if (payload.encoding !== "base64" || typeof payload.content !== "string" || !payload.content.trim()) process.exit(2);
  fs.writeFileSync(outputPath, Buffer.from(payload.content.replace(/\s/g, ""), "base64"));
}
NODE
[ -s "$sleep_migration_file" ] || die "Migration 050 kosong."
[ "$(git_blob_sha "$sleep_migration_file")" = "$EXPECTED_SLEEP_BLOB" ] || die "Git blob SHA migration 050 tidak cocok; DB tidak disentuh."
[ -s "$migration_file" ] || die "Migration 051 kosong."
[ "$(git_blob_sha "$migration_file")" = "$EXPECTED_MIGRATION_BLOB" ] || die "Git blob SHA migration 051 tidak cocok; DB tidak disentuh."

printf '%s\n' "Migration 051 hanya mengubah constraint perintah Agent dan fungsi RPC power. Data rental/Coin tidak dihapus, API/PostgreSQL tidak di-restart."
printf '%s\n' "Ketik APPLY-AGENT-POWER-051 untuk membuat backup dan menerapkan perubahan:"
IFS= read -r confirmation </dev/tty
[ "$confirmation" = "APPLY-AGENT-POWER-051" ] || die "Konfirmasi tidak cocok. Database tidak disentuh."

mkdir -p "$BACKUP_DIR"
log "Membuat backup PostgreSQL sebelum perubahan..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" \
  --format=custom --no-owner --no-privileges -d "$DB_NAME" -f "$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak valid; tidak ada perubahan."
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
log "Backup terverifikasi: $DB_BACKUP"

log "Menerapkan migration 050 lalu 051 (Sleep → Hibernate/Auto Policy), masing-masing dalam transaksi PostgreSQL..."
{
  printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"
  cat "$sleep_migration_file"
  cat "$migration_file"
} | psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1

META_AFTER="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
[ "$META_AFTER" = "$EXPECTED_META" ] || die "Metadata berubah tanpa izin. Backup: $DB_BACKUP"
POWER_AFTER="$(psql_admin -d "$DB_NAME" -Atqc "$power_state_sql")"
[ "$POWER_AFTER" = "true|true|true|true" ] || die "Postflight DB051 gagal: $POWER_AFTER. Backup tersedia di $DB_BACKUP."

GRANTS_OK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
  AND has_function_privilege('$API_DB_USER','api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
  AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')
  AND has_function_privilege('$API_DB_USER','api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')
")"
[ "$GRANTS_OK" = "t" ] || die "Hak RPC runtime/login gagal. Backup: $DB_BACKUP"

log "BERHASIL: DB051 aktif; constraint, enqueue RPC, heartbeat power_guard, dan pulse wrapper lolos postflight."
log "Metadata DB056/057 tetap: $META_AFTER"
log "Tidak ada rental, sesi, wallet, lot, ledger, tarif, API file, atau service yang diubah."
log "Tidak ada PostgreSQL/API restart. Backup + SHA256: $DB_BACKUP"
