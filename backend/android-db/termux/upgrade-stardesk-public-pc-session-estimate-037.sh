#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk public PC session estimate 037.
# Read-only projection only: no Coin mutation, active-session interruption, API restart,
# PostgreSQL restart, legacy Billing access, or Cloudflare configuration changes.
[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || { echo "[STAR-DESK-PUBLIC-PC-037] STOP: Khusus Termux Android." >&2; exit 1; }
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
SERVER_DIR="$APP_DIR/server"
ENV_FILE="$SERVER_DIR/.env"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
SOURCE_REF="${ANI_STARDESK_SOURCE_REF:-}"

# Immutable Git blob for migration 037; this is checked before psql is invoked.
MIGRATION_BLOB="de555366a117ff961874c6d4172de7d36b6fad1b"

log(){ printf '[STAR-DESK-PUBLIC-PC-037] %s\n' "$*"; }
die(){ printf '[STAR-DESK-PUBLIC-PC-037] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
print_session_diagnostics(){
  local session_diagnostics connected_sessions active_matches funded_matches
  session_diagnostics="$(psql_admin -d "$DB_NAME" -F '|' -Atqc "
WITH public_candidates AS (
  SELECT s.status,
         s.last_billed_at,
         s.hourly_coin_units,
         coalesce(d.stardesk_session_state,'unknown') AS host_state,
         coalesce(wallet.valid_coins,0)::numeric AS valid_coins
  FROM androiddb_v0.coin_rental_sessions s
  JOIN androiddb_v0.rental_pcs pc
    ON pc.id=s.rental_pc_id AND pc.org_id=s.org_id
  JOIN androiddb_v0.agent_devices d ON d.id=s.agent_device_id
  LEFT JOIN LATERAL (
    SELECT coalesce(sum(l.remaining_coins),0)::numeric AS valid_coins
    FROM androiddb_v0.coin_wallets w
    JOIN androiddb_v0.coin_lots l ON l.wallet_id=w.id
    WHERE w.rental_account_id=s.rental_account_id
      AND l.expires_at>clock_timestamp()
      AND l.remaining_coins>0
  ) wallet ON TRUE
)
SELECT
  count(*) FILTER (WHERE status='connected'),
  count(*) FILTER (
    WHERE status='connected'
      AND host_state='active'
      AND last_billed_at IS NOT NULL
      AND hourly_coin_units>0
  ),
  count(*) FILTER (
    WHERE status='connected'
      AND host_state='active'
      AND last_billed_at IS NOT NULL
      AND hourly_coin_units>0
      AND valid_coins>0
  )
FROM public_candidates
")"
  IFS='|' read -r connected_sessions active_matches funded_matches <<< "$session_diagnostics"
  log "Diagnostik aman (jumlah saja): CONNECTED=$connected_sessions • CONNECTED+HOST_ACTIVE=$active_matches • dengan lot Coin valid=$funded_matches"
  if [ "$connected_sessions" != "$active_matches" ]; then
    log "CATATAN: tidak semua sesi CONNECTED memenuhi status Host ACTIVE dan mapping PC/Agent yang diperlukan."
  fi
  if [ "$active_matches" != "$funded_matches" ]; then
    log "CATATAN: sebagian sesi aktif tidak memiliki lot Coin yang masih berlaku; estimasi dapat bernilai nol."
  fi
}

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl sha1sum sv grep chmod readlink date mkdir cp rm wc tr awk; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "ANI_STARDESK_SOURCE_REF wajib SHA commit immutable 40 karakter."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan; tidak akan membuat/menyalakan cluster."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL existing belum siap; tidak akan restart PostgreSQL."
[ -s "$SERVER_DIR/server.mjs" ] && [ -s "$ENV_FILE" ] || die "API StarDesk Custom existing tidak ditemukan."
grep -q '^PORT=8789
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom harus tetap run sebelum audit."
curl --fail --silent --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" -o /dev/null || die "Health API StarDesk Custom gagal sebelum perubahan."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik $DB_OWNER_ROLE."
ROLE_CHECK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname IN ('$DB_OWNER_ROLE','$RUNTIME_ROLE','$API_DB_USER')")"
[ "$ROLE_CHECK" = "3" ] || die "Role StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
case "$META" in
  "androiddb_v0_037_public_pc_session_estimate|$RUNTIME_ROLE|$API_DB_USER")
    FUNCTION_OK="$(psql_admin -d "$DB_NAME" -Atqc \
      "SELECT position('public_session_estimate' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0")"
    [ "$FUNCTION_OK" = "t" ] || die "Metadata 037 ada tetapi fungsi dashboard tidak memuat proyeksi publik."
    log "Migration 037 sudah aktif. Tidak ada perubahan dilakukan."
    print_session_diagnostics
    exit 0
    ;;
  "androiddb_v0_036_coin_native_rp10|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "DB harus tepat pada baseline 036; metadata sekarang: $META" ;;
esac

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "DB harus native Coin scale 1 / Rp10; ditemukan $COIN_CONFIG."
FUNCTION_EXISTS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL")"
[ "$FUNCTION_EXISTS" = "t" ] || die "RPC dashboard Remote tidak ditemukan."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-public-pc-037.XXXXXX")"
cleanup(){ [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
MIGRATION="$TMP_DIR/037_public_pc_session_estimate.sql"
fetch_pinned_file(){
  local path="$1" dest="$2" expected="$3" n actual
  rm -f "$dest"
  if ! curl -fsSL --retry 2 \
      "https://cdn.jsdelivr.net/gh/anigamesready/Billing_stardesk_custom@$SOURCE_REF/$path" -o "$dest"; then
    rm -f "$dest"
    curl -fsSL --retry 2 \
      "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$SOURCE_REF/$path" -o "$dest" || die "Gagal mengambil source immutable: $path"
  fi
  [ -s "$dest" ] || die "Source kosong: $path"
  n="$(wc -c < "$dest" | tr -d '[:space:]')"
  actual="$({ printf 'blob %s\0' "$n"; cat "$dest"; } | sha1sum | awk '{print $1}')"
  [ "$actual" = "$expected" ] || die "Checksum source tidak cocok: $path (actual $actual)"
}
log "Mengambil migration 037 dari commit immutable $SOURCE_REF..."
fetch_pinned_file "backend/android-db/migrations/037_public_pc_session_estimate.sql" "$MIGRATION" "$MIGRATION_BLOB"

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-public-pc-037.$STAMP.dump"
log "Membuat dan memverifikasi backup database sebelum mengubah fungsi dashboard."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database kosong/gagal."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database tidak lolos pemeriksaan."
chmod 600 "$DB_BACKUP"

log "Memasang patch fungsi dashboard secara transaksional. Sesi aktif dan saldo tidak disentuh."
if ! { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } |
    psql_admin -d "$DB_NAME" >"$TMP_DIR/migration.log" 2>&1; then
  cat "$TMP_DIR/migration.log"
  die "Migration 037 gagal; transaksi PostgreSQL rollback. API tetap berjalan. Backup: $DB_BACKUP"
fi
cat "$TMP_DIR/migration.log"

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  (SELECT schema_version='androiddb_v0_037_public_pc_session_estimate'
   FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)
  AND (SELECT position('public_session_estimate' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0)
  AND (SELECT coin_scale=1 AND coin_price_rupiah=10
       FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)")"
[ "$POSTCHECK" = "t" ] || die "Post-check 037 gagal. API tidak direstart. Backup: $DB_BACKUP"

# Confirm session/Agent/wallet predicates without printing renter identifiers.
print_session_diagnostics

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom berubah status setelah migration."
curl --fail --silent --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" -o /dev/null || die "Health API StarDesk Custom gagal setelah migration."

log "BERHASIL: setiap PC CONNECTED + Host ACTIVE dapat menampilkan estimasi sisa AniCoin dan finish time."
log "Payload publik hanya berisi angka sisa, detik estimasi, dan waktu selesai; User ID/nama/ID penyewa tidak dikeluarkan."
log "Tidak ada saldo/lot/ledger/session yang diubah, tidak ada service atau database lama yang disentuh."
log "Backup database: $DB_BACKUP"
 "$ENV_FILE" || die "API target bukan port 8789."

# Confirm the existing API service actually loads this .env and connects only to
# the isolated StarDesk Custom database over loopback, never the legacy Billing DB.
SERVICE_RUN_FILE="$PREFIX/var/service/$SERVICE_NAME/run"
[ -s "$SERVICE_RUN_FILE" ] || die "File run service StarDesk Custom tidak ditemukan."
grep -Fq "$ENV_FILE" "$SERVICE_RUN_FILE" || die "Service API tidak memuat .env StarDesk Custom yang diharapkan."
DB_URL_COUNT="$(grep -c '^DATABASE_URL=' "$ENV_FILE" || true)"
[ "$DB_URL_COUNT" = "1" ] || die "DATABASE_URL pada .env harus tepat satu."
DB_URL="$(sed -n 's/^DATABASE_URL=//p' "$ENV_FILE")"
case "$DB_URL" in
  postgresql://*@127.0.0.1:5432/stardesk_custom_v0\?*|postgres://*@127.0.0.1:5432/stardesk_custom_v0\?*) ;;
  *) die "DATABASE_URL API tidak menunjuk ke stardesk_custom_v0 di loopback; tidak ada perubahan dilakukan." ;;
esac

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom harus tetap run sebelum audit."
curl --fail --silent --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" -o /dev/null || die "Health API StarDesk Custom gagal sebelum perubahan."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik $DB_OWNER_ROLE."
ROLE_CHECK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname IN ('$DB_OWNER_ROLE','$RUNTIME_ROLE','$API_DB_USER')")"
[ "$ROLE_CHECK" = "3" ] || die "Role StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
case "$META" in
  "androiddb_v0_037_public_pc_session_estimate|$RUNTIME_ROLE|$API_DB_USER")
    FUNCTION_OK="$(psql_admin -d "$DB_NAME" -Atqc \
      "SELECT position('public_session_estimate' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0")"
    [ "$FUNCTION_OK" = "t" ] || die "Metadata 037 ada tetapi fungsi dashboard tidak memuat proyeksi publik."
    log "Migration 037 sudah aktif. Tidak ada perubahan dilakukan."
    print_session_diagnostics
    exit 0
    ;;
  "androiddb_v0_036_coin_native_rp10|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "DB harus tepat pada baseline 036; metadata sekarang: $META" ;;
esac

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "DB harus native Coin scale 1 / Rp10; ditemukan $COIN_CONFIG."
FUNCTION_EXISTS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL")"
[ "$FUNCTION_EXISTS" = "t" ] || die "RPC dashboard Remote tidak ditemukan."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-public-pc-037.XXXXXX")"
cleanup(){ [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
MIGRATION="$TMP_DIR/037_public_pc_session_estimate.sql"
fetch_pinned_file(){
  local path="$1" dest="$2" expected="$3" n actual
  rm -f "$dest"
  if ! curl -fsSL --retry 2 \
      "https://cdn.jsdelivr.net/gh/anigamesready/Billing_stardesk_custom@$SOURCE_REF/$path" -o "$dest"; then
    rm -f "$dest"
    curl -fsSL --retry 2 \
      "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$SOURCE_REF/$path" -o "$dest" || die "Gagal mengambil source immutable: $path"
  fi
  [ -s "$dest" ] || die "Source kosong: $path"
  n="$(wc -c < "$dest" | tr -d '[:space:]')"
  actual="$({ printf 'blob %s\0' "$n"; cat "$dest"; } | sha1sum | awk '{print $1}')"
  [ "$actual" = "$expected" ] || die "Checksum source tidak cocok: $path (actual $actual)"
}
log "Mengambil migration 037 dari commit immutable $SOURCE_REF..."
fetch_pinned_file "backend/android-db/migrations/037_public_pc_session_estimate.sql" "$MIGRATION" "$MIGRATION_BLOB"

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-public-pc-037.$STAMP.dump"
log "Membuat dan memverifikasi backup database sebelum mengubah fungsi dashboard."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database kosong/gagal."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database tidak lolos pemeriksaan."
chmod 600 "$DB_BACKUP"

log "Memasang patch fungsi dashboard secara transaksional. Sesi aktif dan saldo tidak disentuh."
if ! { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } |
    psql_admin -d "$DB_NAME" >"$TMP_DIR/migration.log" 2>&1; then
  cat "$TMP_DIR/migration.log"
  die "Migration 037 gagal; transaksi PostgreSQL rollback. API tetap berjalan. Backup: $DB_BACKUP"
fi
cat "$TMP_DIR/migration.log"

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  (SELECT schema_version='androiddb_v0_037_public_pc_session_estimate'
   FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)
  AND (SELECT position('public_session_estimate' IN pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0)
  AND (SELECT coin_scale=1 AND coin_price_rupiah=10
       FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)")"
[ "$POSTCHECK" = "t" ] || die "Post-check 037 gagal. API tidak direstart. Backup: $DB_BACKUP"

# Confirm session/Agent/wallet predicates without printing renter identifiers.
print_session_diagnostics

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom berubah status setelah migration."
curl --fail --silent --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" -o /dev/null || die "Health API StarDesk Custom gagal setelah migration."

log "BERHASIL: setiap PC CONNECTED + Host ACTIVE dapat menampilkan estimasi sisa AniCoin dan finish time."
log "Payload publik hanya berisi angka sisa, detik estimasi, dan waktu selesai; User ID/nama/ID penyewa tidak dikeluarkan."
log "Tidak ada saldo/lot/ledger/session yang diubah, tidak ada service atau database lama yang disentuh."
log "Backup database: $DB_BACKUP"
