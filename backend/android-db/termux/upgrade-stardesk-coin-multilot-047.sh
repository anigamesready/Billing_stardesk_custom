#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB046 -> DB047. Pinned to the commit that introduced migration 047.
readonly SOURCE_REF="c969d4b03f3a44885c9773ee27f19efabbcee7cc"
readonly SOURCE_PATH="backend/android-db/migrations/047_coin_multilot_estimate.sql"
readonly DB_NAME="stardesk_custom_v0"
readonly DB_PORT="5432"
readonly API_PORT="8789"
readonly API_SERVICE="stardesk-custom-v0-api"
readonly APP_DIR="$HOME/ani-games-stardesk-custom-v0"

log(){ printf '[STAR-DESK COIN 047] %s\n' "$*"; }
die(){ printf '[STAR-DESK COIN 047] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Jalankan dari Termux Android."
for bin in psql pg_dump curl sha256sum; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done

[ -d "$APP_DIR" ] || die "Folder StarDesk tidak ditemukan: $APP_DIR"
[ -f "$APP_DIR/server/.env" ] || die "File konfigurasi API StarDesk tidak ditemukan."
if command -v sv >/dev/null 2>&1; then
  sv status "$API_SERVICE" 2>&1 | grep -q '^run:' || die "API StarDesk harus sedang berjalan."
fi

PG_ADMIN_USER=""
for candidate in "$(id -un)" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc 'SELECT 1' >/dev/null 2>&1; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Akun PostgreSQL lokal tidak tersedia."

psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

DB_EXISTS="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_EXISTS" = "1" ] || die "Database $DB_NAME tidak ditemukan."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "stardesk_v0_owner" ] || die "Owner database tidak cocok."

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
case "$META" in
  "androiddb_v0_046_agent_pulse_request_batch|stardesk_v0_runtime|stardesk_v0_login"|"androiddb_v0_047_coin_multilot_estimate|stardesk_v0_runtime|stardesk_v0_login") ;;
  *) die "DB harus berada pada baseline 046; terdeteksi: $META" ;;
esac

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs harus 1 Coin = Rp10; terdeteksi: $COIN_CONFIG"

HELPER_EXISTS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NOT NULL")"
[ "$HELPER_EXISTS" = "t" ] || die "Fungsi proyeksi DB040 tidak ditemukan."

if [[ "$META" == androiddb_v0_047_coin_multilot_estimate\|* ]]; then
  log "DB sudah DB047. Tidak ada perubahan yang diperlukan."
  exit 0
fi

TMP_DIR="$(mktemp -d "$PREFIX/tmp/coin-047.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
MIGRATION="$TMP_DIR/047_coin_multilot_estimate.sql"

log "Mengunduh migration 047 dari commit tetap $SOURCE_REF..."
curl -4 --fail --location --silent --show-error \
  "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$SOURCE_REF/$SOURCE_PATH" \
  -o "$MIGRATION"
[ -s "$MIGRATION" ] || die "Migration yang diunduh kosong."
grep -q "ANDROIDDB_V0_047_REQUIRES_DB_046" "$MIGRATION" || die "Isi migration tidak cocok."
grep -q "v_cursor:=v_cursor+make_interval" "$MIGRATION" || die "Patch agregasi lot tidak ditemukan."

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-coin-047.$STAMP.dump"
log "Membuat backup database sebelum perubahan..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -f "$BACKUP" "$DB_NAME"
[ -s "$BACKUP" ] || die "Backup database kosong; migration dibatalkan."
log "Backup tersimpan: $BACKUP"

log "Menerapkan hanya fungsi estimasi DB047..."
psql_admin -d "$DB_NAME" -f "$MIGRATION"

POST="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  (SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)
  ||'|'||
  (SELECT position('v_cursor:=v_cursor+make_interval' IN regexp_replace(
     pg_get_functiondef('private.androiddb_v0_coin_projected_end_at(uuid)'::regprocedure),
     '[[:space:]]+','','g'))>0)
  ||'|'||
  (SELECT position('RETURNv_cursor+make_interval' IN regexp_replace(
     pg_get_functiondef('private.androiddb_v0_coin_projected_end_at(uuid)'::regprocedure),
     '[[:space:]]+','','g'))=0)
")"
[ "$POST" = "androiddb_v0_047_coin_multilot_estimate|t|t" ] || die "Post-check DB047 gagal: $POST"

log "Berhasil. Estimasi sekarang menjumlahkan durasi semua lot FIFO yang masih dapat dipakai."
log "Tidak ada saldo/lot/top-up/sesi/tarif yang diubah. APK, Admin, Worker, Relay, dan service API tidak di-restart."
log "Pemeriksaan health API:"
curl -fsS --connect-timeout 3 --max-time 8 "http://127.0.0.1:$API_PORT/health" || log "Health endpoint tidak dapat diverifikasi; database migration telah lolos post-check."
printf '\n'
