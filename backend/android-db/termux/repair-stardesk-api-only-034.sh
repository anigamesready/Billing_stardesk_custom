#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# API-only recovery for StarDesk Custom DB 034 (1 Coin = Rp10).
# Never runs migrations or coin conversion; never restarts PostgreSQL/legacy services.
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
SERVER_DIR="$APP_DIR/server"
ENV_FILE="$SERVER_DIR/.env"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
SERVICE_NAME="stardesk-custom-v0-api"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
SOURCE_REF="ad509af3c497d7e277df78b7c9ea4583e71e32d4"
SOURCE_URL="https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$SOURCE_REF/backend/android-db/server/server.mjs"

log(){ printf '[STARDESK-API-ONLY] %s\n' "$*"; }
die(){ printf '[STARDESK-API-ONLY] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/sv" ] || die "Jalankan dari Termux."
for bin in node curl psql pg_isready sv grep cp chmod date mktemp sleep seq; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -s "$SERVER_DIR/server.mjs" ] && [ -s "$ENV_FILE" ] || die "File API/.env tidak ditemukan."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan. Tidak ada perubahan dilakukan."
grep -qx 'PORT=8789' "$ENV_FILE" || die "PORT .env bukan 8789."
grep -qx 'ANI_BIND=127.0.0.1' "$ENV_FILE" || die "ANI_BIND bukan loopback 127.0.0.1; hentikan untuk audit keamanan."
export SVDIR="$PREFIX/var/service"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "API service harus sedang run."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL tidak siap."

PG_ADMIN_USER=""
for candidate in "$(id -un)" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
    "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  androiddb_v0_033_remote_session_reservation_recovery|androiddb_v0_034_anicoin_rp10) ;;
  *) die "Metadata DB tidak dikenal ($META). Tidak mengubah DB/API." ;;
esac
COIN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN" = "100|10" ] || die "Kurs DB bukan skala 100 dan Rp10/Coin ($COIN). Tidak mengubah apa pun."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-api-only.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
API_BACKUP="$APP_DIR/backups/api/server.mjs.before-api-only.$(date +%Y%m%d-%H%M%S)"
mkdir -p "$APP_DIR/backups/api"
cp -p "$SERVER_DIR/server.mjs" "$API_BACKUP"
chmod 600 "$API_BACKUP"

rollback(){
  log "Memulihkan file API sebelumnya..."
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  chmod 600 "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  for n in $(seq 1 15); do
    if curl -fsS --connect-timeout 1 --max-time 2 "http://127.0.0.1:$API_PORT/health" >/dev/null 2>&1; then
      log "API sebelumnya kembali merespons health."
      return 0
    fi
    sleep 1
  done
  log "PERINGATAN: cek service manual; backup API aman di $API_BACKUP"
}

log "Mengunduh API dari commit immutable $SOURCE_REF..."
if ! curl --fail --location --silent --show-error --connect-timeout 10 --max-time 90 "$SOURCE_URL" -o "$TMP_DIR/server.mjs"; then
  die "Unduhan source gagal. API aktif tidak disentuh."
fi
[ -s "$TMP_DIR/server.mjs" ] || die "Source kosong. API aktif tidak disentuh."
grep -q 'androiddb_v0_coin_response_metadata' "$TMP_DIR/server.mjs" || die "Source bukan API Coin 034. API aktif tidak disentuh."
node --check "$TMP_DIR/server.mjs" || die "Syntax API baru tidak valid. API aktif tidak disentuh."

log "Memasang file API baru (tanpa menyentuh DB)..."
cp "$TMP_DIR/server.mjs" "$SERVER_DIR/server.mjs.new"
chmod 600 "$SERVER_DIR/server.mjs.new"
mv -f "$SERVER_DIR/server.mjs.new" "$SERVER_DIR/server.mjs"

log "Restart hanya $SERVICE_NAME; health-check dibatasi total 20 detik..."
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1; then
  rollback
  die "Restart gagal. File API sebelumnya dipulihkan."
fi

HEALTH_OK=0
HEALTH_DEADLINE=$((SECONDS + 20))
while (( SECONDS < HEALTH_DEADLINE )); do
  REMAINING=$((HEALTH_DEADLINE - SECONDS))
  if curl -fsS --connect-timeout 1 --max-time "$REMAINING" "http://127.0.0.1:$API_PORT/health" -o "$TMP_DIR/health.json" 2>/dev/null \
    && grep -q '"app":"Ani Games Ready Local Server"' "$TMP_DIR/health.json" \
    && grep -q '"api":"online"' "$TMP_DIR/health.json" \
    && grep -q '"database":"online"' "$TMP_DIR/health.json"; then
    HEALTH_OK=1; break
  fi
  (( SECONDS < HEALTH_DEADLINE )) && sleep 1
done
if [ "$HEALTH_OK" -ne 1 ]; then
  rollback
  die "API baru tidak mencapai health baru setelah retry. DB 034 tetap aman; API sebelumnya dipulihkan."
fi

rpc_route_check(){
  local rpc="$1" body="$TMP_DIR/rpc-$rpc.json" status
  status="$(curl --silent --connect-timeout 2 --max-time 5 -o "$body" -w '%{http_code}' \
    -X POST -H 'content-type: application/json' --data '{}' \
    "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" 2>/dev/null || true)"
  [ "$status" = "401" ] && grep -q 'AUTH_REQUIRED' "$body"
}
for rpc in androiddb_v0_remote_dashboard androiddb_v0_remote_coin_wallet androiddb_v0_remote_coin_history \
  androiddb_v0_remote_coin_create_topup androiddb_v0_remote_session_status \
  androiddb_v0_admin_dashboard androiddb_v0_admin_agent_list; do
  if ! rpc_route_check "$rpc"; then
    rollback
    die "RPC preflight $rpc gagal. API sebelumnya dipulihkan; DB tidak diubah."
  fi
done

# Update only the install marker after new API health + all seven route checks pass.
UPDATED="$(psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" -Atq <<'SQL'
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_034_anicoin_rp10', source_ref=:'source_ref'
WHERE singleton AND runtime_role='stardesk_v0_runtime' AND api_login_role='stardesk_v0_login'
  AND schema_version IN ('androiddb_v0_033_remote_session_reservation_recovery','androiddb_v0_034_anicoin_rp10')
RETURNING schema_version;
SQL
)"
[ "$UPDATED" = "androiddb_v0_034_anicoin_rp10" ] || {
  rollback
  die "Marker metadata tidak berhasil diperbarui; API dipulihkan untuk mencegah status campur."
}

chmod 600 "$ENV_FILE"
log "BERHASIL: API baru online, DB online, dan 7 RPC preflight lulus."
log "Kurs tetap Rp10/Coin; tidak ada migrasi/konversi Coin yang dijalankan."
log "Backup API lama: $API_BACKUP"
