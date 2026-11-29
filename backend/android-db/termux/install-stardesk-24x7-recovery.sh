#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# Enable boot recovery for the isolated StarDesk stack only.
# PostgreSQL cluster is shared by existing databases; do not alter legacy services.
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
SERVICE_ROOT="$PREFIX/var/service"
BOOT_DIR="$HOME/.termux/boot"
BOOT_FILE="$BOOT_DIR/00-ani-stardesk-24x7"
BOOT_MARKER="ANI_STARDESK_24X7_BOOT_V1"
API_HEALTH="http://127.0.0.1:8789/health"
GATEWAY_HEALTH="https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/_ani_gateway/health"
DB_NAME="stardesk_custom_v0"
SERVICES=(postgres stardesk-custom-v0-api ani-games-stardesk-relay-agent)

log(){ printf '[STAR-DESK-24X7] %s\n' "$*"; }
die(){ log "STOP: $*" >&2; exit 1; }

[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/pkg" ] || die "Jalankan dari Termux Android."
[ -r /dev/tty ] || die "Jalankan dari sesi Termux interaktif."
for bin in sv pg_isready psql curl node date sleep grep chmod mkdir cp rm seq sha1sum wc awk; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -r "$PREFIX/etc/profile.d/start-services.sh" ] || die "termux-services/start-services.sh belum tersedia. Install termux-services lalu buka ulang Termux."
[ -x "$PREFIX/share/termux-services/svlogger" ] || die "svlogger termux-services tidak ditemukan."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan di $PGDATA."
[ -f "$HOME/ani-games-stardesk-custom-v0/server/.env" ] || die "File konfigurasi API StarDesk tidak ditemukan."
grep -q '^PORT=8789$' "$HOME/ani-games-stardesk-custom-v0/server/.env" || die "API StarDesk bukan port 8789."

# Fail closed: never create or replace a PostgreSQL service definition.
for service in "${SERVICES[@]}"; do
  dir="$SERVICE_ROOT/$service"
  [ -d "$dir" ] || die "Service '$service' belum terpasang di $dir. Tidak membuat service PostgreSQL palsu."
  [ -x "$dir/run" ] || die "File run service '$service' tidak executable."
done
# Stage and validate the API recovery patch before touching the running service.
# The source is pinned to this immutable commit and checked using Git blob SHA-1.
API_FILE="$HOME/ani-games-stardesk-custom-v0/server/server.mjs"
API_REF="743089aa8968e61c250ea1aff3ae349e66c3025f"
API_BLOB="6459c2ed3b76f6187be6d9e9a68873641ebaf28b"
API_TMP="$(mktemp "$API_FILE.recovery-new.XXXXXX.mjs")"
API_BACKUP_DIR="$HOME/ani-games-stardesk-custom-v0/backups/api"
mkdir -p "$API_BACKUP_DIR"
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$API_REF/backend/android-db/server/server.mjs" -o "$API_TMP"
API_BYTES="$(wc -c < "$API_TMP" | tr -d '[:space:]')"
API_ACTUAL="$({ printf 'blob %s\0' "$API_BYTES"; cat "$API_TMP"; } | sha1sum | awk '{print $1}')"
[ "$API_ACTUAL" = "$API_BLOB" ] || { rm -f "$API_TMP"; die "Checksum API recovery tidak cocok; API aktif tidak disentuh."; }
node --check "$API_TMP" || { rm -f "$API_TMP"; die "Syntax API recovery tidak valid; API aktif tidak disentuh."; }

# Replace API atomically only after a verified source is staged. Keep a timestamped
# rollback copy; PostgreSQL and all database contents stay untouched.
API_BACKUP="$API_BACKUP_DIR/server.mjs.before-24x7.$(date +%Y%m%d-%H%M%S)"
log "Menghentikan sementara hanya API StarDesk untuk memasang patch reconnect PostgreSQL."
sv down stardesk-custom-v0-api >/dev/null 2>&1 || true
API_DOWN=0
for attempt in $(seq 1 30); do
  STATUS="$(sv status stardesk-custom-v0-api 2>&1 || true)"
  case "$STATUS" in
    down:*) API_DOWN=1; break ;;
  esac
  sleep 1
