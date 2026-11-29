#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# Install/update only the StarDesk Custom relay bridge. DB/API are read-only preflight.
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"
DB="stardesk_custom_v0"; DBPORT=5432; APIPORT=8789
API="http://127.0.0.1:$APIPORT/health"
SERVICE="ani-games-stardesk-relay-agent"
SVC="$PREFIX/var/service/$SERVICE"
CONFIG="$HOME/.config/ani-games-stardesk-relay-agent"
ENVFILE="$CONFIG/agent.env"
REF="2fc1980503363e7454430f67f409e8c9b010df5d"
CDN_BASE="https://cdn.jsdelivr.net/gh/anigamesready/Billing_stardesk_custom@$REF/backend/android-db/relay-agent"
RAW_BASE="https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/relay-agent"
API_BASE="https://api.github.com/repos/anigamesready/Billing_stardesk_custom/contents/backend/android-db/relay-agent"
HOST="ani-games-db-android-stage-ws-relay.anigamesready.workers.dev"
WORKER="https://$HOST"
WS="wss://$HOST/agent/connect/stardesk"

log(){ printf '[STAR-DESK-REMOTE] %s\n' "$*"; }
die(){ log "STOP: $*" >&2; exit 1; }
secret_ok(){ local x="$1"; [ "${#x}" -ge 32 ] && [ "${#x}" -le 512 ] && [ "$(printf %s "$x" | tr -cd 'A-Za-z0-9._~+/=-')" = "$x" ]; }

[ "$PREFIX" = /data/data/com.termux/files/usr ] || die 'Jalankan hanya dari Termux Android.'
for x in node npm curl psql pg_isready sv grep sed tr head cp chmod mkdir mv mktemp date sleep seq cmp id tail; do command -v "$x" >/dev/null 2>&1 || die "$x belum tersedia."; done
[ "$(node -p 'Number(process.versions.node.split(".")[0])')" -ge 20 ] || die 'Node.js 20+ diperlukan.'
[ -x "$PREFIX/bin/sv" ] && [ -x "$PREFIX/share/termux-services/svlogger" ] || die 'Termux services tidak lengkap.'
APP="$HOME/ani-games-stardesk-custom-v0/server"
[ -s "$APP/server.mjs" ] && [ -s "$APP/.env" ] || die 'API StarDesk khusus tidak ditemukan.'
grep -Fxq 'PORT=8789' "$APP/.env" || die 'PORT API tidak cocok.'
grep -Fxq 'ANI_BIND=127.0.0.1' "$APP/.env" || die 'API harus bind loopback.'

TMP="$(mktemp -d "$PREFIX/tmp/stardesk-remote.XXXXXX")"
TMP_SVC=""
cleanup(){ [ -z "$TMP" ] || [ ! -d "$TMP" ] || rm -rf -- "$TMP"; [ -z "$TMP_SVC" ] || [ ! -d "$TMP_SVC" ] || rm -rf -- "$TMP_SVC"; }
trap cleanup EXIT

log 'Preflight API, PostgreSQL dan metadata DB (read-only).'
curl -fsS --connect-timeout 3 --max-time 8 "$API" -o "$TMP/local-health.json" || die 'API 8789 tidak merespons.'
node --input-type=module -e 'import fs from "node:fs"; const d=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); if(d.api!=="online"||d.database!=="online"||d.bind_host!=="127.0.0.1") process.exit(1)' "$TMP/local-health.json" || die 'Health API tidak valid.'
pg_isready -h "$PREFIX/tmp" -p "$DBPORT" >/dev/null 2>&1 || die 'PostgreSQL tidak menerima koneksi.'
DBUSER=""
for u in "$(id -un)" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DBPORT" -U "$u" -d postgres -Atqc 'SELECT rolsuper FROM pg_roles WHERE rolname=current_user' 2>/dev/null | grep -qx t; then DBUSER="$u"; break; fi
done
[ -n "$DBUSER" ] || die 'Superuser DB lokal tidak ditemukan.'
META="$(psql -X -h "$PREFIX/tmp" -p "$DBPORT" -U "$DBUSER" -d "$DB" -Atqc 'SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton')"
COIN="$(psql -X -h "$PREFIX/tmp" -p "$DBPORT" -U "$DBUSER" -d "$DB" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$META" = androiddb_v0_034_anicoin_rp10 ] || die "Metadata bukan DB 034 ($META)."
[ "$COIN" = '100|10' ] || die "Kurs bukan Coin scale 100 / Rp10 ($COIN)."
log 'DB 034 dan Rp10/Coin terverifikasi; tidak ada SQL perubahan dijalankan.'

