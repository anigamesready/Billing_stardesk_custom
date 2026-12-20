#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# DB058: Admin native Coin rental soft-delete + local 8789 API RPC.
# Audit-first. Keeps all financial/session rows and durable Agent STOP commands.
TAG="[STAR-DESK-ADMIN-RENTAL-058]"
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
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0-before-admin-rental-058-$STAMP.dump"
API_BACKUP="$BACKUP_DIR/server.mjs-before-admin-rental-058-$STAMP"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/admin-rental-058.XXXXXX")"

# Immutable commit contains this exact DB058 migration.
SOURCE_REF="a6d467fa92eab8cb337bd7e8fb49aa794142b243"
EXPECTED_MIGRATION_BLOB="01fa17dae29ccc13a31461e6da6e84cdee1ba974"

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
      ))>0
      AND position('androiddb_v0_agent_stardesk_session_event_v2' IN pg_get_functiondef(
        'api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)'::regprocedure
      ))>0 THEN 'OK' ELSE 'NOT_APPLIED' END,
      CASE WHEN to_regprocedure('api.androiddb_v0_admin_delete_rental(text,uuid,text)') IS NOT NULL
        AND position('status=''deleted''' IN pg_get_functiondef(
          'api.androiddb_v0_admin_delete_rental(text,uuid,text)'::regprocedure
        ))>0 THEN 'OK' ELSE 'NOT_APPLIED' END,
      CASE WHEN position('ANDROIDDB_V0_RENTAL_NOT_ACTIVE' IN pg_get_functiondef(
        'api.androiddb_v0_admin_approve_topup(text,uuid)'::regprocedure
      ))>0 THEN 'OK' ELSE 'NOT_APPLIED' END,
      CASE WHEN has_function_privilege(
        '$RUNTIME_ROLE','api.androiddb_v0_admin_delete_rental(text,uuid,text)','EXECUTE'
      ) AND has_function_privilege(
        '$RUNTIME_ROLE','api.androiddb_v0_admin_set_rental_status(text,uuid,boolean)','EXECUTE'
      ) AND has_function_privilege(
        '$RUNTIME_ROLE','api.androiddb_v0_admin_approve_topup(text,uuid)','EXECUTE'
      ) THEN 'OK' ELSE 'BROKEN' END,
      (SELECT count(*) FROM androiddb_v0.rental_accounts WHERE status='deleted'),
      (SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')),
      (SELECT count(*) FROM androiddb_v0.agent_stop_commands WHERE status='pending')
    FROM private.stardesk_custom_install_meta m
    WHERE m.singleton IS TRUE;
  "
}

patch_api(){
  API_FILE="$API_FILE" node <<'NODE'
const fs = require("node:fs");
const file = process.env.API_FILE;
if (!file || !fs.existsSync(file)) throw new Error("API_FILE_NOT_FOUND");
let source = fs.readFileSync(file, "utf8");

const routeAnchor = '  androiddb_v0_admin_set_rental_status: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_set_rental_status($1::text,$2::uuid,$3::boolean) AS result", args: ["p_rental_account_id","p_enabled"] },';
const route = routeAnchor + '\n  androiddb_v0_admin_delete_rental: { auth: "admin", sql: "SELECT api.androiddb_v0_admin_delete_rental($1::text,$2::uuid,$3::text) AS result", args: ["p_rental_account_id","p_confirmation_code"] },';

if (!source.includes('androiddb_v0_admin_delete_rental: { auth: "admin"')) {
  if (source.split(routeAnchor).length !== 2) throw new Error("API_RPC_BASELINE_NOT_SUPPORTED");
  source = source.replace(routeAnchor, route);
}

const forbidden403 = "ANDROIDDB_V0_ACCOUNT_DISABLED|ANDROIDDB_V0_HOST_PERMISSION_REQUIRED|ANDROIDDB_V0_RENTAL_NOT_ACTIVE|";
const replacement403 = "ANDROIDDB_V0_ACCOUNT_DISABLED|ANDROIDDB_V0_HOST_PERMISSION_REQUIRED|";
const anchor409 = "ANDROIDDB_V0_COIN_PC_UNAVAILABLE|ANDROIDDB_V0_COIN_AGENT_OFFLINE|";
if (source.includes(forbidden403)) {
  if (source.split(forbidden403).length !== 2)
    throw new Error("API_ERROR_MAP_BASELINE_NOT_SUPPORTED");
  source = source.replace(forbidden403, replacement403);
}
const requiredConflicts = [
  "ANDROIDDB_V0_RENTAL_NOT_ACTIVE",
  "ANDROIDDB_V0_RENTAL_ALREADY_DELETED",
  "ANDROIDDB_V0_RENTAL_HAS_OPEN_COIN_SESSION",
  "ANDROIDDB_V0_RENTAL_HAS_OPEN_SESSION",
  "ANDROIDDB_V0_RENTAL_DELETE_CONFIRMATION_REQUIRED",
  "ANDROIDDB_V0_RENTAL_DELETE_CONFIRMATION_MISMATCH"
];
let conflictLine = source.split("\\n").find(line => line.includes(".test(m)) return 409;"));
if (!conflictLine || !source.includes(anchor409))
  throw new Error("API_ERROR_MAP_BASELINE_NOT_SUPPORTED");
const missingConflicts = requiredConflicts.filter(code => !conflictLine.includes(code));
if (missingConflicts.length) {
  source = source.replace(anchor409, anchor409 + missingConflicts.join("|") + "|");
  conflictLine = source.split("\\n").find(line => line.includes(".test(m)) return 409;"));
}
const forbiddenLine = source.split("\\n").find(line => line.includes(".test(m)) return 403;"));
if (!conflictLine || !forbiddenLine || requiredConflicts.some(code => !conflictLine.includes(code)) ||
    forbiddenLine.includes("ANDROIDDB_V0_RENTAL_NOT_ACTIVE")) {
  throw new Error("API_ERROR_MAP_POSTCHECK_FAILED");
}

if (!source.includes('androiddb_v0_admin_delete_rental: { auth: "admin"')) {
  throw new Error("API_PATCH_POSTCHECK_FAILED");
}
fs.writeFileSync(file, source, { mode: 0o600 });
NODE
}

