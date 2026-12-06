#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077
# Additive fix 045: forward validated client IP through the dedicated StarDesk Relay Agent.
# No DB migration, Worker deployment, secret rotation, pairing, wallet or session edits.

log(){ printf '[STAR-DESK-ADMIN-LOGIN-045] %s\n' "$*"; }
die(){ printf '[STAR-DESK-ADMIN-LOGIN-045] STOP: %s\n' "$*" >&2; exit 1; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="137ab2ccac1a227d614b547ef49fdd4979ced241"
EXPECTED_SERVER_BLOB="1b8c8ea8a5a29743f75fd58a3bf6f56c97342139"
EXPECTED_AGENT_UPDATER_BLOB="4d2d920676bf1b6fac75692f137a0c212b86627a"

APP_DIR="$HOME/ani-games-stardesk-custom-v0"
API_DIR="$APP_DIR/server"
API_FILE="$API_DIR/server.mjs"
ENV_FILE="$API_DIR/.env"
API_SERVICE="stardesk-custom-v0-api"
API_SERVICE_DIR="$PREFIX/var/service/$API_SERVICE"
API_URL="http://127.0.0.1:8789"

AGENT_SERVICE="ani-games-stardesk-relay-agent"
AGENT_SERVICE_DIR="$PREFIX/var/service/$AGENT_SERVICE"
AGENT_ENV_DIR="$HOME/.config/ani-games-stardesk-relay-agent"
AGENT_ENV="$AGENT_ENV_DIR/agent.env"
AGENT_RUN="$AGENT_SERVICE_DIR/run"
RELAY_URL="wss://ani-games-db-android-stage-ws-relay.anigamesready.workers.dev/agent/connect/stardesk"

STAMP="$(date +%Y%m%d-%H%M%S)"
API_BACKUP_DIR="$APP_DIR/backups/api"
AGENT_BACKUP_DIR="$APP_DIR/backups/relay"
API_BACKUP="$API_BACKUP_DIR/server.mjs.before-admin-login-ip-045.$STAMP"
AGENT_RUN_BACKUP="$AGENT_BACKUP_DIR/ani-games-stardesk-relay-agent.run.before-admin-login-ip-045.$STAMP"

for bin in node npm curl sha1sum sha256sum sv grep sed awk head tail wc tr date mkdir cp mv chmod mktemp rm; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia di Termux."
done
NODE_MAJOR="$(node -p 'Number(process.versions.node.split(".")[0])')"
[ "$NODE_MAJOR" -ge 20 ] || die "Node.js 20+ diperlukan untuk Relay Agent."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"

[ -d "$API_SERVICE_DIR" ] && [ -s "$API_FILE" ] && [ -s "$ENV_FILE" ] || die "API StarDesk Custom 8789 tidak ditemukan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die "PORT di .env harus didefinisikan tepat satu kali."
grep -qx "PORT=8789" "$ENV_FILE" || die "API lokal bukan port StarDesk Custom 8789."
if grep -q '^ANI_BIND=' "$ENV_FILE" && ! grep -qx 'ANI_BIND=127.0.0.1' "$ENV_FILE"; then
  die "API harus tetap bind ke 127.0.0.1; perubahan dibatalkan."
fi
"$PREFIX/bin/sv" status "$API_SERVICE" 2>&1 | grep -q '^run:' || die "Service API StarDesk Custom harus sedang berjalan."

[ -d "$AGENT_SERVICE_DIR" ] && [ -x "$AGENT_RUN" ] && [ -s "$AGENT_ENV" ] || die "Service Relay Agent StarDesk khusus tidak ditemukan."
"$PREFIX/bin/sv" status "$AGENT_SERVICE" 2>&1 | grep -q '^run:' || die "Relay Agent StarDesk harus sedang berjalan."
[ "$(grep -c '^RELAY_SHARED_SECRET=' "$AGENT_ENV" || true)" = "1" ] || die "Konfigurasi secret Relay tidak valid; secret tidak dibaca/ditampilkan."
grep -Fxq "ANI_LOCAL_API_URL=$API_URL" "$AGENT_ENV" || die "Relay Agent bukan target API port 8789."
grep -Fxq "RELAY_WS_URL=$RELAY_URL" "$AGENT_ENV" || die "Relay Agent bukan hub StarDesk khusus."
grep -Fq ". \"$AGENT_ENV\"" "$AGENT_RUN" || die "Service tidak memakai konfigurasi Agent StarDesk yang diharapkan."
CURRENT_AGENT_DIR="$(sed -n 's/^cd "\(.*\)"$/\1/p' "$AGENT_RUN" | head -n 1)"
case "$CURRENT_AGENT_DIR" in
  "$HOME"/ani-games-stardesk-relay-agent-*) ;;
  *) die "Target folder service Relay Agent tidak cocok; update dibatalkan." ;;
