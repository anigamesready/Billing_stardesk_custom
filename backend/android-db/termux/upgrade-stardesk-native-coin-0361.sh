#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Native Coin 036 — every DB Coin value is the displayed Coin amount.
# Scope: stardesk_custom_v0, API 8789 and stardesk-custom-v0-api only.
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
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
SOURCE_REF="${ANI_STARDESK_SOURCE_REF:-}"

# Immutable Git blobs for the migration and generic API used in this build.
MIGRATION_BLOB="c5f128448575eb4be5b2500fa921e6590aa90282"
SERVER_BLOB="3d08d0de0455aaaf679b267a75b73de8e8649fe6"

log(){ printf '[STAR-DESK-NATIVE-036.1] %s\n' "$*"; }
die(){ printf '[STAR-DESK-NATIVE-036.1] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl sha1sum sv grep chmod readlink date mkdir cp rm tail wc tr awk sleep sed seq; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "ANI_STARDESK_SOURCE_REF wajib SHA commit 40 karakter."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap; script tidak akan menyalakannya."
[ -s "$SERVER_DIR/server.mjs" ] && [ -s "$ENV_FILE" ] || die "API StarDesk Custom existing tidak ditemukan."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom tidak ditemukan."
grep -q '^PORT=8789$' "$ENV_FILE" || die "API target bukan port 8789."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom harus run sebelum audit."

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
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  "androiddb_v0_035_admin_unified_agent_tariff|$RUNTIME_ROLE|$API_DB_USER") ;;
  "androiddb_v0_036_coin_native_rp10|$RUNTIME_ROLE|$API_DB_USER")
    die "DB sudah native Coin 036. Tidak dijalankan ulang agar saldo tidak dibagi 100 dua kali." ;;
  *) die "DB harus tepat pada baseline 035; metadata saat ini: $META" ;;
esac

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "100|10" ] || die "Konfigurasi harus baseline 100|10 sebelum migrasi 036; ditemukan $COIN_CONFIG."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-native-0361.XXXXXX")"
cleanup(){ [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
MIGRATION="$TMP_DIR/036_native_coin_rp10.sql"
NEW_SERVER="$TMP_DIR/server.mjs"
RPC_BODY="$TMP_DIR/rpc.json"
HEALTH_BODY="$TMP_DIR/health.json"

fetch_pinned_file(){
  local path="$1" dest="$2" expected="$3" json="$TMP_DIR/contents.json" got=0 n actual
  rm -f "$dest" "$json"
  if curl -fsSL --retry 2 \
      "https://cdn.jsdelivr.net/gh/anigamesready/Billing_stardesk_custom@$SOURCE_REF/$path" -o "$dest"; then
    got=1
  else
    rm -f "$dest"
    if curl -fsSL --retry 2 \
        "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$SOURCE_REF/$path" -o "$dest"; then
      got=1
    elif curl -fsSL --retry 2 -H 'Accept: application/vnd.github+json' \
        "https://api.github.com/repos/anigamesready/Billing_stardesk_custom/contents/$path?ref=$SOURCE_REF" -o "$json"; then
      if node --input-type=module -e '
        import fs from "node:fs";
        const x=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));
        if(x.encoding!=="base64"||!/^[0-9a-f]{40}$/.test(x.sha||""))process.exit(1);
        fs.writeFileSync(process.argv[2],Buffer.from(x.content.replace(/\s/g,""),"base64"),{mode:0o600});
      ' "$json" "$dest"; then
        got=1
      fi
    fi
  fi
  [ "$got" -eq 1 ] && [ -s "$dest" ] || die "Gagal mengambil source immutable: $path"
  n="$(wc -c < "$dest" | tr -d '[:space:]')"
  actual="$({ printf 'blob %s\0' "$n"; cat "$dest"; } | sha1sum | awk '{print $1}')"
  [ "$actual" = "$expected" ] || die "Checksum source tidak cocok: $path (actual $actual)"
}

log "Mengambil migration 036 dan API dari commit immutable $SOURCE_REF..."
fetch_pinned_file "backend/android-db/migrations/036_native_coin_rp10.sql" "$MIGRATION" "$MIGRATION_BLOB"
fetch_pinned_file "backend/android-db/server/server.mjs" "$NEW_SERVER" "$SERVER_BLOB"
node --check "$NEW_SERVER" || die "Syntax API native Coin tidak valid."
grep -q "androiddb_v0_admin_agent_set_enabled" "$NEW_SERVER" || die "API source tidak memiliki RPC Agent PC enable/disable."
grep -q "androiddb_v0_admin_agent_list" "$NEW_SERVER" || die "API source tidak memiliki RPC daftar Agent PC."

