#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

TAG="[STAR-DESK-REMOTE-WOL-MULTI-PC-058]"
log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

RUN_MODE="--audit"
if [ "$#" -ge 1 ]; then RUN_MODE="$1"; fi
case "$RUN_MODE" in
  --audit|--apply|--help) ;;
  *) die "Mode tidak dikenal. Gunakan --audit atau --apply." ;;
esac

if [ "$RUN_MODE" = "--help" ]; then
  cat <<'HELP'
StarDesk Remote WoL Same-Account Multi-PC 058
  bash upgrade-stardesk-remote-wol-multi-pc-058.sh --audit
  bash upgrade-stardesk-remote-wol-multi-pc-058.sh --apply

DB058 permits independent multi-PC Power On requests for one rental account while retaining DB057 shared-Relay queue recovery:
- reuse the existing active request instead of creating a duplicate;
- recover pending requests with the same Android-Keystore idempotency key after login rotation;
- keep one active request per PC while allowing different PCs for the same account;
- allow up to 32 requests per account per 10 minutes;\n- use FIFO, 30-minute command TTL and a bounded 32-command Relay queue;
- retain 1000-Coin eligibility, zero debit, and Agent/StarDesk ready proof.

It does not restart API/PostgreSQL and does not modify login, Agent pairing,
Relay pairing/token, Coin accounting, session guard, Cloudflare/secrets,
API .env, or legacy port 8788.
HELP
  exit 0
fi

[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux."
[ -r /dev/tty ] || [ "$RUN_MODE" = "--audit" ] || die "Mode --apply harus dijalankan dari Termux interaktif."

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
if [ -f "$HOME/.postgres/postgresql.conf" ]; then PGDATA="$HOME/.postgres"; fi
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0-before-remote-wol-multi-pc-058-$STAMP.dump"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/remote-wol-multi-pc-058.XXXXXX")"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUNDLE_MIGRATION_FILE="$SCRIPT_DIR/../migrations/058_remote_wol_multi_pc.sql"
MIGRATION_FILE="$TMP_DIR/057_remote_wol_queue_recovery.sql"
MIGRATION_URL="https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/e4094e962fc34a659917655fb584727e9a884380/backend/android-db/migrations/058_remote_wol_multi_pc.sql"

cleanup(){ [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT INT TERM

for bin in psql pg_isready pg_dump pg_restore curl sha256sum readlink node grep date mkdir id chmod; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia. Script tidak memasang atau memperbarui paket."
done

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 ||
  die "PostgreSQL yang sudah berjalan tidak siap. Script tidak menyalakan atau me-restart PostgreSQL."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] || die "File .env StarDesk Custom tidak ditemukan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die ".env harus memiliki tepat satu PORT."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "Port API bukan $API_PORT."

API_HEALTH="$(curl -fsS --connect-timeout 5 --max-time 10 "http://127.0.0.1:$API_PORT/health")" ||
  die "API 8789 tidak merespons health check. Script tidak akan menyalakan atau me-restart service."
printf '%s' "$API_HEALTH" | grep -Fq '"api":"online"' ||
  die "API 8789 belum menyatakan api:online."
printf '%s' "$API_HEALTH" | grep -Fq '"database":"online"' ||
  die "API 8789 belum menyatakan database:online."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath, expectedDb, expectedUser] = process.argv.slice(2);
const entries = readFileSync(envPath,"utf8").split(/\r?\n/)
  .filter(x => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(x));
if (entries.length !== 1) process.exit(2);
const raw = entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/,"")
  .trim().replace(/^(['"])(.*)\1$/,"$2");
try {
  const u = new URL(raw);
  const db = decodeURIComponent(u.pathname.startsWith("/") ? u.pathname.slice(1) : u.pathname);
  const host = u.hostname.toLowerCase();
  process.stdout.write(
    db===expectedDb &&
    decodeURIComponent(u.username)===expectedUser &&
    ["127.0.0.1","localhost","::1"].includes(host) &&
    (!u.port || u.port==="5432") ? "t":"f"
  );
} catch { process.stdout.write("f"); }
NODE
)" || die "DATABASE_URL lokal tidak dapat diverifikasi."
[ "$DB_URL_OK" = "t" ] || die "DATABASE_URL bukan login lokal stardesk_v0_login ke stardesk_custom_v0."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
[ -n "$EXPECTED_PGDATA" ] || die "PGDATA Termux tidak dapat dipastikan."

ADMIN_CANDIDATES=()
if [ -n "${STAR_DESK_PG_ADMIN_USER:-}" ]; then
  ADMIN_CANDIDATES+=("$STAR_DESK_PG_ADMIN_USER")
fi
ADMIN_CANDIDATES+=("$OS_DB_USER" "postgres")
for candidate in "${ADMIN_CANDIDATES[@]}"; do
  [ -n "$candidate" ] || continue
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
    "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] ||
  die "Superuser PostgreSQL lokal tidak ditemukan. Tidak ada perubahan. Bila role admin lokal diketahui, jalankan ulang dengan STAR_DESK_PG_ADMIN_USER=nama_role."

ACTUAL_PGDATA="$(readlink -f "$(psql_admin -d postgres -Atqc 'SHOW data_directory')")"
[ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] ||
  die "Cluster PostgreSQL aktif berbeda dari PGDATA Termux."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] ||
  die "Database target $DB_NAME tidak ditemukan."
[ "$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")" = "$DB_OWNER_ROLE" ] ||
  die "Owner database target tidak cocok."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] ||
  die "Role owner tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] ||
  die "Role runtime tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT CASE WHEN rolcanlogin AND rolinherit AND NOT rolsuper THEN 1 ELSE 0 END FROM pg_roles WHERE rolname='$API_DB_USER'")" = "1" ] ||
  die "Role API login tidak sesuai."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