esac
[ -s "$CURRENT_AGENT_DIR/agent.mjs" ] && [ -d "$CURRENT_AGENT_DIR/node_modules/ws" ] || die "Instalasi Relay Agent saat ini tidak lengkap."

HEALTH="$(curl --fail --silent --show-error --connect-timeout 3 --max-time 8 "$API_URL/health")" || die "API lokal 8789 tidak merespons."
printf '%s' "$HEALTH" | node --input-type=module -e '
let s=""; for await (const x of process.stdin) s+=x;
const d=JSON.parse(s);
if(d.api!=="online"||d.database!=="online"||d.bind_host!=="127.0.0.1") {
  process.stderr.write("STAR_DESK_LOCAL_API_NOT_HEALTHY_OR_NOT_LOOPBACK\n"); process.exit(1);
}
' || die "API/database StarDesk belum sehat atau tidak lagi loopback."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/admin-login-ip-045.XXXXXX")"
cleanup(){ [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT

download_pinned(){
  local path="$1" expected="$2" destination="$3" actual
  curl -4 --fail --location --silent --show-error \
    "https://raw.githubusercontent.com/$REPO/$SOURCE_REF/$path" -o "$destination"
  [ -s "$destination" ] || die "Download source kosong: $path"
  actual="$({ printf 'blob %s\0' "$(wc -c < "$destination" | tr -d '[:space:]')"; cat "$destination"; } | sha1sum | awk '{print $1}')"
  [ "$actual" = "$expected" ] || die "Git blob SHA tidak cocok untuk $path."
}

NEW_SERVER="$TMP_DIR/server.mjs"
AGENT_UPDATER="$TMP_DIR/update-stardesk-agent.sh"
log "Mengambil API dan updater Relay dari commit immutable $SOURCE_REF..."
download_pinned "backend/android-db/server/server.mjs" "$EXPECTED_SERVER_BLOB" "$NEW_SERVER"
download_pinned "backend/android-db/relay-agent/update-stardesk-agent.sh" "$EXPECTED_AGENT_UPDATER_BLOB" "$AGENT_UPDATER"
node --check "$NEW_SERVER" || die "Source API baru gagal node --check."
bash -n "$AGENT_UPDATER" || die "Updater Relay gagal bash -n."

mkdir -p "$API_BACKUP_DIR" "$AGENT_BACKUP_DIR"
cp -p "$API_FILE" "$API_BACKUP"
cp -p "$AGENT_RUN" "$AGENT_RUN_BACKUP"
chmod 600 "$API_BACKUP" "$AGENT_RUN_BACKUP"
sha256sum "$API_BACKUP" > "$API_BACKUP.sha256"
sha256sum "$AGENT_RUN_BACKUP" > "$AGENT_RUN_BACKUP.sha256"

rollback_scoped(){
  log "Memulihkan hanya API 8789 dan service Relay Agent StarDesk ke file sebelum update..."
  if [ -s "$API_BACKUP" ]; then
    cp -p "$API_BACKUP" "$API_FILE"
    node --check "$API_FILE" || true
    "$PREFIX/bin/sv" restart "$API_SERVICE" >/dev/null 2>&1 || true
  fi
  if [ -s "$AGENT_RUN_BACKUP" ]; then
    "$PREFIX/bin/sv" down "$AGENT_SERVICE" >/dev/null 2>&1 || true
    cp -p "$AGENT_RUN_BACKUP" "$AGENT_SERVICE_DIR/run.rollback"
    mv -f "$AGENT_SERVICE_DIR/run.rollback" "$AGENT_RUN"
    rm -f "$AGENT_SERVICE_DIR/down"
    "$PREFIX/bin/sv" up "$AGENT_SERVICE" >/dev/null 2>&1 || true
  fi
}

log "Memperbarui hanya Relay Agent StarDesk; konfigurasi secret lama dipertahankan."
if ! ANI_RELAY_REF="$SOURCE_REF" bash "$AGENT_UPDATER"; then
  die "Updater Relay gagal. Ikuti pesan updater; API 8789 belum diubah."
fi
"$PREFIX/bin/sv" status "$AGENT_SERVICE" 2>&1 | grep -q '^run:' || {
  rollback_scoped
  die "Relay Agent gagal berjalan setelah update; file API dan service dipulihkan."
}

cp "$NEW_SERVER" "$TMP_DIR/server.mjs.new"
chmod 600 "$TMP_DIR/server.mjs.new"
node --check "$TMP_DIR/server.mjs.new" || {
  rollback_scoped
  die "API staging tidak valid; update di-rollback."
}
mv -f "$TMP_DIR/server.mjs.new" "$API_FILE"
node --check "$API_FILE" || {
  rollback_scoped
  die "API baru gagal node --check; update di-rollback."
}

log "Restart hanya service StarDesk Custom API port 8789..."
if ! "$PREFIX/bin/sv" restart "$API_SERVICE"; then
  rollback_scoped
  die "Restart API gagal; API dan Relay Agent dipulihkan."
fi

HEALTH=""
for attempt in $(seq 1 20); do
  HEALTH="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 4 "$API_URL/health" 2>/dev/null || true)"
  if printf '%s' "$HEALTH" | grep -q '"api":"online"' && printf '%s' "$HEALTH" | grep -q '"database":"online"'; then break; fi
  sleep 1
done
if ! printf '%s' "$HEALTH" | grep -q '"api":"online"' || ! printf '%s' "$HEALTH" | grep -q '"database":"online"' || ! printf '%s' "$HEALTH" | grep -q '"bind_host":"127.0.0.1"'; then
  rollback_scoped
  die "Health API/database gagal sesudah update; file sebelumnya sudah dipulihkan."
fi

"$PREFIX/bin/sv" status "$API_SERVICE" 2>&1 | grep -q '^run:' || {
  rollback_scoped
  die "Service API tidak stabil; update di-rollback."
}
"$PREFIX/bin/sv" status "$AGENT_SERVICE" 2>&1 | grep -q '^run:' || {
  rollback_scoped
  die "Service Relay Agent tidak stabil; update di-rollback."
}

API_HASH="$(sha256sum "$API_FILE" | awk '{print $1}')"
AGENT_LOG="$PREFIX/var/log/sv/$AGENT_SERVICE/current"
log "BERHASIL: IP klien tervalidasi diteruskan ke rate-limit login Owner; API 8789 dan DB sehat."
log "Batas login tetap aktif: 5 percobaan per akun + IP per 15 menit; tidak dilonggarkan."
log "Agent tetap memakai secret lama; Worker, pairing dan file konfigurasi tidak disentuh."
log "API SHA256: $API_HASH"
log "Backup API: $API_BACKUP"
log "Backup Relay run: $AGENT_RUN_BACKUP"
if [ -s "$AGENT_LOG" ]; then
  log "Status Relay terbaru (tanpa menampilkan konfigurasi):"
  tail -n 5 "$AGENT_LOG"
fi

# A single remote health request verifies Gateway -> Relay -> Agent -> API -> DB.
GATEWAY_URL="https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/_ani_gateway/health"
GATEWAY_BODY="$TMP_DIR/gateway-health.json"
GATEWAY_STATUS="$(curl -4 --silent --show-error --connect-timeout 5 --max-time 12 -o "$GATEWAY_BODY" -w '%{http_code}' "$GATEWAY_URL" 2>/dev/null || true)"
case "$GATEWAY_STATUS" in
  200)
    log "Gateway health: HTTP 200."
    cat "$GATEWAY_BODY"
    printf '\n'
    ;;
  429)
    log "PERINGATAN: Gateway masih membatasi health-check (HTTP 429). Source lokal berhasil dipasang; tunggu Retry-After sebelum cek ulang."
    ;;
  *)
    log "PERINGATAN: Gateway health belum terkonfirmasi (HTTP ${GATEWAY_STATUS:-000}); API lokal tetap sehat."
    ;;
esac
log "Selesai. Tidak ada migration DB, perubahan Worker/Relay secret, pairing, wallet atau rental session."