log "Memeriksa sesi aktif. Tidak boleh ada reservasi atau streaming saat denominasi diubah."
ACTIVE="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT
    (SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected'))
    ||'|'||
    (SELECT count(*) FROM androiddb_v0.agent_devices
      WHERE coalesce(stardesk_session_active,false)
         OR coalesce(stardesk_session_state,'unknown')='active')")"
[ "$ACTIVE" = "0|0" ] || die "Masih ada sesi berjalan (Coin|StarDesk = $ACTIVE). Akhiri sesi nyata dahulu; DB tidak diubah."

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
API_BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$BACKUP_DIR" "$API_BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-native-0361.$STAMP.dump"
API_BACKUP="$API_BACKUP_DIR/server.mjs.before-native-0361.$STAMP"
LOG_FILE="$API_BACKUP_DIR/native-0361.$STAMP.log"

api_log_tail(){
  log "Log service StarDesk (baris terakhir):"
  if [ -s "$PREFIX/var/log/sv/$SERVICE_NAME/current" ]; then
    tail -n 80 "$PREFIX/var/log/sv/$SERVICE_NAME/current" 2>/dev/null || true
  else
    log "File log runit belum tersedia."
  fi
}
wait_api_health(){
  local ok=0
  for attempt in $(seq 1 30); do
    if curl --fail --silent --connect-timeout 2 --max-time 5 \
        "http://127.0.0.1:$API_PORT/health" -o "$HEALTH_BODY" 2>/dev/null \
        && grep -q '"api":"online"' "$HEALTH_BODY" \
        && grep -q '"database":"online"' "$HEALTH_BODY" \
        && "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then
      ok=1
      break
    fi
    sleep 1
  done
  [ "$ok" -eq 1 ]
}

log "Membuat backup PostgreSQL sebelum mengubah satu pun nilai Coin."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database kosong/gagal."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database tidak lolos pemeriksaan."
chmod 600 "$DB_BACKUP"

log "Menyimpan API saat ini, lalu memasang API immutable yang mendukung Admin v0.4.5."
cp -p "$SERVER_DIR/server.mjs" "$API_BACKUP"
chmod 600 "$API_BACKUP"
cp "$NEW_SERVER" "$SERVER_DIR/server.mjs"
chmod 600 "$SERVER_DIR/server.mjs"
if ! node --check "$SERVER_DIR/server.mjs"; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  die "Syntax API baru gagal; file API lama dipulihkan. Backup API: $API_BACKUP"
fi
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  api_log_tail
  die "Restart API awal gagal; file API lama dipulihkan. Database masih 035. Backup DB: $DB_BACKUP"
fi
if ! wait_api_health; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  api_log_tail
  die "API belum sehat setelah retry 30 detik; database masih 035 dan belum dikonversi. Backup DB: $DB_BACKUP"
fi

# Check the new HTTP allowlist without sending any credentials.
for rpc in androiddb_v0_admin_agent_list androiddb_v0_admin_agent_set_enabled; do
  STATUS="$(curl --silent --connect-timeout 2 --max-time 8 -o "$RPC_BODY" -w '%{http_code}' \
    -X POST -H 'content-type: application/json' --data '{}' \
    "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" 2>/dev/null || true)"
  if [ "$STATUS" != "401" ] || ! grep -q 'AUTH_REQUIRED' "$RPC_BODY"; then
    cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
    "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
    api_log_tail
    die "RPC preflight $rpc tidak lolos auth-check; database masih 035. Backup DB: $DB_BACKUP"
  fi
done

log "Menghentikan sementara hanya API StarDesk. PostgreSQL dan Legacy Billing tetap hidup."
# runit's sv down has a short default wait (about 7s). A timeout still leaves
# the down request in place and the Node process may be exiting on SIGTERM.
# Do not treat that short wait timeout as a failed stop; poll runsv directly.
SV_DOWN_OUTPUT="$("$PREFIX/bin/sv" down "$SERVICE_NAME" 2>&1 || true)"
if [ -n "$SV_DOWN_OUTPUT" ]; then log "Permintaan sv down: $SV_DOWN_OUTPUT"; fi
SERVICE_DOWN_STATUS=""
SERVICE_IS_DOWN=0
for attempt in $(seq 1 60); do
  SERVICE_DOWN_STATUS="$("$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 || true)"
  if [[ "$SERVICE_DOWN_STATUS" == down:* ]]; then
    SERVICE_IS_DOWN=1
    break
  fi
  sleep 1
