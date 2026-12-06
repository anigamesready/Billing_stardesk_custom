#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB 044 -> Remote-only public PC Coin/ETA projection.
# Additive RPC patch only: no wallet, Coin lot, ledger, rental session, Admin UI,
# API source, Worker/Relay, or running service is replaced or restarted.

log(){ printf '[STAR-DESK-REMOTE-045] %s\n' "$*"; }
die(){ printf '[STAR-DESK-REMOTE-045] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "\${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="\${ANI_STARDESK_SOURCE_REF:-}"
MIGRATION_BLOB="45de42bbb90e3b61da5f5a92dbb3d47f7cb4d5e6"

APP_DIR="$HOME/ani-games-stardesk-custom-v0"
API_DIR="$APP_DIR/server"
ENV_FILE="$API_DIR/.env"
API_FILE="$API_DIR/server.mjs"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""

for bin in psql pg_isready pg_dump pg_restore node curl sha1sum sha256sum sv grep date mkdir chmod mktemp rm readlink awk wc tr; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia di Termux."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "ANI_STARDESK_SOURCE_REF harus commit SHA immutable 40 karakter."
[[ "$MIGRATION_BLOB" =~ ^[0-9a-f]{40}$ ]] || die "Migration Git blob SHA tidak valid."

psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL existing tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL existing belum siap; tidak ada restart otomatis."
[ -d "$SERVICE_DIR" ] || die "Service API StarDesk Custom tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API StarDesk Custom existing tidak ditemukan."
SERVICE_RUN_FILE="$SERVICE_DIR/run"
[ -s "$SERVICE_RUN_FILE" ] || die "Run file service StarDesk tidak ditemukan."
grep -Fq "$ENV_FILE" "$SERVICE_RUN_FILE" || die "Service tidak memuat .env API StarDesk yang diharapkan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die "PORT pada .env harus tepat satu."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API bukan port khusus StarDesk 8789."
export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "API StarDesk harus tetap berjalan sebelum migrasi."
grep -Fq "androiddb_v0_remote_dashboard" "$API_FILE" || die "RPC Remote dashboard tidak ada di API allowlist."
curl --fail --silent --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" -o /dev/null || die "Health API StarDesk gagal sebelum migrasi."

DB_URL_CHECK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [file,dbName,dbUser]=process.argv.slice(2);
const entries=readFileSync(file,"utf8").split(/\r?\n/).filter(x=>/^\s*(?:export\s+)?DATABASE_URL\s*=/.test(x));
if(entries.length!==1)process.exit(2);
const raw=entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/,"").trim().replace(/^(['"])(.*)\1$/,"$2");
try{
 const u=new URL(raw);
 const db=decodeURIComponent(u.pathname.replace(/^\/+/,""));
 const host=u.hostname.toLowerCase();
 process.stdout.write(db===dbName&&decodeURIComponent(u.username)===dbUser&&
  ["127.0.0.1","localhost","::1"].includes(host)&&(!u.port||u.port==="5432")?"t":"f");
}catch{process.stdout.write("f")}
NODE
)" || die "DATABASE_URL API tidak dapat diverifikasi."
[ "$DB_URL_CHECK" = "t" ] || die "API tidak menunjuk ke login role/database/loopback khusus StarDesk."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
    "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."
EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
[ "$EXPECTED_PGDATA" = "$(readlink -f "$SERVER_PGDATA")" ] || die "Cluster PostgreSQL aktif tidak sesuai."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik $DB_OWNER_ROLE."

META="$(psql_admin -d "$DB_NAME" -Atqc \
 "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
case "$META" in
 "androiddb_v0_044_admin_daily_rental_pc_schedule|ADMIN_DAILY_RENTAL_PC_SCHEDULE_044|$RUNTIME_ROLE|$API_DB_USER" | \
 "androiddb_v0_044_admin_daily_rental_pc_schedule|REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045|$RUNTIME_ROLE|$API_DB_USER") ;;
 *) die "DB harus tepat baseline StarDesk 044; metadata sekarang: $META" ;;
esac
COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
 "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Coin harus native scale 1 / Rp10; ditemukan $COIN_CONFIG."
ROLE_COUNT="$(psql_admin -d postgres -Atqc \
 "SELECT count(*) FROM pg_roles WHERE rolname IN ('$RUNTIME_ROLE','$API_DB_USER')")"
[ "$ROLE_COUNT" = "2" ] || die "Role runtime/login StarDesk tidak lengkap."
FUNCTIONS_OK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL
 AND to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NOT NULL
 AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_remote_dashboard(text)','EXECUTE')
")"
[ "$FUNCTIONS_OK" = "t" ] || die "RPC dashboard atau projected Coin helper 040 belum siap."