restore_api(){
  if [ -s "$API_BACKUP" ]; then
    cp -p "$API_BACKUP" "$API_FILE"
    node --check "$API_FILE" >/dev/null 2>&1 || true
    export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  fi
}

case "$RUN_MODE" in
  --audit|--apply) ;;
  *) die "Mode tidak dikenal. Gunakan --audit atau --apply." ;;
esac

[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl sha1sum sv grep date mkdir wc tr awk mktemp seq cp; do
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
grep -q 'androiddb_v0_admin_set_rental_status: { auth: "admin"' "$API_FILE" || die "API lokal bukan baseline Admin Coin yang didukung."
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
[ "$meta" = "$expected_meta" ] || die "Baseline tidak cocok: $meta. DB058 hanya menerima DB056, tanpa downgrade."

preflight="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT
    CASE WHEN to_regprocedure('api.androiddb_v0_agent_session_context(text)') IS NOT NULL
      AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)') IS NOT NULL
      AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)') IS NOT NULL
      THEN 'OK' ELSE 'BROKEN' END,
    CASE WHEN position('active_coin_session_id=s.id' IN pg_get_functiondef(
      'api.androiddb_v0_agent_session_context(text)'::regprocedure
    ))>0
      AND position('status=''connected''' IN pg_get_functiondef(
        'api.androiddb_v0_agent_session_context(text)'::regprocedure
      ))>0 THEN 'OK' ELSE 'NOT_APPLIED' END
")"
[ "$preflight" = "OK|OK" ] || die "DB057 reconciliation wajib aktif sebelum DB058: $preflight"

audit_before="$(audit_sql)" || die "Audit SQL gagal."
printf '%s\n' "$audit_before" | awk -F '|' '{printf "SCHEMA=%s SOURCE=%s DB057_RECONCILIATION=%s DB058_DELETE=%s TOPUP_GUARD=%s RUNTIME_GRANTS=%s DELETED_RENTALS=%s OPEN_SESSIONS=%s PENDING_STOP=%s\n",$1,$2,$3,$4,$5,$6,$7,$8,$9}'
api_before="NOT_APPLIED"
if grep -q 'androiddb_v0_admin_delete_rental: { auth: "admin"' "$API_FILE" &&
   grep -q 'ANDROIDDB_V0_RENTAL_DELETE_CONFIRMATION_MISMATCH' "$API_FILE" &&
   grep -q 'ANDROIDDB_V0_RENTAL_NOT_ACTIVE' "$API_FILE"; then
  api_before="OK"
fi
log "API_RPC=$api_before"

if [ "$RUN_MODE" = "--audit" ]; then
  log "AUDIT-ONLY selesai. Tidak ada file, DB, atau service yang diubah."
  exit 0
fi

printf '%s\n' "Ketik APPLY-ADMIN-RENTAL-058 untuk lanjut:"
IFS= read -r confirmation </dev/tty
[ "$confirmation" = "APPLY-ADMIN-RENTAL-058" ] || die "Konfirmasi tidak cocok. DB tidak disentuh."

