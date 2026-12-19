#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# DB057: repair stale/missing Agent session pointer resolution before STOP/ENDED.
# Function-only. Does not restart PostgreSQL/API and does not touch rental data.
TAG="[STAR-DESK-AGENT-STOP-057]"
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
RUN_MODE="--audit"
[ "$#" -eq 0 ] || RUN_MODE="$1"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0-before-agent-stop-057-$STAMP.dump"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/agent-stop-057.XXXXXX")"

# Immutable source commit containing the exact DB057 SQL verified by PostgreSQL CI.
SOURCE_REF="d2eb0a9cee29a348faeed3a64db4bf16ac9c135e"
EXPECTED_MIGRATION_BLOB="4c18d2b9794a3f4cf43f31d274ebbdbc610f5cea"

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

wait_health(){
  local attempt body
  for attempt in $(seq 1 10); do
    body="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 4 \
      "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
    if printf '%s' "$body" | grep -q '"api":"online"' &&
       printf '%s' "$body" | grep -q '"database":"online"' &&
       "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then
      printf '%s' "$body"
      return 0
    fi
    sleep 1
  done
  return 1
}

audit_sql(){
  psql_admin -d "$DB_NAME" -P pager=off -F '|' -Atqc "
    SELECT
      m.schema_version,
      m.source_ref,
      CASE WHEN position('active_coin_session_id=s.id' IN pg_get_functiondef(
        'api.androiddb_v0_agent_session_context(text)'::regprocedure
      ))>0
      AND position('status=''connected''' IN pg_get_functiondef(
        'api.androiddb_v0_agent_session_context(text)'::regprocedure
      ))>0 THEN 'OK' ELSE 'NOT_APPLIED' END,
      CASE WHEN position('active_coin_session_id=s.id' IN pg_get_functiondef(
        'api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)'::regprocedure
      ))>0
      AND position('status=''connected''' IN pg_get_functiondef(
        'api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)'::regprocedure
      ))>0
      AND position('androiddb_v0_agent_stardesk_session_event_v2' IN pg_get_functiondef(
        'api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)'::regprocedure
      ))>0 THEN 'OK' ELSE 'NOT_APPLIED' END,
      CASE WHEN has_function_privilege(
        '$RUNTIME_ROLE','api.androiddb_v0_agent_session_context(text)','EXECUTE'
      ) AND has_function_privilege(
        '$RUNTIME_ROLE','api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)','EXECUTE'
      ) THEN 'OK' ELSE 'BROKEN' END,
      (SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status='connected'),
      (SELECT count(*) FROM androiddb_v0.agent_stop_commands WHERE status='pending'),
      (SELECT count(*) FROM androiddb_v0.agent_devices ad
       WHERE ad.active_coin_session_id IS NOT NULL
         AND NOT EXISTS (
           SELECT 1 FROM androiddb_v0.coin_rental_sessions rs
           WHERE rs.id=ad.active_coin_session_id
             AND rs.agent_device_id=ad.id
             AND rs.rental_pc_id=ad.rental_pc_id
             AND rs.status='connected'
         )
         AND NOT EXISTS (
           SELECT 1 FROM androiddb_v0.agent_stop_commands c
           WHERE c.agent_device_id=ad.id AND c.status='pending'
         ))
    FROM private.stardesk_custom_install_meta m
    WHERE m.singleton IS TRUE;
  "
}

case "$RUN_MODE" in
  --audit|--apply) ;;
  *) die "Mode tidak dikenal. Gunakan --audit atau --apply." ;;
esac

[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl sha1sum sv grep date mkdir wc tr awk mktemp seq; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "Pin source tidak valid."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Script tidak menyalakan PostgreSQL."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap. Tidak ada restart otomatis."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom API tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API StarDesk Custom tidak ditemukan."
grep -q "^PORT=$API_PORT$" "$ENV_FILE" || die "API lokal bukan port khusus StarDesk Custom 8789."
export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "API StarDesk Custom harus aktif."
node --check "$API_FILE" || die "Syntax server.mjs gagal. Tidak ada perubahan DB."
for rpc in androiddb_v0_agent_session_context androiddb_v0_agent_stardesk_session_event androiddb_v0_agent_confirm_stop; do
  grep -q "$rpc" "$API_FILE" || die "Route $rpc tidak ada di API lokal. DB tidak disentuh."
done
health="$(wait_health)" || die "Health API/DB tidak online. DB tidak disentuh."
log "Health OK: $health"

for C in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$C" -d postgres \
      -Atqc "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" \
      2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$C"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL tidak ditemukan. Tidak ada perubahan."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] ||
  die "Database $DB_NAME tidak ditemukan."

meta="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
expected_meta="androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER"
[ "$meta" = "$expected_meta" ] || die "Baseline tidak cocok: $meta. Repair hanya menerima DB056, tidak melakukan downgrade."

preflight="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT
    CASE WHEN to_regprocedure('api.androiddb_v0_agent_session_context(text)') IS NOT NULL
      AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)') IS NOT NULL
      AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)') IS NOT NULL
      THEN 'OK' ELSE 'BROKEN' END,
    CASE WHEN to_regclass('androiddb_v0.androiddb_v0_one_connected_coin_session_per_agent') IS NOT NULL
      THEN 'OK' ELSE 'BROKEN' END