EXPECTED_META="androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER"
[ "$META" = "$EXPECTED_META" ] ||
  die "Baseline wajib DB056 aktif tanpa mengubah release marker. Metadata ditemukan: $META"

BASE_OBJECTS_OK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  to_regclass('androiddb_v0.remote_wol_power_requests') IS NOT NULL
  AND to_regclass('androiddb_v0.remote_wol_power_audit_events') IS NOT NULL
  AND to_regclass('androiddb_v0.wol_relay_commands') IS NOT NULL
  AND to_regclass('androiddb_v0.wol_relays') IS NOT NULL
  AND to_regclass('androiddb_v0.rental_pcs') IS NOT NULL
  AND to_regclass('androiddb_v0.agent_devices') IS NOT NULL
  AND to_regclass('androiddb_v0.stardesk_pairings') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_wol_power_on(text,uuid,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_wol_power_status(text,uuid)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_wol_relay_poll(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)') IS NOT NULL
")"
[ "$BASE_OBJECTS_OK" = "t" ] || die "Objek DB052/056 wajib belum lengkap. Tidak ada perubahan."

INDEX_GUARD="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT EXISTS (
  SELECT 1 FROM pg_index i
  JOIN pg_class x ON x.oid=i.indexrelid
  JOIN pg_namespace n ON n.oid=x.relnamespace
  WHERE n.nspname='androiddb_v0'
    AND x.relname='androiddb_v0_remote_wol_one_active_pc_idx'
    AND i.indisunique AND i.indisvalid
)")"
[ "$INDEX_GUARD" = "t" ] || die "Pengaman satu permintaan aktif per PC tidak ditemukan. Tidak ada perubahan."

OLD_056_GUARD="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT NOT EXISTS (
  SELECT 1 FROM pg_index i
  JOIN pg_class x ON x.oid=i.indexrelid
  JOIN pg_namespace n ON n.oid=x.relnamespace
  WHERE n.nspname='androiddb_v0'
    AND x.relname='androiddb_v0_wol_relay_one_pc_uq'
    AND i.indisunique
) AND position(
  'WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC'
  IN pg_get_functiondef('api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure)
)=0
")"
[ "$OLD_056_GUARD" = "t" ] || die "DB056 Multi-PC belum aktif atau terdeteksi berubah. Tidak ada perubahan."

DB058_STATE="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT CASE
  WHEN to_regprocedure('private.androiddb_v0_remote_wol_sync_request(uuid)') IS NOT NULL
    AND to_regprocedure('api.androiddb_v0_remote_wol_power_on(text,uuid,text)') IS NOT NULL
   AND to_regprocedure('api.androiddb_v0_remote_wol_power_status(text,uuid)') IS NOT NULL
   AND to_regprocedure('api.androiddb_v0_admin_wol_enqueue(text,uuid)') IS NOT NULL
   AND to_regprocedure('api.androiddb_v0_wol_relay_poll(text)') IS NOT NULL
   AND to_regprocedure('api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)') IS NOT NULL
  THEN position('REMOTE_WOL_MULTI_PC_058' IN pg_get_functiondef('api.androiddb_v0_remote_wol_power_on(text,uuid,text)'::regprocedure))>0
   AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef('api.androiddb_v0_remote_wol_power_status(text,uuid)'::regprocedure))>0
   AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef('api.androiddb_v0_admin_wol_enqueue(text,uuid)'::regprocedure))>0
   AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef('api.androiddb_v0_wol_relay_poll(text)'::regprocedure))>0
   AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef('api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)'::regprocedure))>0
  ELSE false
END
")"

BOUND_COUNT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.rental_pcs WHERE wol_relay_id IS NOT NULL")"
SHARED_COUNT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM (SELECT wol_relay_id FROM androiddb_v0.rental_pcs WHERE wol_relay_id IS NOT NULL GROUP BY wol_relay_id HAVING count(*)>1) x")"

log "Database: $DB_NAME"
log "Metadata DB056: $META"
log "PC dengan binding WoL: $BOUND_COUNT"
log "Relay yang sudah dipakai lebih dari satu PC: $SHARED_COUNT"
log "Guard satu request aktif per PC: $INDEX_GUARD"
log "Marker Remote WoL Multi-PC 058: $DB058_STATE"
log "API 8789/.env dan cluster PostgreSQL lokal terverifikasi; service tidak dihentikan."