mkdir -p "$BACKUP_DIR"
log "Membuat backup PostgreSQL dan API sebelum perubahan..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" \
  --format=custom --no-owner --no-privileges -d "$DB_NAME" -f "$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Daftar isi backup tidak valid; DB tidak disentuh."
cp -p "$API_FILE" "$API_BACKUP"
[ -s "$API_BACKUP" ] || die "Backup API tidak valid."
log "Backup DB: $DB_BACKUP"
log "Backup API: $API_BACKUP"

migration_file="$TMP_DIR/058_admin_rental_soft_delete.sql"
curl --fail --silent --show-error --location \
  "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$SOURCE_REF/backend/android-db/migrations/058_admin_rental_soft_delete.sql" \
  -o "$migration_file" || die "Download migration gagal. DB tidak disentuh."
[ -s "$migration_file" ] || die "Migration kosong. DB tidak disentuh."
[ "$(git_blob_sha "$migration_file")" = "$EXPECTED_MIGRATION_BLOB" ] || die "Blob migration 058 tidak cocok. DB tidak disentuh."

api_was_patched="false"
if [ "$api_before" != "OK" ]; then
  log "Menambahkan Admin rental delete RPC ke API lokal..."
  if ! patch_api || ! node --check "$API_FILE"; then
    restore_api
    die "Patch API gagal. File API dikembalikan; DB belum diubah."
  fi
  api_was_patched="true"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || {
    restore_api
    die "Restart API StarDesk gagal. API dikembalikan; DB belum diubah."
  }
  health="$(wait_health)" || {
    restore_api
    die "Health API setelah patch gagal. API dikembalikan; DB belum diubah."
  }
  log "API RPC terpasang; health OK."
fi

delete_before="$(printf '%s\\n' "$audit_before" | awk -F '|' '{print $4}')"
topup_guard_before="$(printf '%s\\n' "$audit_before" | awk -F '|' '{print $5}')"
if [ "$delete_before" != "OK" ] || [ "$topup_guard_before" != "OK" ]; then
  log "Menerapkan DB058 dalam satu transaksi PostgreSQL..."
  if ! {
    printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"
    cat "$migration_file"
  } | psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1; then
    [ "$api_was_patched" != "true" ] || restore_api
    die "DB058 gagal; transaksi DB dibatalkan. API patch dikembalikan bila sebelumnya belum ada."
  fi
else
  log "DB058 sudah aktif; SQL tidak dijalankan ulang."
fi

audit_after="$(audit_sql)" || {
  [ "$api_was_patched" != "true" ] || restore_api
  die "Audit postflight gagal. Backup: $DB_BACKUP."
}
printf '%s\n' "$audit_after" | awk -F '|' '{printf "SCHEMA=%s SOURCE=%s DB057_RECONCILIATION=%s DB058_DELETE=%s TOPUP_GUARD=%s RUNTIME_GRANTS=%s DELETED_RENTALS=%s OPEN_SESSIONS=%s PENDING_STOP=%s\n",$1,$2,$3,$4,$5,$6,$7,$8,$9}'
if ! printf '%s\n' "$audit_after" | awk -F '|' '$3=="OK" && $4=="OK" && $5=="OK" && $6=="OK" && $1=="androiddb_v0_048_agent_pulse_request_batch" && $2=="WOL_MULTI_PC_056" {found=1} END{exit !found}'; then
  [ "$api_was_patched" != "true" ] || restore_api
  die "Postflight DB058 gagal. Backup DB: $DB_BACKUP."
fi

grep -q 'androiddb_v0_admin_delete_rental: { auth: "admin"' "$API_FILE" || {
  [ "$api_was_patched" != "true" ] || restore_api
  die "API RPC tidak ditemukan setelah patch. Backup: $API_BACKUP."
}
health_after="$(wait_health)" || {
  [ "$api_was_patched" != "true" ] || restore_api
  die "Postflight health API/DB gagal. Backup: $DB_BACKUP."
}
log "BERHASIL: DB058 dan Admin Delete RPC aktif. Health: $health_after"
log "Soft-delete menjaga wallet, top-up, lot, ledger, sesi, dan durable STOP; pending top-up ditolak, bukan dihapus."
log "API StarDesk 8789 direstart hanya bila RPC baru perlu dipasang; PostgreSQL tidak direstart."
log "Backup sebelum perubahan: $DB_BACKUP"
log "Backup API: $API_BACKUP"
