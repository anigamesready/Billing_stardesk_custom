#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk DB 055: audit/repair session guard, Coin exact-zero and durable STOP.
# DB-only. Does not rebuild/restart Agent, API, PostgreSQL, pairing, login or Cloudflare.
TAG="[STAR-DESK-SESSION-055]"
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
PG_HOST="127.0.0.1"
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
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0-before-session-055-$STAMP.dump"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/session-055.XXXXXX")"

SOURCE_REF="6414a4fa139b1e319ec114e2db9171ba30743665"
EXPECTED_MIGRATION_BLOB="b38903e8e1943a2277c91add987542c4b9be2245"

log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
cleanup(){ [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT INT TERM
psql_admin(){ psql -X -h "$PG_HOST" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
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
      CASE WHEN position('v_exhausted:=v_due>=v_available;' IN pg_get_functiondef(
        to_regprocedure('private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)')
      ))>0 THEN 'OK' ELSE 'BROKEN' END,
      CASE WHEN position('continue_until_agent_disconnect_confirmation' IN pg_get_functiondef(
        to_regprocedure('api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)')
      ))>0 THEN 'OK' ELSE 'BROKEN' END,
      CASE WHEN (
        length(pg_get_functiondef(to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)')))
        - length(replace(pg_get_functiondef(to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)')),'IF FALSE THEN',''))
      ) / length('IF FALSE THEN') = 2 THEN 'OK' ELSE 'BROKEN' END,
      CASE WHEN EXISTS (
        SELECT 1 FROM pg_trigger t
        WHERE t.tgrelid='androiddb_v0.coin_rental_sessions'::regclass
          AND t.tgname='androiddb_v0_coin_session_stop_required'
          AND t.tgenabled IN ('O','A') AND NOT t.tgisinternal
      ) AND EXISTS (
        SELECT 1 FROM pg_indexes
        WHERE schemaname='androiddb_v0'
          AND tablename='agent_stop_commands'
          AND indexname='androiddb_v0_one_pending_agent_stop'
      ) THEN 'OK' ELSE 'BROKEN' END,
      CASE WHEN to_regprocedure('api.androiddb_v0_agent_pending_stop(text)') IS NOT NULL
        AND to_regprocedure('api.androiddb_v0_agent_confirm_stop(text,uuid,uuid)') IS NOT NULL
        THEN 'OK' ELSE 'BROKEN' END,
      (SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status='connected'),
      (SELECT count(*) FROM androiddb_v0.agent_stop_commands WHERE status='pending'),
      (SELECT count(*) FROM androiddb_v0.coin_rental_sessions
        WHERE status='ended' AND end_reason='coin_exhausted' AND termination_status<>'confirmed'),
      CASE WHEN to_regclass('androiddb_v0.androiddb_v0_one_pending_agent_stop') IS NOT NULL
        AND position('WHERE (status = ''pending''::text)' IN pg_get_indexdef(
          to_regclass('androiddb_v0.androiddb_v0_one_pending_agent_stop')
        ))>0 THEN 'OK' ELSE 'BROKEN' END,
      CASE WHEN to_regclass('androiddb_v0.androiddb_v0_one_connected_coin_session_per_agent') IS NOT NULL
        AND position('WHERE (status = ''connected''::text)' IN pg_get_indexdef(
          to_regclass('androiddb_v0.androiddb_v0_one_connected_coin_session_per_agent')
        ))>0 THEN 'OK' ELSE 'BROKEN' END,
      CASE WHEN NOT EXISTS (
        SELECT 1 FROM androiddb_v0.agent_devices ad
        WHERE ad.active_coin_session_id IS NOT NULL
          AND NOT EXISTS (
            SELECT 1 FROM androiddb_v0.coin_rental_sessions rs
            WHERE rs.id=ad.active_coin_session_id
              AND rs.agent_device_id=ad.id
              AND rs.status='connected'
          )
          AND NOT EXISTS (
            SELECT 1 FROM androiddb_v0.agent_stop_commands c
            WHERE c.agent_device_id=ad.id AND c.status='pending'
          )
      ) THEN 'OK' ELSE 'BROKEN' END,
      CASE WHEN position('ACTIVE_SESSION_GUARD_BLOCKED' IN pg_get_functiondef(
        'api.androiddb_v0_agent_stardesk_session_event_v2(text,text,uuid,bigint,uuid)'::regprocedure
      ))>0 THEN 'OK' ELSE 'BROKEN' END,
      CASE WHEN position('SESSION055_CONFIRM_TERMINAL_SESSIONS' IN pg_get_functiondef(
        'api.androiddb_v0_agent_confirm_stop(text,uuid,uuid)'::regprocedure
      ))>0 THEN 'OK' ELSE 'BROKEN' END,
      CASE WHEN NOT EXISTS (
        SELECT 1 FROM androiddb_v0.agent_devices ad
        WHERE (
          coalesce(ad.stardesk_session_active,false)
          OR coalesce(ad.stardesk_session_state,'unknown')<>'idle'
        )
          AND NOT EXISTS (
            SELECT 1 FROM androiddb_v0.coin_rental_sessions rs
            WHERE rs.agent_device_id=ad.id AND rs.status='connected'
          )
          AND NOT EXISTS (
            SELECT 1 FROM androiddb_v0.agent_stop_commands c
            WHERE c.agent_device_id=ad.id AND c.status='pending'
          )
      ) THEN 'OK' ELSE 'BROKEN' END,
      (SELECT count(*) FROM (
        SELECT agent_device_id
        FROM androiddb_v0.agent_stop_commands
        WHERE status='pending'
        GROUP BY agent_device_id
        HAVING count(*)>1
      ) duplicate_pending),
      (SELECT count(*) FROM (
        SELECT agent_device_id
        FROM androiddb_v0.coin_rental_sessions
        WHERE status='connected'
        GROUP BY agent_device_id
        HAVING count(*)>1
      ) duplicate_connected),
      (SELECT count(*)
       FROM androiddb_v0.coin_rental_sessions s
       JOIN androiddb_v0.agent_stop_commands c
         ON c.agent_device_id=s.agent_device_id
        AND c.status='pending'
       WHERE s.status='connected'
         AND c.session_id IS DISTINCT FROM s.id)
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
for bin in psql pg_dump pg_restore pg_isready node curl tar sha1sum sv grep date mkdir wc tr awk readlink mktemp seq base64; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "Pin source tidak valid."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Script tidak menyalakan PostgreSQL."
pg_isready -h "$PG_HOST" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap. Tidak ada restart otomatis."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom API tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API StarDesk Custom tidak ditemukan."
grep -q "^PORT=$API_PORT$" "$ENV_FILE" || die "API lokal bukan port khusus StarDesk Custom 8789."
export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "API StarDesk Custom harus aktif."
node --check "$API_FILE" || die "Syntax server.mjs gagal. Tidak ada perubahan DB."

for rpc in androiddb_v0_agent_pulse androiddb_v0_agent_pending_stop androiddb_v0_agent_confirm_stop androiddb_v0_agent_stardesk_session_event; do
  grep -q "$rpc" "$API_FILE" || die "Route $rpc tidak ada di API lokal. DB tidak disentuh."
done
health="$(wait_health)" || die "Health API/DB tidak online. DB tidak disentuh."
log "Health OK: $health"

for C in "$OS_DB_USER" u0_a149 postgres; do
  if psql -X -h "$PG_HOST" -p "$DB_PORT" -U "$C" -d postgres \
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
case "$meta" in
  "androiddb_v0_048_agent_pulse_request_batch|AGENT_PULSE_REQUEST_BATCH_048|$RUNTIME_ROLE|$API_DB_USER"|"androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline DB tidak didukung: $meta. Repair hanya menerima DB048 atau DB056, tidak memaksa downgrade." ;;
esac

log "Audit DB: schema 048 / native Coin / RPC Agent / fungsi meter / trigger Stop."
pending_stop_session_conflicts="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT count(*)
FROM androiddb_v0.coin_rental_sessions s
JOIN androiddb_v0.agent_stop_commands c
  ON c.agent_device_id=s.agent_device_id
 AND c.status='pending'
WHERE s.status='connected'
  AND c.session_id IS DISTINCT FROM s.id
")" || die "Audit konflik pending STOP gagal. Tidak ada perubahan."
audit_before="$(audit_sql)" || die "Audit SQL gagal. Tidak ada perubahan."
printf '%s\n' "$audit_before" | awk -F '|' '{printf "META=%s SOURCE=%s EXACT_ZERO=%s MONITOR_LOST=%s METER_CONTINUITY=%s STOP_TRIGGER=%s STOP_RPCS=%s CONNECTED=%s PENDING_STOP=%s UNCONFIRMED_COIN_END=%s PENDING_STOP_INDEX=%s ACTIVE_SESSION_INDEX=%s STALE_POINTER_STOP_GUARD=%s ACTIVE_SESSION_EVENT_GUARD=%s CONFIRM_STOP_TERMINAL_GUARD=%s UNKNOWN_AGENT_STOP_GUARD=%s DUPLICATE_PENDING_STOP_AGENTS=%s DUPLICATE_CONNECTED_SESSION_AGENTS=%s PENDING_STOP_SESSION_CONFLICTS=%s\n",$1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$19}'

if [ "$RUN_MODE" = "--audit" ]; then
  log "PENDING_STOP_SESSION_CONFLICTS=$pending_stop_session_conflicts"
  log "AUDIT-ONLY selesai. Tidak ada file, DB, API, Agent, atau service yang diubah."
  exit 0
fi

[ "$pending_stop_session_conflicts" = "0" ] || die "STOP pending terikat ke sesi berbeda pada Agent yang masih CONNECTED. Pertahankan row dan selesaikan audit manual sebelum APPLY."

log "Mode APPLY dipilih. Perubahan hanya DB055; API/Agent/login/pairing tidak disentuh."
printf '%s\n' "Ketik APPLY-STAR-DESK-SESSION-055 untuk lanjut:"
IFS= read -r confirmation </dev/tty
[ "$confirmation" = "APPLY-STAR-DESK-SESSION-055" ] || die "Konfirmasi tidak cocok. DB tidak disentuh."

mkdir -p "$BACKUP_DIR"
log "Membuat backup PostgreSQL custom sebelum perubahan..."
pg_dump -h "$PG_HOST" -p "$DB_PORT" -U "$PG_ADMIN_USER" \
  --format=custom --no-owner --no-privileges -d "$DB_NAME" -f "$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Daftar isi backup tidak valid; DB tidak disentuh."
log "Backup terverifikasi: $DB_BACKUP"

migration_file="$TMP_DIR/055_session_safety_restore.sql"
migration_json="$TMP_DIR/055_session_safety_restore.json"

# Use GitHub Contents API instead of raw.githubusercontent.com. This path also
# works on networks where the raw hostname fails DNS but api.github.com works.
curl --fail --silent --show-error --location \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/repos/anigamesready/Billing_stardesk_custom/contents/backend/android-db/migrations/055_session_safety_restore.sql?ref=$SOURCE_REF" \
  -o "$migration_json"
node - "$migration_json" "$migration_file" <<'NODE' || die "GitHub API tidak mengembalikan isi migration base64. DB tidak disentuh."
const fs = require("node:fs");
const [inputPath, outputPath] = process.argv.slice(2);
const payload = JSON.parse(fs.readFileSync(inputPath, "utf8"));
if (payload.encoding !== "base64" || typeof payload.content !== "string" || !payload.content.trim()) {
  process.exit(2);
}
fs.writeFileSync(outputPath, Buffer.from(payload.content.replace(/\s/g, ""), "base64"));
NODE
[ -s "$migration_file" ] || die "File migration kosong. DB tidak disentuh."
[ "$(git_blob_sha "$migration_file")" = "$EXPECTED_MIGRATION_BLOB" ] || \
  die "Blob migration 055 tidak cocok dengan source commit. DB tidak disentuh."

log "Menerapkan DB055 dalam satu transaksi PostgreSQL..."
{
  printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"
  cat "$migration_file"
} | psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1

meta_after="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
[ "$meta_after" = "$meta" ] || die "Metadata berubah tanpa izin; backup tersedia di $DB_BACKUP."
audit_after="$(audit_sql)"
printf '%s\n' "$audit_after" | awk -F '|' '{printf "META=%s SOURCE=%s EXACT_ZERO=%s MONITOR_LOST=%s METER_CONTINUITY=%s STOP_TRIGGER=%s STOP_RPCS=%s CONNECTED=%s PENDING_STOP=%s UNCONFIRMED_COIN_END=%s PENDING_STOP_INDEX=%s ACTIVE_SESSION_INDEX=%s STALE_POINTER_STOP_GUARD=%s ACTIVE_SESSION_EVENT_GUARD=%s CONFIRM_STOP_TERMINAL_GUARD=%s UNKNOWN_AGENT_STOP_GUARD=%s DUPLICATE_PENDING_STOP_AGENTS=%s DUPLICATE_CONNECTED_SESSION_AGENTS=%s\n",$1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18}'
if printf '%s\n' "$audit_after" | grep -q 'BROKEN'; then
  die "Postflight audit masih menemukan guard rusak. Backup DB: $DB_BACKUP."
fi

health_after="$(wait_health)" || die "DB repair selesai tetapi health API/DB gagal. API tidak direstart. Backup: $DB_BACKUP."
log "BERHASIL: DB session guard dipulihkan. Health: $health_after"
log "Schema marker tetap 048; tidak ada perubahan Agent Desktop, API source, login, pairing, Cloudflare, DB port 8789, atau port legacy 8788."
log "Backup sebelum perubahan: $DB_BACKUP"
