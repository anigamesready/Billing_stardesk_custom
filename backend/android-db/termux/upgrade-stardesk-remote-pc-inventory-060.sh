#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# DB060 repairs Remote PC inventory selection only.
# Default mode is READ-ONLY AUDIT. Pass --apply to create a verified backup and apply.
log(){ printf '[STAR-DESK-REMOTE-PC-060] %s\n' "$*"; }
die(){ printf '[STAR-DESK-REMOTE-PC-060] STOP: %s\n' "$*" >&2; exit 1; }

MODE="audit"
case "${1:---audit}" in
  --audit) MODE="audit" ;;
  --apply) MODE="apply" ;;
  -h|--help)
    printf 'Usage: bash upgrade-stardesk-remote-pc-inventory-060.sh [--audit|--apply]\n'
    printf 'Default: --audit (read-only). --apply takes a verified DB backup before migration.\n'
    exit 0
    ;;
  *) die "Argumen tidak dikenal: $1" ;;
esac

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="d8289d9096141ee9fbb31e5b76c22b8399e6779e"
EXPECTED_MIGRATION_BLOB="f3c4621da8da9f794940b5b801d9b506878086ea"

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

for bin in psql pg_isready pg_dump pg_restore node curl sha1sum sha256sum sv grep date mkdir cp mv chmod mktemp rm readlink seq awk wc tr; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL Termux belum aktif."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] || die ".env API StarDesk tidak ditemukan."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [file, expectedDb, expectedUser] = process.argv.slice(2);
const lines = readFileSync(file, "utf8").split(/\r?\n/);
const entries = lines.filter(line => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(line));
if (entries.length !== 1) process.exit(2);
const raw = entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/, "").trim()
  .replace(/^(['"])(.*)\1$/, "$2");
try {
  const url = new URL(raw);
  const db = decodeURIComponent(url.pathname.replace(/^\/+/, ""));
  const user = decodeURIComponent(url.username);
  const host = url.hostname.toLowerCase();
  const local = ["127.0.0.1", "localhost", "::1"].includes(host);
  const port = !url.port || url.port === "5432";
  process.stdout.write(db === expectedDb && user === expectedUser && local && port ? "t" : "f");
} catch { process.stdout.write("f"); }
NODE
)" || die "DATABASE_URL API tidak dapat diverifikasi."
[ "$DB_URL_OK" = "t" ] || die "DATABASE_URL bukan database lokal stardesk_custom_v0 melalui stardesk_v0_login."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak terdeteksi."
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

DB_EXISTS="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_EXISTS" = "1" ] || die "Database $DB_NAME tidak ditemukan."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Owner database bukan $DB_OWNER_ROLE."
OWNER_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")"
RUNTIME_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")"
LOGIN_OK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$API_DB_USER' AND rolcanlogin")"
[ "$OWNER_OK" = "1" ] && [ "$RUNTIME_OK" = "1" ] && [ "$LOGIN_OK" = "1" ] || die "Role Owner/runtime/login StarDesk Custom tidak lengkap."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok dengan folder Termux."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
case "$META" in
  "androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER") ;;
  "androiddb_v0_044_admin_daily_rental_pc_schedule|REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Marker DB/source/role tidak didukung DB060: $META" ;;
esac

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs DB bukan 1 Coin = Rp10: $COIN_CONFIG."

for relation in androiddb_v0.rental_pcs androiddb_v0.agent_devices androiddb_v0.stardesk_pairings androiddb_v0.coin_rental_sessions androiddb_v0.agent_revocation_fallbacks; do
  EXISTS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$relation') IS NOT NULL")"
  [ "$EXISTS" = "t" ] || die "Relasi wajib tidak ditemukan: $relation"
done

REMOTE_FN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL")"
REMOTE_GRANT="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_remote_dashboard(text)','EXECUTE')")"
[ "$REMOTE_FN" = "t" ] && [ "$REMOTE_GRANT" = "t" ] || die "Remote dashboard RPC atau runtime GRANT belum tersedia."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/remote-pc-060.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT

MIGRATION="$TMP_DIR/060_remote_pc_inventory_active_agent.sql"
log "Mengambil migration immutable $SOURCE_REF dan memverifikasi Git blob..."
curl -4 --fail --location --silent --show-error \
  "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/backend/android-db/migrations/060_remote_pc_inventory_active_agent.sql" \
  -o "$MIGRATION"