")"
[ "$preflight" = "OK|OK" ] || die "Fungsi/index wajib tidak ditemukan: $preflight"

log "Audit DB057: schema/source, fungsi reconciliation, hak runtime, connected rental, pending STOP, stale pointer."
audit_before="$(audit_sql)" || die "Audit SQL gagal."
printf '%s\n' "$audit_before" | awk -F '|' '{printf "SCHEMA=%s SOURCE=%s CONTEXT_REPAIR=%s ENDED_EVENT_REPAIR=%s RUNTIME_GRANTS=%s CONNECTED_RENTALS=%s PENDING_STOP=%s STALE_POINTER_WITHOUT_STOP=%s\n",$1,$2,$3,$4,$5,$6,$7,$8}'

if [ "$RUN_MODE" = "--audit" ]; then
  log "AUDIT-ONLY selesai. Tidak ada file, DB, API, Agent, atau service yang diubah."
  exit 0
fi

printf '%s\n' "Ketik APPLY-AGENT-STOP-057 untuk lanjut:"
IFS= read -r confirmation </dev/tty
[ "$confirmation" = "APPLY-AGENT-STOP-057" ] || die "Konfirmasi tidak cocok. DB tidak disentuh."

mkdir -p "$BACKUP_DIR"
log "Membuat backup PostgreSQL custom sebelum perubahan..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" \
  --format=custom --no-owner --no-privileges -d "$DB_NAME" -f "$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Daftar isi backup tidak valid; DB tidak disentuh."
log "Backup terverifikasi: $DB_BACKUP"

migration_file="$TMP_DIR/057_agent_stop_session_reconciliation.sql"
migration_json="$TMP_DIR/057_agent_stop_session_reconciliation.json"
curl --fail --silent --show-error --location \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/repos/anigamesready/Billing_stardesk_custom/contents/backend/android-db/migrations/057_agent_stop_session_reconciliation.sql?ref=$SOURCE_REF" \
  -o "$migration_json"
node - "$migration_json" "$migration_file" <<'NODE' || die "GitHub API tidak mengembalikan isi migration base64. DB tidak disentuh."
const fs = require("node:fs");
const [inputPath, outputPath] = process.argv.slice(2);
const payload = JSON.parse(fs.readFileSync(inputPath, "utf8"));
if (payload.encoding !== "base64" || typeof payload.content !== "string" || !payload.content.trim()) process.exit(2);
fs.writeFileSync(outputPath, Buffer.from(payload.content.replace(/\s/g, ""), "base64"));
NODE
[ -s "$migration_file" ] || die "File migration kosong. DB tidak disentuh."
[ "$(git_blob_sha "$migration_file")" = "$EXPECTED_MIGRATION_BLOB" ] || die "Blob migration 057 tidak cocok dengan source. DB tidak disentuh."

log "Menerapkan DB057 dalam satu transaksi PostgreSQL..."
{
  printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"
  cat "$migration_file"
} | psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1

meta_after="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
[ "$meta_after" = "$expected_meta" ] || die "Metadata berubah tanpa izin; backup tersedia di $DB_BACKUP."
audit_after="$(audit_sql)"
printf '%s\n' "$audit_after" | awk -F '|' '{printf "SCHEMA=%s SOURCE=%s CONTEXT_REPAIR=%s ENDED_EVENT_REPAIR=%s RUNTIME_GRANTS=%s CONNECTED_RENTALS=%s PENDING_STOP=%s STALE_POINTER_WITHOUT_STOP=%s\n",$1,$2,$3,$4,$5,$6,$7,$8}'
if ! printf '%s\n' "$audit_after" | awk -F '|' '$3=="OK" && $4=="OK" && $5=="OK" && $1=="androiddb_v0_048_agent_pulse_request_batch" && $2=="WOL_MULTI_PC_056" {found=1} END{exit !found}'; then
  die "Postflight DB057 gagal. Backup DB: $DB_BACKUP."
fi

health_after="$(wait_health)" || die "Postflight health API/DB gagal. API tidak direstart. Backup: $DB_BACKUP."
log "BERHASIL: DB057 aktif, metadata WOL_MULTI_PC_056 tidak berubah. Health: $health_after"
log "Function-only: tidak mengubah rental rows, Coin lots/wallet/ledger, tarif, atau API source."
log "Tidak ada PostgreSQL/API restart. Backup sebelum perubahan: $DB_BACKUP"