# Health probes pin known Cloudflare edge IPv4s while preserving hostname/SNI validation.
probe(){ local ip; for ip in 104.18.13.15 104.18.12.15; do
  CODE="$(curl -sS --connect-timeout 4 --max-time 10 --resolve "$HOST:443:$ip" -o "$TMP/relay-health.json" -w '%{http_code}' "$WORKER/_relay/stardesk/health" 2>/dev/null || true)"
  if [[ "$CODE" =~ ^(200|503)$ ]] && node --input-type=module -e 'import fs from "node:fs"; const d=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); if(typeof d.relay!=="string"||typeof d.agent_connected!=="boolean") process.exit(1)' "$TMP/relay-health.json" 2>/dev/null; then return 0; fi
done; return 1; }
proxy_health(){ local ip code; for ip in 104.18.13.15 104.18.12.15; do
  code="$(curl -sS --connect-timeout 4 --max-time 12 --resolve "$HOST:443:$ip" -o "$TMP/public-health.json" -w '%{http_code}' "$WORKER/stardesk/health" 2>/dev/null || true)"
  if [ "$code" = 200 ] && node --input-type=module -e 'import fs from "node:fs"; const d=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); if(d.app!=="Ani Games Ready Local Server"||d.api!=="online"||d.database!=="online"||d.bind_host!=="127.0.0.1") process.exit(1)' "$TMP/public-health.json" 2>/dev/null; then return 0; fi
done; return 1; }
log 'Memeriksa hub Cloudflare StarDesk.'
probe || die 'Endpoint health Worker tidak terjangkau / format salah. Belum mengubah service atau secret.'
READY="$(node --input-type=module -e 'import fs from "node:fs"; const d=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); process.stdout.write(d.relay==="online"&&d.agent_connected&&d.api==="online"&&d.database==="online"?"yes":"no")' "$TMP/relay-health.json")"
if [ "$READY" = yes ]; then
  proxy_health || die "Hub dan Agent tersambung, tetapi /stardesk/health gagal: $(cat "$TMP/public-health.json" 2>/dev/null || true)"
  log 'BERHASIL: jalur remote customer telah aktif; Agent tidak direstart.'
  log 'API local bind loopback memang menunjukkan remote_access_enabled=false; Worker relay health membuktikan jalur publik.'
  exit 0
fi
[ "$CODE" = 503 ] || die "Worker tidak sehat: $(cat "$TMP/relay-health.json")."
REASON="$(node --input-type=module -e 'import fs from "node:fs"; const d=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); process.stdout.write(String(d.reason||"unknown"))' "$TMP/relay-health.json")"
case "$REASON" in AGENT_SOCKET_ABSENT|AGENT_PROBE_TRANSPORT_FAILED|AGENT_RESPONSE_TIMEOUT|AGENT_UNAVAILABLE|AGENT_OFFLINE|AGENT_TIMEOUT|LOCAL_API_HEALTH_NOT_READY|LOCAL_API_HEALTH_INVALID_RESPONSE) ;; *) die "Alasan Worker tidak aman untuk auto-repair: $REASON.";; esac

# Validate the identity of an existing dedicated service before preparing replacement files.
HAD=0
if [ -e "$SVC" ]; then
  HAD=1
  [ -d "$SVC" ] && [ -x "$SVC/run" ] || die 'Path service sudah ada tetapi tidak valid.'
  grep -Fq "$HOME/ani-games-stardesk-relay-agent-" "$SVC/run" && grep -Fq "$ENVFILE" "$SVC/run" || die 'Path service bukan service StarDesk yang dikenal.'
fi

# Reuse the existing Cloudflare secret. Never generate, display or rotate it.
SECRET=""
if [ -f "$ENVFILE" ]; then
  [ "$(grep -c '^RELAY_SHARED_SECRET=' "$ENVFILE" || true)" = 1 ] || die 'Config agent.env lama rusak.'
  SECRET="$(sed -n 's/^RELAY_SHARED_SECRET=//p' "$ENVFILE" | head -n 1)"
