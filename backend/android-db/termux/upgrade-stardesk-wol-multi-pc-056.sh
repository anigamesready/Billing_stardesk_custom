#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

TAG="[STAR-DESK-WOL-MULTI-PC-056]"
log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

RUN_MODE="${1:---audit}"
case "$RUN_MODE" in
  --audit|--apply|--help) ;;
  *) die "Mode tidak dikenal. Gunakan --audit atau --apply." ;;
esac
if [ "$RUN_MODE" = "--help" ]; then
  cat <<'HELP'
StarDesk WoL Multi-PC 056
  bash upgrade-stardesk-wol-multi-pc-056.sh --audit
  bash upgrade-stardesk-wol-multi-pc-056.sh --apply

056 changes only the Android DB v0 WoL binding rule:
one relay may serve multiple PCs; every PC still selects one relay.
The script does not stop/restart the API or PostgreSQL and does not
modify Agent/Client login, Coin/session guard logic, Cloudflare, or secrets.
HELP
  exit 0
fi

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux."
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
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0-before-wol-multi-pc-056-$STAMP.dump"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/wol-multi-pc-056.XXXXXX")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUNDLE_MIGRATION_FILE="$SCRIPT_DIR/../migrations/056_androiddb_v0_wol_multi_pc.sql"
MIGRATION_FILE="$TMP_DIR/056_androiddb_v0_wol_multi_pc.sql"
MIGRATION_URL="https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/51011a6bdb22442ff78422da00090044a24e7d6d/backend/android-db/migrations/056_androiddb_v0_wol_multi_pc.sql"