if [ "$META" = "androiddb_v0_044_admin_daily_rental_pc_schedule|REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045|$RUNTIME_ROLE|$API_DB_USER" ]; then
  HELPER_OK="$(psql_admin -d "$DB_NAME" -Atqc "
    SELECT to_regprocedure('private.androiddb_v0_public_pc_session_estimate(uuid,timestamptz)') IS NOT NULL
     AND position('public_session_estimate' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0
  ")"
  [ "$HELPER_OK" = "t" ] || die "Fitur ditandai 045 tetapi helper/RPC tidak lengkap."
  log "Remote public estimate 045 sudah aktif. Tidak ada perubahan DB."
  exit 0
fi

TMP_DIR="$(mktemp -d "$PREFIX/tmp/remote-public-estimate-045.XXXXXX")"
cleanup(){ [ -z "\${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
MIGRATION="$TMP_DIR/045_remote_public_pc_session_estimate.sql"
curl -4 --fail --location --silent --show-error \
 "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/backend/android-db/migrations/045_remote_public_pc_session_estimate.sql" \
 -o "$MIGRATION" || die "Gagal mengunduh migration 045 dari commit immutable."
[ -s "$MIGRATION" ] || die "Migration kosong."
ACTUAL_BLOB="$({ printf 'blob %s\0' "$(wc -c < "$MIGRATION" | tr -d '[:space:]')"; cat "$MIGRATION"; } | sha1sum | awk '{print $1}')"
[ "$ACTUAL_BLOB" = "$MIGRATION_BLOB" ] || die "Checksum Git blob migration 045 tidak cocok."

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-remote-public-estimate-045.$STAMP.dump"
log "Membuat dan memverifikasi backup sebelum patch RPC Remote..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
 --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database tidak valid."
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
chmod 600 "$DB_BACKUP" "$DB_BACKUP.sha256"
log "Backup database tervalidasi: $DB_BACKUP"

log "Memasang satu patch RPC Remote secara transaksional. Tidak mengubah server.mjs/API/service."
if ! psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION"; then
  die "Migration 045 gagal; PostgreSQL membatalkan transaksi. API tetap berjalan. Backup: $DB_BACKUP"
fi

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT m.schema_version='androiddb_v0_044_admin_daily_rental_pc_schedule'
 AND m.source_ref='REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'
 AND c.coin_scale=1 AND c.coin_price_rupiah=10
 AND to_regprocedure('private.androiddb_v0_public_pc_session_estimate(uuid,timestamptz)') IS NOT NULL
 AND position('public_session_estimate' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0
FROM private.stardesk_custom_install_meta m
CROSS JOIN androiddb_v0.coin_unit_config c
WHERE m.singleton IS TRUE AND c.singleton IS TRUE
")" || die "Postcheck RPC/metadata gagal."
[ "$POSTCHECK" = "t" ] || die "Postcheck 045 gagal; tidak ada service yang di-restart."

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "API berubah status selama migrasi."
curl --fail --silent --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" -o /dev/null || die "Health API gagal setelah migrasi."

DIAGNOSTICS="$(psql_admin -d "$DB_NAME" -F '|' -Atqc "
SELECT count(*) FILTER (WHERE s.status='connected'),
       count(*) FILTER (WHERE s.status='connected'
        AND d.stardesk_session_state='active' AND s.last_billed_at IS NOT NULL
        AND s.hourly_coin_units>0),
       count(*) FILTER (WHERE s.status='connected'
        AND d.stardesk_session_state='active' AND s.last_billed_at IS NOT NULL
        AND s.hourly_coin_units>0 AND w.valid_coins>0)
FROM androiddb_v0.coin_rental_sessions s
JOIN androiddb_v0.rental_pcs pc ON pc.id=s.rental_pc_id AND pc.org_id=s.org_id
JOIN androiddb_v0.agent_devices d ON d.id=s.agent_device_id AND d.rental_pc_id=pc.id AND d.org_id=pc.org_id
LEFT JOIN LATERAL (
 SELECT coalesce(sum(l.remaining_coins),0)::numeric AS valid_coins
 FROM androiddb_v0.coin_wallets cw JOIN androiddb_v0.coin_lots l ON l.wallet_id=cw.id
 WHERE cw.rental_account_id=s.rental_account_id
  AND l.expires_at>clock_timestamp() AND l.remaining_coins>0
) w ON TRUE
")"
log "Diagnostik agregat (jumlah saja): CONNECTED / CONNECTED+HOST_ACTIVE+MAPPED / memiliki lot valid = $DIAGNOSTICS"
log "BERHASIL: Remote public Coin/time projection aktif pada RPC Android DB."
log "Schema 044 tetap dipertahankan; source_ref menandai fitur Remote 045."
log "Tidak ada saldo, lot, ledger, sesi, PC, pairing, API source, Worker, Relay atau layanan yang diganti."
log "API 8789 tetap hidup tanpa restart. Backup: $DB_BACKUP"