else
  for f in "$HOME/ani-games-db-android-stage/relay-worker-shared-secret.txt" "$HOME/.config/ani-games-relay-agent/agent.env" "$HOME/.config/ani-games-relay-agent/.env" "$HOME/ani-games-db-android-stage/relay-agent/agent.env" "$HOME/ani-games-db-android-stage/relay-agent/.env"; do
    [ -f "$f" ] || continue
    case "$f" in *relay-worker-shared-secret.txt) SECRET="$(tr -d '\r\n' < "$f")";; *) SECRET="$(sed -n 's/^RELAY_SHARED_SECRET=//p' "$f" | head -n 1)";; esac
    [ -n "$SECRET" ] && break
  done
fi
secret_ok "$SECRET" || die 'Secret lama Worker tidak ditemukan / tidak valid. Tidak membuat secret atau mengubah Cloudflare.'
if [ -f "$ENVFILE" ]; then
  grep -Fxq "ANI_LOCAL_API_URL=http://127.0.0.1:$APIPORT" "$ENVFILE" && grep -Fxq "RELAY_WS_URL=$WS" "$ENVFILE" || die 'Config agent.env tidak menunjuk endpoint khusus StarDesk.'
  chmod 600 "$ENVFILE"
fi

log "Mengunduh Relay Agent dari commit immutable $REF; tes source dijalankan sebelum pemasangan."
for f in agent.mjs protocol.mjs reconnect.mjs package.json protocol.test.mjs; do
  DOWNLOADED=0
  for base in "$CDN_BASE" "$RAW_BASE"; do
    if curl -fsSL --retry 1 --connect-timeout 8 --max-time 90 "$base/$f" -o "$TMP/$f"; then
      DOWNLOADED=1
      break
    fi
  done
  if [ "$DOWNLOADED" != "1" ] && curl -fsSL --retry 1 --connect-timeout 8 --max-time 90 \
    -H 'Accept: application/vnd.github+json' "$API_BASE/$f?ref=$REF" -o "$TMP/$f.github.json"; then
    if node --input-type=module -e '
import fs from "node:fs";
try {
  const item=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));
  if(item.encoding!=="base64"||typeof item.content!=="string"||!/^[0-9a-f]{40}$/.test(item.sha||"")) process.exit(1);
  const bytes=Buffer.from(item.content.replace(/\\s/g,""),"base64");
  if(!bytes.length) process.exit(1);
  fs.writeFileSync(process.argv[2],bytes,{mode:0o600});
} catch { process.exit(1); }
' "$TMP/$f.github.json" "$TMP/$f"; then
      DOWNLOADED=1
    fi
  fi
  [ "$DOWNLOADED" = "1" ] || die "Download source $f gagal dari jsDelivr, Raw GitHub, dan GitHub API."
  [ -s "$TMP/$f" ] || die "Source kosong: $f."
done
cd "$TMP"
npm install --omit=dev --no-audit --no-fund
npm run check
npm test
AGENT="$HOME/ani-games-stardesk-relay-agent-$REF"
if [ -e "$AGENT" ]; then
  [ -d "$AGENT" ] || die 'Folder agent versi target bukan direktori.'
  for f in agent.mjs protocol.mjs reconnect.mjs package.json protocol.test.mjs; do cmp -s "$TMP/$f" "$AGENT/$f" || die "Isi source target berbeda ($f); tidak ditimpa."; done
  [ -s "$AGENT/node_modules/ws/package.json" ] || die 'Dependency versi agent tidak lengkap.'
else
  mkdir -m 700 "$AGENT"
  cp agent.mjs protocol.mjs reconnect.mjs package.json protocol.test.mjs "$AGENT/"
  cp -R node_modules "$AGENT/"
  chmod -R go-rwx "$AGENT"
fi
if [ ! -f "$ENVFILE" ]; then
  mkdir -p "$CONFIG"; chmod 700 "$CONFIG"
  printf 'RELAY_SHARED_SECRET=%s\nANI_LOCAL_API_URL=http://127.0.0.1:%s\nRELAY_WS_URL=%s\n' "$SECRET" "$APIPORT" "$WS" > "$ENVFILE.tmp"
  chmod 600 "$ENVFILE.tmp"; mv "$ENVFILE.tmp" "$ENVFILE"