done
[ "$API_DOWN" -eq 1 ] || { rm -f "$API_TMP"; die "API tidak berhenti dengan aman; file API lama tetap dipertahankan."; }
cp -p "$API_FILE" "$API_BACKUP"
mv -f "$API_TMP" "$API_FILE"
if ! sv up stardesk-custom-v0-api >/dev/null 2>&1; then
  cp -p "$API_BACKUP" "$API_FILE"
  sv up stardesk-custom-v0-api >/dev/null 2>&1 || true
  die "API patch gagal start; file lama sudah dipulihkan dari $API_BACKUP."
fi
log "Patch API reconnect dipasang; backup lama: $API_BACKUP"

mkdir -p "$BOOT_DIR"
chmod 700 "$HOME/.termux" "$BOOT_DIR"
if [ -e "$BOOT_FILE" ]; then
  grep -q "$BOOT_MARKER" "$BOOT_FILE" || die "File $BOOT_FILE sudah ada dan bukan milik StarDesk. Tidak akan ditimpa."
  cp -p "$BOOT_FILE" "$BOOT_FILE.backup.$(date +%Y%m%d-%H%M%S)"
fi

cat > "$BOOT_FILE.tmp" <<'BOOT'
#!/data/data/com.termux/files/usr/bin/sh
# ANI_STARDESK_24X7_BOOT_V1
# Boot hook only starts the already-installed runit services. Runit supervises
# postgres, StarDesk API and StarDesk Relay Agent after this script exits.
PREFIX="/data/data/com.termux/files/usr"
HOME="/data/data/com.termux/files/home"
LOG_DIR="$HOME/.termux/logs"
LOG_FILE="$LOG_DIR/ani-stardesk-24x7-boot.log"
mkdir -p "$LOG_DIR"
chmod 700 "$LOG_DIR"
exec >>"$LOG_FILE" 2>&1
echo "[$(date -Iseconds)] StarDesk boot recovery starting"

API_HEALTH="http://127.0.0.1:8789/health"
GATEWAY_HEALTH="https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/_ani_gateway/health"
if command -v termux-wake-lock >/dev/null 2>&1; then
  termux-wake-lock || echo "WARNING: termux-wake-lock gagal; cek Termux:API addon"
else
  echo "WARNING: termux-wake-lock belum tersedia; install termux-api + Termux:API addon"
fi

if [ -r "$PREFIX/etc/profile.d/start-services.sh" ]; then
  . "$PREFIX/etc/profile.d/start-services.sh"
else
  echo "ERROR: termux-services start-services.sh missing"
  exit 1
fi

# Give runsvdir time to attach, then enable/start only the required core services.
for service in postgres stardesk-custom-v0-api ani-games-stardesk-relay-agent; do
  dir="$PREFIX/var/service/$service"
  if [ ! -x "$dir/run" ]; then
    echo "ERROR: run script missing for $service"
    continue
  fi
  rm -f "$dir/down"
  attempt=0
  until "$PREFIX/bin/sv" up "$service" >/dev/null 2>&1; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 10 ] || break
    sleep 2
  done
  echo "service $service: $("$PREFIX/bin/sv" status "$service" 2>&1 || true)"
done

# Wait for the existing PostgreSQL cluster, then the API. Do not run migrations.
pg_ok=0
for attempt in $(seq 1 90); do
  if "$PREFIX/bin/pg_isready" -h "$PREFIX/tmp" -p 5432 >/dev/null 2>&1; then
    pg_ok=1
    break
  fi
  sleep 2
done
echo "postgres_ready=$pg_ok"

api_ok=0
if [ "$pg_ok" -eq 1 ]; then
  for attempt in $(seq 1 60); do
    body="$(curl -fsS --connect-timeout 2 --max-time 5 "$API_HEALTH" 2>/dev/null || true)"
    case "$body" in
      *'"api":"online"'*'"database":"online"'*) api_ok=1; break ;;
    esac
    sleep 2
  done
fi
echo "stardesk_api_ready=$api_ok"

# External health is diagnostic only; Agent reconnects itself with bounded backoff.
gateway="$(curl -sS --connect-timeout 5 --max-time 15 "$GATEWAY_HEALTH" 2>/dev/null || true)"
[ -n "$gateway" ] && echo "gateway_health=$gateway" || echo "gateway_health=unavailable_at_boot"
echo "[$(date -Iseconds)] StarDesk boot recovery finished"
BOOT
chmod 700 "$BOOT_FILE.tmp"
mv -f "$BOOT_FILE.tmp" "$BOOT_FILE"
chmod 700 "$BOOT_FILE"