cleanup(){ [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT INT TERM

for bin in psql pg_isready pg_dump pg_restore curl sha256sum readlink node grep date mkdir id; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia. Script tidak memasang/memperbarui paket."
done

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL yang sudah berjalan tidak siap. Script tidak menyalakan/restart PostgreSQL."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] || die "File .env StarDesk Custom tidak ditemukan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die ".env harus memiliki tepat satu PORT."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "Port API bukan $API_PORT."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath, expectedDb, expectedUser] = process.argv.slice(2);
const entries = readFileSync(envPath,"utf8").split(/\r?\n/).filter(x => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(x));
if (entries.length !== 1) process.exit(2);
const raw = entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/,"").trim().replace(/^(['"])(.*)\1$/,"$2");
try {
  const u = new URL(raw);
  const db = decodeURIComponent(u.pathname.startsWith("/") ? u.pathname.slice(1) : u.pathname);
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
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."

ACTUAL_PGDATA="$(readlink -f "$(psql_admin -d postgres -Atqc 'SHOW data_directory')")"
[ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif berbeda dari PGDATA Termux."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] || die "Database target $DB_NAME tidak ditemukan."
[ "$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")" = "$DB_OWNER_ROLE" ] || die "Owner database target tidak cocok."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role owner tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role runtime tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT CASE WHEN rolcanlogin AND rolinherit AND NOT rolsuper THEN 1 ELSE 0 END FROM pg_roles WHERE rolname='$API_DB_USER'")" = "1" ] || die "Role API login tidak sesuai."

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
case "$META" in
  "androiddb_v0_048_agent_pulse_request_batch|PARTNER_5_TOPUP_CAP_053|$RUNTIME_ROLE|$API_DB_USER"|"androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline wajib rilis DB053 yang sudah diaudit. Metadata ditemukan: $META" ;;
esac

WOL_OBJECTS_OK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('androiddb_v0.rental_pcs') IS NOT NULL AND to_regclass('androiddb_v0.wol_relays') IS NOT NULL AND to_regclass('androiddb_v0.wol_relay_enrollments') IS NOT NULL AND to_regclass('androiddb_v0.wol_relay_pair_codes') IS NOT NULL AND to_regclass('androiddb_v0.wol_relay_commands') IS NOT NULL AND to_regclass('androiddb_v0.wol_relay_binding_events') IS NOT NULL AND to_regprocedure('api.androiddb_v0_agent_pair_wol_relay(text,text)') IS NOT NULL AND to_regprocedure('api.androiddb_v0_wol_relay_poll(text)') IS NOT NULL AND to_regprocedure('api.androiddb_v0_admin_wol_relays(text)') IS NOT NULL")"
[ "$WOL_OBJECTS_OK" = "t" ] || die "Objek WoL DB049 belum lengkap. Tidak ada perubahan."

WOL_TABLE_OWNERS_OK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*)=5 FROM pg_class WHERE relnamespace='androiddb_v0'::regnamespace AND relkind='r' AND relname=ANY(ARRAY['wol_relays','wol_relay_enrollments','wol_relay_pair_codes','wol_relay_commands','wol_relay_binding_events']) AND pg_get_userbyid(relowner)='$DB_OWNER_ROLE'")"
[ "$WOL_TABLE_OWNERS_OK" = "t" ] || die "Ownership tabel WoL tidak sesuai. Tidak ada perubahan."

INDEX_STATE="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coalesce(bool_or(i.indisunique),'f') FROM pg_index i JOIN pg_class x ON x.oid=i.indexrelid JOIN pg_namespace n ON n.oid=x.relnamespace WHERE n.nspname='androiddb_v0' AND x.relname='androiddb_v0_wol_relay_one_pc_uq'")"
PAIR_GUARD_STATE="$(psql_admin -d "$DB_NAME" -Atqc "SELECT position('WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC' IN pg_get_functiondef('api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure))>0")"
BOUND_COUNT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.rental_pcs WHERE wol_relay_id IS NOT NULL")"
SHARED_COUNT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM (SELECT wol_relay_id FROM androiddb_v0.rental_pcs WHERE wol_relay_id IS NOT NULL GROUP BY wol_relay_id HAVING count(*)>1) x")"

log "Database: $DB_NAME"
log "Metadata: $META"
log "PC yang sudah memiliki binding WoL: $BOUND_COUNT"
log "Relay yang sudah dipakai lebih dari satu PC: $SHARED_COUNT"
log "Index unik relay-per-PC masih ada: $INDEX_STATE"
log "Guard pairing lama masih ada: $PAIR_GUARD_STATE"
log "API 8789/.env dan cluster PostgreSQL lokal terverifikasi; service tidak dihentikan."

if [ "$RUN_MODE" = "--audit" ]; then
  if [ "$INDEX_STATE" = "f" ] && [ "$PAIR_GUARD_STATE" = "f" ] &&
     [[ "$META" == *"|WOL_MULTI_PC_056|"* ]]; then
    log "AUDIT LULUS: WoL Multi-PC 056 sudah aktif."
  else
    log "AUDIT: DB049 masih membatasi satu Relay untuk satu PC. Patch 056 siap diterapkan."
  fi
  exit 0
fi

if [ "$INDEX_STATE" = "f" ] && [ "$PAIR_GUARD_STATE" = "f" ] &&
   [[ "$META" == *"|WOL_MULTI_PC_056|"* ]]; then
  log "WoL Multi-PC 056 sudah aktif. Tidak ada perubahan."
  exit 0
fi

if [ -s "$BUNDLE_MIGRATION_FILE" ]; then
  cp "$BUNDLE_MIGRATION_FILE" "$MIGRATION_FILE"
else
  log "Mengambil migration 056 yang dipatok ke commit rilis..."
  curl -fL --retry 2 --connect-timeout 10 --max-time 45 "$MIGRATION_URL" -o "$MIGRATION_FILE"
fi
[ -s "$MIGRATION_FILE" ] || die "Migration 056 kosong/tidak ditemukan."
grep -Fq "StarDesk Custom 056" "$MIGRATION_FILE" || die "Isi migration 056 tidak sesuai."
grep -Fq "WOL_MULTI_PC_056" "$MIGRATION_FILE" || die "Marker migration 056 tidak sesuai."
grep -Fq "DROP INDEX IF EXISTS androiddb_v0.androiddb_v0_wol_relay_one_pc_uq" "$MIGRATION_FILE" || die "Perubahan index 056 tidak ditemukan."

EXPECTED_CONFIRM="APPLY-STAR-DESK-WOL-MULTI-PC-056"
if [ "${STAR_DESK_CONFIRM:-}" = "$EXPECTED_CONFIRM" ]; then
  log "Konfirmasi eksplisit diterima dari STAR_DESK_CONFIRM."
else
  printf 'Ketik %s untuk membuat backup dan menerapkan WoL Multi-PC 056: ' "$EXPECTED_CONFIRM" > /dev/tty
  read -r CONFIRM < /dev/tty
  [ "$CONFIRM" = "$EXPECTED_CONFIRM" ] || die "Konfirmasi tidak cocok; tidak ada perubahan."
fi

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
log "Membuat backup PostgreSQL sebelum perubahan..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -d "$DB_NAME" -f "$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database kosong."
pg_restore -l "$DB_BACKUP" >/dev/null || die "Backup PostgreSQL tidak dapat dibaca."

log "Menerapkan migration 056 dalam satu transaksi. API, PostgreSQL, login, Agent dan session guard tetap berjalan."
{
  printf "SET ROLE %s;\n" "$DB_OWNER_ROLE"
  cat "$MIGRATION_FILE"
} | psql_admin -d "$DB_NAME"

POSTFLIGHT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT (SELECT source_ref='WOL_MULTI_PC_056' FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE) AND NOT EXISTS (SELECT 1 FROM pg_index i JOIN pg_class x ON x.oid=i.indexrelid JOIN pg_namespace n ON n.oid=x.relnamespace WHERE n.nspname='androiddb_v0' AND x.relname='androiddb_v0_wol_relay_one_pc_uq' AND i.indisunique) AND position('WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC' IN pg_get_functiondef('api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure))=0")"
[ "$POSTFLIGHT" = "t" ] || die "Postflight 056 gagal. Backup dipertahankan: $DB_BACKUP"

log "BERHASIL: satu Relay sekarang dapat dipasangkan ke banyak PC."
log "Binding/token lama dipertahankan; setiap PC tetap memiliki konfigurasi MAC/broadcast sendiri."
log "Backup: $DB_BACKUP"
log "Tidak ada perubahan API .env, service, Cloudflare/Worker/secret, Agent pairing umum, login, Coin, session guard, atau port legacy 8788."