[ -s "$MIGRATION" ] || die "Migration DB060 kosong."
ACTUAL_MIGRATION_BLOB="$({ printf 'blob %s\0' "$(wc -c < "$MIGRATION" | tr -d '[:space:]')"; cat "$MIGRATION"; } | sha1sum | awk '{print $1}')"
[ "$ACTUAL_MIGRATION_BLOB" = "$EXPECTED_MIGRATION_BLOB" ] || die "Git blob migration DB060 tidak cocok."
grep -Fq "REMOTE_PC_INVENTORY_060_UNSUPPORTED_BASELINE" "$MIGRATION" || die "Marker preflight DB060 tidak ditemukan."

DB_REPORT_SQL="$TMP_DIR/remote-pc-audit.sql"
cat > "$DB_REPORT_SQL" <<'SQL'
\pset pager off
\pset footer off
\echo '=== STAR DESK DB / MIGRATION ==='
SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role
FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE;
SELECT 'COIN|'||coin_scale||'|'||coin_price_rupiah
FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE;

\echo '=== INVENTORY COUNTS ==='
SELECT
  'COUNTS|pc_rows='||(SELECT count(*) FROM androiddb_v0.rental_pcs)||
  '|valid_agent_rows='||(SELECT count(*) FROM androiddb_v0.agent_devices WHERE revoked_at IS NULL AND status IS DISTINCT FROM 'revoked')||
  '|revoked_agent_rows='||(SELECT count(*) FROM androiddb_v0.agent_devices WHERE revoked_at IS NOT NULL OR status='revoked')||
  '|pc_without_valid_agent='||(SELECT count(*) FROM androiddb_v0.rental_pcs pc WHERE NOT EXISTS (
    SELECT 1 FROM androiddb_v0.agent_devices d
    WHERE d.rental_pc_id=pc.id AND d.org_id=pc.org_id
      AND d.revoked_at IS NULL AND d.status IS DISTINCT FROM 'revoked'
  ))||
  '|duplicate_active_agent_pc='||(SELECT count(*) FROM (
    SELECT rental_pc_id FROM androiddb_v0.agent_devices
    WHERE revoked_at IS NULL AND status IS DISTINCT FROM 'revoked'
    GROUP BY rental_pc_id HAVING count(*)>1
  ) x);

\echo '=== POSSIBLE SAME-LABEL / SAME-SPEC PC ROWS (NOT PROOF OF SAME PHYSICAL PC) ==='
SELECT
  'DUPLICATE_LABEL|org='||pc.org_id||
  '|name='||lower(btrim(pc.display_name))||
  '|gpu='||lower(btrim(pc.gpu_class))||
  '|rp='||pc.hourly_rupiah||
  '|coin_units='||pc.hourly_coin_units||
  '|pc_count='||count(*)||
  '|pc_ids='||string_agg(pc.id::text,',' ORDER BY pc.id)
FROM androiddb_v0.rental_pcs pc
GROUP BY pc.org_id,lower(btrim(pc.display_name)),lower(btrim(pc.gpu_class)),pc.hourly_rupiah,pc.hourly_coin_units
HAVING count(*)>1
ORDER BY lower(btrim(pc.display_name)),lower(btrim(pc.gpu_class));

\echo '=== SAME WINDOWS COMPUTER NAME ON MULTIPLE PC IDS (INVESTIGATE RE-PAIR DUPLICATES) ==='
SELECT
  'DUPLICATE_COMPUTER|org='||d.org_id||
  '|computer='||lower(btrim(d.computer_name))||
  '|gpu='||lower(btrim(d.gpu_name))||
  '|pc_count='||count(DISTINCT d.rental_pc_id)||
  '|pc_ids='||string_agg(DISTINCT d.rental_pc_id::text,',' ORDER BY d.rental_pc_id::text)
FROM androiddb_v0.agent_devices d
WHERE d.revoked_at IS NULL AND d.status IS DISTINCT FROM 'revoked'
  AND length(btrim(coalesce(d.computer_name,'')))>0
GROUP BY d.org_id,lower(btrim(d.computer_name)),lower(btrim(d.gpu_name))
HAVING count(DISTINCT d.rental_pc_id)>1
ORDER BY lower(btrim(d.computer_name));