# Enable only the existing PostgreSQL and StarDesk service run scripts.
# No Legacy Billing service, Cloudflare Worker or database content is changed.
for service in "${SERVICES[@]}"; do
  rm -f "$SERVICE_ROOT/$service/down"
done

log "Boot hook terpasang: $BOOT_FILE"
log "Mengaktifkan runit services: postgres, stardesk-custom-v0-api, ani-games-stardesk-relay-agent."
# Start the standard Termux service supervisor for this current boot/session.
. "$PREFIX/etc/profile.d/start-services.sh"
sleep 2
for service in "${SERVICES[@]}"; do
  sv up "$service" >/dev/null 2>&1 || true
done

log "Menunggu PostgreSQL..."
PG_OK=0
for attempt in $(seq 1 90); do
  if pg_isready -h "$PREFIX/tmp" -p 5432 >/dev/null 2>&1; then PG_OK=1; break; fi
  sleep 2
done
[ "$PG_OK" -eq 1 ] || die "PostgreSQL belum siap. Ketiga service tetap ENABLED; cek sv status postgres dan log PostgreSQL."

PG_ADMIN_USER=""
for candidate in "$(id -un)" postgres; do
  if psql -X -h "$PREFIX/tmp" -p 5432 -U "$candidate" -d postgres -Atqc 'SELECT 1' >/dev/null 2>&1; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Tidak bisa membaca PostgreSQL lokal sebagai akun Termux/postgres."
COIN_STATE="$(psql -X -h "$PREFIX/tmp" -p 5432 -U "$PG_ADMIN_USER" -d "$DB_NAME" -Atqc "
SELECT c.coin_scale||'|'||c.coin_price_rupiah||'|'||m.schema_version
FROM androiddb_v0.coin_unit_config c
JOIN private.stardesk_custom_install_meta m ON m.singleton=c.singleton
WHERE c.singleton IS TRUE
")"
[ "$COIN_STATE" = "1|10|androiddb_v0_036_coin_native_rp10" ] || die "Status DB bukan Native Coin 036 yang diharapkan: $COIN_STATE. Data tidak diubah."

log "Native Coin DB terverifikasi: $COIN_STATE"
log "Menunggu API StarDesk..."
API_OK=0
for attempt in $(seq 1 60); do
  HEALTH="$(curl -fsS --connect-timeout 2 --max-time 5 "$API_HEALTH" 2>/dev/null || true)"
  case "$HEALTH" in
    *'"api":"online"'*'"database":"online"'*) API_OK=1; break ;;
  esac
  sleep 2
done
[ "$API_OK" -eq 1 ] || die "API belum sehat. Service tetap ENABLED; periksa log API."

log "Status service inti:"
for service in "${SERVICES[@]}"; do sv status "$service" 2>&1 || true; done
log "Health API: $HEALTH"

GATEWAY="$(curl -sS --connect-timeout 5 --max-time 15 "$GATEWAY_HEALTH" 2>/dev/null || true)"
if [ -n "$GATEWAY" ]; then
  log "Health Gateway/Relay: $GATEWAY"
else
  log "Gateway belum bisa dites dari jaringan ini. Agent akan mencoba reconnect otomatis."
fi

if command -v termux-wake-lock >/dev/null 2>&1; then
  log "Wake-lock command tersedia. Boot hook akan menahannya saat reboot."
else
  log "PERLU: install paket termux-api dan aplikasi Termux:API agar CPU tidak tidur saat layar mati."
fi

log "PENTING: install dan buka aplikasi Termux:Boot SEKALI. Tanpa addon Boot, hook tidak akan berjalan setelah HP reboot."
log "Set baterai Termux dan Termux:Boot ke Unrestricted/No restrictions dan izinkan Autostart."
log "Log boot: $HOME/.termux/logs/ani-stardesk-24x7-boot.log"
log "Tidak ada migrasi Coin, pengubahan saldo, restart PostgreSQL, atau perubahan Legacy Billing/Cloudflare/Supabase."