if [ "$RUN_MODE" = "--audit" ]; then
  if [ "$DB058_STATE" = "t" ]; then
    log "AUDIT LULUS: Remote WoL Multi-PC 058 sudah aktif."
  else
    log "AUDIT: DB057 aktif; Same-Account Multi-PC 058 belum diterapkan. Script siap untuk --apply."
  fi
  exit 0
fi

if [ "$DB058_STATE" = "t" ]; then
  log "Remote WoL Multi-PC 058 sudah aktif. Tidak ada perubahan."
  exit 0
fi

if [ -s "$BUNDLE_MIGRATION_FILE" ]; then
  cp "$BUNDLE_MIGRATION_FILE" "$MIGRATION_FILE"
else
  log "Mengambil migration DB057 dari commit yang dipatok..."
  curl -fL --retry 2 --connect-timeout 10 --max-time 60 "$MIGRATION_URL" -o "$MIGRATION_FILE"
fi

[ -s "$MIGRATION_FILE" ] || die "Migration DB057 kosong/tidak ditemukan."
grep -Fq "StarDesk Custom 057" "$MIGRATION_FILE" || die "Header migration DB057 tidak cocok."
grep -Fq "REMOTE_WOL_MULTI_PC_058" "$MIGRATION_FILE" || die "Marker DB057 tidak ditemukan."
grep -Fq "WOL_MULTI_PC_056" "$MIGRATION_FILE" || die "Migration tidak mempertahankan marker DB056."
grep -Fq "androiddb_v0_remote_wol_one_active_pc_idx" "$MIGRATION_FILE" || die "Pengaman satu request aktif per PC tidak ditemukan."
grep -Fq "interval '30 minutes'" "$MIGRATION_FILE" || die "TTL antrean 30 menit tidak ditemukan."
grep -Fq "v_queue_limit constant integer:=32" "$MIGRATION_FILE" || die "Batas antrean Relay 32 tidak ditemukan."
grep -Fq "v_account_request_limit constant integer:=32" "$MIGRATION_FILE" || die "Batas 32 permintaan per akun per 10 menit tidak ditemukan."

EXPECTED_CONFIRM="APPLY-STAR-DESK-REMOTE-WOL-MULTI-PC-058"
printf 'Ketik %s untuk membuat backup dan menerapkan DB057: ' "$EXPECTED_CONFIRM" > /dev/tty
read -r CONFIRM < /dev/tty
[ "$CONFIRM" = "$EXPECTED_CONFIRM" ] || die "Konfirmasi tidak cocok; tidak ada perubahan."

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
log "Membuat backup PostgreSQL sebelum perubahan..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -d "$DB_NAME" -f "$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database kosong."
pg_restore -l "$DB_BACKUP" >/dev/null || die "Backup PostgreSQL tidak dapat dibaca."

log "Menerapkan DB057 dalam satu transaksi. API, PostgreSQL, login, Agent, Relay, Coin dan session guard tetap berjalan."
{
  printf "SET ROLE %s;\n" "$DB_OWNER_ROLE"
  cat "$MIGRATION_FILE"
} | psql_admin -d "$DB_NAME"

POSTFLIGHT="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  position('REMOTE_WOL_MULTI_PC_058' IN pg_get_functiondef('api.androiddb_v0_remote_wol_power_on(text,uuid,text)'::regprocedure))>0
  AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef('api.androiddb_v0_remote_wol_power_status(text,uuid)'::regprocedure))>0
  AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef('api.androiddb_v0_admin_wol_enqueue(text,uuid)'::regprocedure))>0
  AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef('api.androiddb_v0_wol_relay_poll(text)'::regprocedure))>0
  AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef('api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)'::regprocedure))>0
  AND EXISTS (
    SELECT 1 FROM pg_index i
    JOIN pg_class x ON x.oid=i.indexrelid
    JOIN pg_namespace n ON n.oid=x.relnamespace
    WHERE n.nspname='androiddb_v0'
      AND x.relname='androiddb_v0_remote_wol_one_active_pc_idx'
      AND i.indisunique AND i.indisvalid
  )
  AND (SELECT source_ref='WOL_MULTI_PC_056'
       FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)
")"
[ "$POSTFLIGHT" = "t" ] || die "Postflight DB058 gagal. Backup dipertahankan: $DB_BACKUP"

log "BERHASIL: Remote WoL Same-Account Multi-PC 058 terpasang."
log "Multi-PC per akun aktif; batas 32 request per akun/10 menit dan 32 command per Relay, FIFO TTL 30 menit; ACK idempotent DB057 tetap dipertahankan."
log "Unique guard satu request aktif per PC tetap dipertahankan."
log "Backup: $DB_BACKUP"
log "Metadata DB056 dipertahankan. Tidak ada perubahan .env, service, Cloudflare/Worker/secret, Agent/Relay pairing, login, Coin debit, session guard, atau port legacy 8788."