\echo '=== PC ROWS / AGENT / MONITOR / SESSION ==='
SELECT
  pc.id||'|'||replace(pc.display_name,'|','/')||
  '|'||replace(pc.gpu_class,'|','/')||
  '|rp='||pc.hourly_rupiah||
  '|coin_units='||pc.hourly_coin_units||
  '|enabled='||pc.enabled||
  '|valid_agents='||(SELECT count(*) FROM androiddb_v0.agent_devices x
      WHERE x.rental_pc_id=pc.id AND x.org_id=pc.org_id
        AND x.revoked_at IS NULL AND x.status IS DISTINCT FROM 'revoked')||
  '|revoked_agents='||(SELECT count(*) FROM androiddb_v0.agent_devices x
      WHERE x.rental_pc_id=pc.id AND x.org_id=pc.org_id
        AND (x.revoked_at IS NOT NULL OR x.status='revoked'))||
  '|agent_id='||coalesce(d.id::text,'NONE')||
  '|computer='||replace(coalesce(d.computer_name,'-'),'|','/')||
  '|agent_status='||coalesce(d.status,'NONE')||
  '|agent_revoked_at='||coalesce(d.revoked_at::text,'-')||
  '|heartbeat='||coalesce(d.last_heartbeat_at::text,'-')||
  '|ui_monitor='||CASE WHEN d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds' THEN 'ONLINE' ELSE 'OFFLINE' END||
  '|ui_monitor_at='||coalesce(d.last_ui_monitor_at::text,'-')||
  '|stardesk_state='||coalesce(d.stardesk_session_state,'unknown')||
  '|pairing='||coalesce(sp.status,'not_captured')||
  '|stardesk_id='||coalesce(sp.stardesk_device_id,'-')||
  '|readiness_reason='||CASE
      WHEN pc.enabled IS NOT TRUE THEN 'PC_DISABLED'
      WHEN d.id IS NULL THEN 'AGENT_NOT_PAIRED'
      WHEN d.revoked_at IS NOT NULL OR d.status='revoked' THEN 'AGENT_REVOKED'
      WHEN NOT coalesce(d.status='online' AND d.last_heartbeat_at>clock_timestamp()-interval '60 seconds',false) THEN 'AGENT_OFFLINE'
      WHEN NOT coalesce(d.last_ui_monitor_at>clock_timestamp()-interval '45 seconds',false) THEN 'AGENT_MONITOR_OFFLINE'
      WHEN coalesce(d.stardesk_session_state,'unknown')='active' OR coalesce(d.stardesk_session_active,false) THEN 'SESSION_ACTIVE'
      WHEN EXISTS(SELECT 1 FROM androiddb_v0.coin_rental_sessions sx WHERE sx.rental_pc_id=pc.id AND sx.status='requested') THEN 'RESERVATION_PENDING'
      WHEN coalesce(d.stardesk_session_state,'unknown')<>'idle' THEN 'SESSION_STATE_UNKNOWN'
      WHEN sp.status IS DISTINCT FROM 'captured' THEN 'STARDESK_PAIRING_NOT_CAPTURED'
      WHEN sp.invite_url_ciphertext IS NULL THEN 'STARDESK_INVITE_NOT_CAPTURED'
      WHEN pc.hourly_coin_units<=0 THEN 'TARIFF_NOT_CONFIGURED'
      ELSE 'READY' END||
  '|connected_sessions='||(SELECT count(*) FROM androiddb_v0.coin_rental_sessions s
       WHERE s.rental_pc_id=pc.id AND s.status='connected')||
  '|requested_sessions='||(SELECT count(*) FROM androiddb_v0.coin_rental_sessions s
       WHERE s.rental_pc_id=pc.id AND s.status='requested')
FROM androiddb_v0.rental_pcs pc
LEFT JOIN LATERAL (
  SELECT ad.* FROM androiddb_v0.agent_devices ad
  WHERE ad.rental_pc_id=pc.id AND ad.org_id=pc.org_id
  ORDER BY (ad.revoked_at IS NULL AND ad.status IS DISTINCT FROM 'revoked') DESC,
           ad.updated_at DESC NULLS LAST,ad.id DESC
  LIMIT 1
) d ON TRUE
LEFT JOIN androiddb_v0.stardesk_pairings sp
  ON sp.rental_pc_id=pc.id AND sp.org_id=pc.org_id
ORDER BY pc.display_name,pc.gpu_class,pc.id;

\echo '=== RECENT REVOKE / RECOVERY HISTORY ==='
SELECT
  f.agent_device_id||'|'||f.rental_pc_id||
  '|'||replace(f.display_name,'|','/')||
  '|'||replace(f.gpu_class,'|','/')||
  '|revoked='||f.revoked_at||
  '|restored='||coalesce(f.restored_at::text,'-')||
  '|replacement='||coalesce(f.replacement_agent_device_id::text,'-')
FROM androiddb_v0.agent_revocation_fallbacks f
ORDER BY f.revoked_at DESC
LIMIT 30;