done
if [ "$SERVICE_IS_DOWN" -ne 1 ]; then
  log "API belum mencapai down setelah 60 detik. DB masih 035; membatalkan migrasi dan mengembalikan service ke status up."
  "$PREFIX/bin/sv" up "$SERVICE_NAME" >/dev/null 2>&1 || true
  if ! wait_api_health; then api_log_tail; fi
  die "API StarDesk tidak berhenti bersih; migrasi tidak dijalankan. Database masih schema 035 / coin_scale=100. Status terakhir: $SERVICE_DOWN_STATUS"
fi

log "API sudah benar-benar down. Menerapkan migration 036 dalam satu transaksi. Semua Coin ×100 akan dibagi 100 satu kali."
if ! { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } |
    psql_admin -d "$DB_NAME" >"$TMP_DIR/migration.log" 2>&1; then
  cat "$TMP_DIR/migration.log"
  log "Migration gagal dan transaksi PostgreSQL otomatis rollback. DB backup: $DB_BACKUP"
  "$PREFIX/bin/sv" up "$SERVICE_NAME" >/dev/null 2>&1 || true
  if ! wait_api_health; then api_log_tail; fi
  die "Migration 036 gagal; database tidak boleh dipakai dengan APK native. Jangan restore manual tanpa audit."
fi
cat "$TMP_DIR/migration.log"

psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_036_coin_native_rp10',
    source_ref=:'source_ref'
WHERE singleton
  AND runtime_role='$RUNTIME_ROLE'
  AND api_login_role='$API_DB_USER';
SQL

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  (SELECT coin_scale=1 AND coin_price_rupiah=10
   FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)
  AND (SELECT schema_version='androiddb_v0_036_coin_native_rp10'
       FROM private.stardesk_custom_install_meta WHERE singleton)
  AND NOT EXISTS(SELECT 1 FROM androiddb_v0.rental_pcs
       WHERE hourly_coin_units::numeric<>hourly_rupiah::numeric/10)
  AND NOT EXISTS(SELECT 1 FROM androiddb_v0.pc_coin_rates
       WHERE hourly_coins<>hourly_rupiah::numeric/10)
  AND NOT EXISTS(SELECT 1 FROM androiddb_v0.coin_rental_sessions WHERE coin_scale<>1)
  AND NOT EXISTS(SELECT 1 FROM androiddb_v0.coin_wallets w
       WHERE abs(w.balance-coalesce((SELECT sum(l.remaining_coins)
         FROM androiddb_v0.coin_lots l WHERE l.wallet_id=w.id),0))>0.00000001)")"
[ "$POSTCHECK" = "t" ] || die "Post-check native Coin gagal. API tetap stop; DB backup: $DB_BACKUP. Jangan buka aplikasi sebelum audit."

log "Menyalakan kembali hanya API StarDesk dan menunggu health check."
if ! "$PREFIX/bin/sv" up "$SERVICE_NAME" >/dev/null 2>&1; then
  api_log_tail
  die "API StarDesk gagal start setelah migrasi 036. Database sudah native Coin; backup: $DB_BACKUP"
fi
if ! wait_api_health; then
  api_log_tail
  die "API belum sehat setelah 30 detik. DB sudah native Coin 036; jangan pasang APK x100. Backup: $DB_BACKUP"
fi

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs akhir tidak tepat scale1|Rp10: $COIN_CONFIG"

log "BERHASIL: Native Coin migration 036 aktif (runner 036.1). DB menyimpan 500 berarti 500 Coin; Rp5.000 = 500 Coin; Rp6.000 = 600 Coin/jam; Rp8.000 = 800 Coin/jam."
log "Kurs tetap 1 Coin = Rp10. Tidak ada faktor ×100 lagi."
log "Backup DB: $DB_BACKUP"
log "Backup API sebelumnya: $API_BACKUP"
log "Legacy Billing, PostgreSQL, API 8788, relay Agent, Cloudflare Worker dan Supabase tidak disentuh."