fi
unset SECRET
mkdir -p "$PREFIX/var/service"
BACKUP="$CONFIG/run.backup.$(date +%Y%m%d-%H%M%S)"
if [ "$HAD" = 1 ]; then
  cp -p "$SVC/run" "$BACKUP"
  log "Menghentikan sementara hanya $SERVICE untuk update; backup run script tersimpan."
  if ! "$PREFIX/bin/sv" down "$SERVICE" >/dev/null 2>&1; then "$PREFIX/bin/sv" up "$SERVICE" >/dev/null 2>&1 || true; die 'Gagal menghentikan service; service lama diminta aktif kembali.'; fi
  DOWN=0
  for n in $(seq 1 15); do "$PREFIX/bin/sv" status "$SERVICE" 2>&1 | grep -q '^down:' && { DOWN=1; break; }; sleep 1; done
  if [ "$DOWN" != 1 ]; then "$PREFIX/bin/sv" up "$SERVICE" >/dev/null 2>&1 || true; die 'Service lama tidak turun; diminta aktif kembali, run script belum diganti.'; fi
else
  TMP_SVC="$(mktemp -d "$PREFIX/var/service/.stardesk-relay.XXXXXX")"
  mkdir -p "$TMP_SVC/log"
  printf '#!%s/bin/sh\nexec "%s/share/termux-services/svlogger"\n' "$PREFIX" "$PREFIX" > "$TMP_SVC/log/run"
  chmod 700 "$TMP_SVC/log/run"
fi
printf '#!%s/bin/sh\nset -eu\ncd "%s"\nset -a\n. "%s"\nset +a\nexec "%s/bin/node" "%s/agent.mjs"\n' "$PREFIX" "$AGENT" "$ENVFILE" "$PREFIX" "$AGENT" > "$TMP/run.new"
chmod 700 "$TMP/run.new"
if [ "$HAD" = 1 ]; then mv -f "$TMP/run.new" "$SVC/run"; else mv "$TMP/run.new" "$TMP_SVC/run"; touch "$TMP_SVC/down"; mv "$TMP_SVC" "$SVC"; TMP_SVC=""; fi
log "Menjalankan hanya service $SERVICE."
rm -f "$SVC/down"
rollback_old(){
  if [ "$HAD" = 1 ] && [ -s "$BACKUP" ]; then
    log 'Mengembalikan run script Agent sebelumnya.'
    "$PREFIX/bin/sv" down "$SERVICE" >/dev/null 2>&1 || true
    cp -p "$BACKUP" "$SVC/run.rollback"
    mv -f "$SVC/run.rollback" "$SVC/run"
    rm -f "$SVC/down"
    "$PREFIX/bin/sv" up "$SERVICE" >/dev/null 2>&1 || true
  fi
}
if ! "$PREFIX/bin/sv" up "$SERVICE" >/dev/null 2>&1; then rollback_old; die 'Service gagal start; rollback lama dicoba bila ada.'; fi

log 'Menunggu Agent tersambung dan DB/API terjangkau lewat Cloudflare (maksimal sekitar 60 detik).'
OK=0
for n in $(seq 1 30); do
  if probe; then
    READY="$(node --input-type=module -e 'import fs from "node:fs"; const d=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); process.stdout.write(d.relay==="online"&&d.agent_connected&&d.api==="online"&&d.database==="online"?"yes":"no")' "$TMP/relay-health.json")"
    [ "$READY" = yes ] && { OK=1; break; }
  fi
  [ "$((n%5))" = 0 ] && log "Menunggu koneksi ($n/30). Status: $(cat "$TMP/relay-health.json" 2>/dev/null || printf 'belum tersedia')"
  sleep 2
done
if [ "$OK" != 1 ]; then
  "$PREFIX/bin/sv" status "$SERVICE" || true
  LOGFILE="$PREFIX/var/log/sv/$SERVICE/current"; [ ! -f "$LOGFILE" ] || tail -n 20 "$LOGFILE"
  rollback_old
  die 'REMOTE_CHAIN_NOT_VERIFIED. Rollback dicoba untuk Agent lama bila sebelumnya sudah ada; DB/API tidak diubah.'
fi
proxy_health || die "Agent tersambung, tetapi /stardesk/health belum lulus: $(cat "$TMP/public-health.json" 2>/dev/null || true)"
"$PREFIX/bin/sv" status "$SERVICE" || true
log 'BERHASIL: Worker -> hub redmi-stardesk-custom -> Relay Agent -> API loopback 8789 -> PostgreSQL sudah lulus health end-to-end.'
log 'DB 034 dan kurs Rp10/Coin tetap; tidak ada migration, konversi Coin, restart PostgreSQL, atau perubahan sistem billing lama.'
log "Log Agent: $PREFIX/var/log/sv/$SERVICE/current"