\echo '=== CURRENT REMOTE DASHBOARD SQL JOIN ==='
SELECT
  'has_public_estimate='||(position('public_session_estimate' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0)||
  '|has_old_left_lateral='||(position('LEFT JOIN LATERAL' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0)||
  '|has_db060_valid_agent_join='||(position('ad.revoked_at IS NULL' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0
       AND position($q$ad.status IS DISTINCT FROM 'revoked'$q$ IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0);
SQL

log "AUDIT READ-ONLY untuk $DB_NAME. Tidak ada row, schema, API, atau service yang diubah."
psql_admin -d "$DB_NAME" -X -v ON_ERROR_STOP=1 -f "$DB_REPORT_SQL"

OLD_JOIN="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT position('LEFT JOIN LATERAL (' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0 AND position('FROM androiddb_v0.agent_devices ad' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0")"
# Exclude LEFT JOIN explicitly: the substring JOIN LATERAL also occurs inside LEFT JOIN LATERAL.
NEW_JOIN="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT position('LEFT JOIN LATERAL (' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))=0 AND position('JOIN LATERAL (' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0 AND position('FROM androiddb_v0.agent_devices ad' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0 AND position('ad.revoked_at IS NULL' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0 AND position($q$ad.status IS DISTINCT FROM 'revoked'$q$ IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0")"

if [ "$NEW_JOIN" = "t" ] && [ "$OLD_JOIN" = "t" ]; then
  die "Dashboard memiliki penanda lama dan baru sekaligus; perlu audit manual, tidak ada perubahan."
elif [ "$NEW_JOIN" = "t" ]; then
  log "DB060_JOIN=ALREADY_APPLIED"
elif [ "$OLD_JOIN" = "t" ]; then
  log "DB060_JOIN=READY_TO_APPLY"
else
  die "Definisi RPC Remote tidak cocok dengan anchor DB060; tidak ada perubahan."
fi

if [ "$MODE" = "audit" ]; then
  log "SELESAI AUDIT. Tidak ada backup, migration, restart API, atau perubahan data."
  log "Kirim seluruh output di atas untuk menentukan apakah duplicate label adalah PC ID yang berbeda atau record revoked/orphan."
  exit 0
fi

[ "$NEW_JOIN" = "t" ] && { log "DB060 sudah aktif; tidak perlu apply."; exit 0; }
[ -r /dev/tty ] || die "Apply memerlukan terminal interaktif."
printf '\nDB target: %s\nMigration: DB060 (Agent aktif/sah wajib untuk PC renter-visible)\n' "$DB_NAME"
printf 'Apply setelah backup? Ketik APPLY-DB060 untuk melanjutkan: '
read -r CONFIRM </dev/tty
[ "$CONFIRM" = "APPLY-DB060" ] || die "Konfirmasi tidak cocok. Tidak ada perubahan."

API_HEALTH="$(curl -fsS --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
[ -n "$API_HEALTH" ] || die "API StarDesk di 127.0.0.1:$API_PORT belum sehat; tidak apply."

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-remote-pc-060.$STAMP.dump"
log "Membuat backup custom database sebelum DB060..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -f "$DB_BACKUP" "$DB_NAME"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup tidak lolos pg_restore --list."
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
chmod 600 "$DB_BACKUP" "$DB_BACKUP.sha256"
log "Backup tervalidasi: $DB_BACKUP"
log "Backup SHA256: $(awk '{print $1}' "$DB_BACKUP.sha256")"

log "Menerapkan DB060 dalam transaksi..."
psql_admin -d "$DB_NAME" -X -v ON_ERROR_STOP=1 -f "$MIGRATION"

NEW_JOIN="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT position('LEFT JOIN LATERAL (' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))=0 AND position('JOIN LATERAL (' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0 AND position('FROM androiddb_v0.agent_devices ad' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0 AND position('ad.revoked_at IS NULL' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0 AND position($q$ad.status IS DISTINCT FROM 'revoked'$q$ IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0")"
[ "$NEW_JOIN" = "t" ] || die "DB060 postflight join gagal. Transaksi migration seharusnya sudah rollback bila error."
META_AFTER="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
[ "$META_AFTER" = "$META" ] || die "Marker metadata berubah tidak terduga: $META_AFTER"
COIN_AFTER="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_AFTER" = "$COIN_CONFIG" ] || die "Kurs Coin berubah tidak terduga: $COIN_AFTER"
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_remote_dashboard(text)','EXECUTE')")" = "t" ] || die "Runtime GRANT Remote dashboard hilang."

API_HEALTH_AFTER="$(curl -fsS --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
[ -n "$API_HEALTH_AFTER" ] || die "API health gagal setelah DB060."
log "DB060_APPLIED=TRUE"
log "Schema/source marker tidak berubah: $META_AFTER"
log "Coin config tidak berubah: $COIN_AFTER"
log "API health terjawab; service tidak direstart."
log "Backup: $DB_BACKUP"
log "Postflight berhasil. Physical Remote Play/PLAY check tetap perlu dilakukan pada HP."
