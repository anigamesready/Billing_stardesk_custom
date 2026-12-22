#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB058 + API allowlist updater. Audit-only by default.
TAG="[STAR-DESK-AGENT-IDLE-POWER-058]"
REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="fix/agent-startsession-power-0316-20261222"
EXPECTED_SQL_BLOB="3e70e2a8e93e0492a18d1605588f4cf345a6043b"
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
API_FILE="$APP_DIR/server/server.mjs"
ENV_FILE="$APP_DIR/server/.env"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/agent-idle-power-058"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0-before-agent-idle-power-058-$STAMP.dump"
API_BACKUP="$BACKUP_DIR/server.mjs-before-agent-idle-power-058-$STAMP"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/agent-idle-power-058.XXXXXX")"
RUN_MODE="--audit"
[ "$#" -eq 0 ] || RUN_MODE="$1"

log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
cleanup(){ [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT INT TERM
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
git_blob_sha(){
  local file="$1" size
  size="$(wc -c < "$file" | tr -d '[:space:]')"
  { printf 'blob %s\0' "$size"; cat "$file"; } | sha1sum | awk '{print $1}'
}
service_running(){ "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; }
api_health_route_ready(){
  node - "$API_FILE" <<'NODE'
const fs=require("node:fs");
const source=fs.readFileSync(process.argv[2],"utf8");
const route=/if \(path === "\/health" && req\.method === "GET"\) \{\s*await query\("SELECT 1"\);/;
process.exit(route.test(source)?0:1);
NODE
}
api_api_health_ok(){ curl -4 -fsS --max-time 3 "http://127.0.0.1:8789/health" >/dev/null 2>&1; }

[ -n "$PREFIX" ] && [ -x "$PREFIX/bin/sv" ] || die "Khusus Termux Android."
for bin in psql pg_dump pg_restore pg_isready curl sha1sum sha256sum node awk wc tr grep mkdir date mktemp rm cp sv seq; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum aktif; script tidak menyalakan/restart PostgreSQL."
[ -d "$SERVICE_DIR" ] && [ -s "$API_FILE" ] && [ -s "$ENV_FILE" ] || die "Service/API/.env StarDesk Custom tidak ditemukan."
service_running || die "API StarDesk Custom harus sudah berjalan."
api_health_route_ready || die "server.mjs lokal tidak menyediakan GET /health DB-backed; tidak ada perubahan."
api_api_health_ok || die "API health endpoint /health port 8789 tidak sehat; tidak ada perubahan."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak terdeteksi."
psql_admin -d postgres -Atqc "SELECT 1" >/dev/null || die "Koneksi administrasi PostgreSQL gagal."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] || die "Database tidak ditemukan."
[ "$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")" = "$DB_OWNER_ROLE" ] || die "Owner database tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role DB owner tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role runtime tidak sesuai."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$API_DB_USER' AND rolcanlogin AND rolinherit AND NOT rolsuper")" = "1" ] || die "Role API login tidak sesuai."

EXPECTED_META="androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER"
META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
[ "$META" = "$EXPECTED_META" ] || die "Baseline DB056/057 mismatch: $META"
for relation in androiddb_v0.agent_devices androiddb_v0.agent_commands androiddb_v0.coin_rental_sessions androiddb_v0.agent_stop_commands androiddb_v0.rental_pcs remote_play.sessions; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$relation') IS NOT NULL")" = "t" ] || die "Relasi wajib tidak ditemukan: $relation"
done
for signature in \
  "api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)" \
  "api.androiddb_v0_agent_heartbeat(text,text,text,text,text)" \
  "api.androiddb_v0_agent_session_context(text)" \
  "api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)"; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('$signature') IS NOT NULL")" = "t" ] || die "Function wajib tidak ditemukan: $signature"
done
DB057_MARKER="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT position('active_coin_session_id=s.id' IN f)>0 AND position('stardesk_session_state=''idle''' IN f)>0 FROM (SELECT pg_get_functiondef('api.androiddb_v0_agent_session_context(text)'::regprocedure) AS f) x")"
[ "$DB057_MARKER" = "t" ] || die "Session context bukan implementasi DB057."

POWER_STATE="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  (to_regclass('androiddb_v0.agent_power_policies') IS NOT NULL)::text
  ||'|'||
  (to_regprocedure('api.androiddb_v0_agent_power_context(text)') IS NOT NULL)::text
  ||'|'||
  (position('agent_power_policies' IN pg_get_functiondef('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure))>0)::text
  ||'|'||
  (position('power_policy' IN pg_get_functiondef('api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure))>0)::text
")"
API_STATE="$(node - "$API_FILE" <<'NODE'
const fs=require("node:fs");
const source=fs.readFileSync(process.argv[2],"utf8");
const rpc='androiddb_v0_agent_power_context: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_power_context($1::text) AS result", args: [] },';
const limiter='"androiddb_v0_agent_power_context"';
process.stdout.write(String(source.split(rpc).length-1)+"|"+String(source.split(limiter).length-1));
NODE
)"
ACTIVE_COIN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')")"
ACTIVE_REMOTE="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM remote_play.sessions WHERE status IN ('starting','active') AND settled_at IS NULL")"

log "Baseline: $META"
log "DB058 state (policy table|power context RPC|Admin policy persistence|heartbeat policy return): $POWER_STATE"
log "API state (RPC route|rate limiter entry): $API_STATE"
log "Sesi Coin requested/connected: $ACTIVE_COIN"
log "Remote Play starting/active unsettled: $ACTIVE_REMOTE"
log "API health endpoint /health port 8789: OK"

case "$POWER_STATE" in "true|true|true|true") DB058_INSTALLED=true ;; *) DB058_INSTALLED=false ;; esac
case "$API_STATE" in "1|1") API_ROUTE_READY=true ;; "0|0") API_ROUTE_READY=false ;; *) die "RPC route/rate limiter parsial atau duplikat; periksa server.mjs manual." ;; esac
if [ "$DB058_INSTALLED" = true ] && [ "$API_ROUTE_READY" = true ]; then
  log "DB058 + API power-context sudah terpasang. Tidak ada perubahan."
  exit 0
fi
if [ "$RUN_MODE" = "--audit" ]; then
  log "AUDIT-ONLY selesai. DB/API tidak diubah."
  [ "$DB058_INSTALLED" = true ] || log "Perlu menerapkan migration DB058."
  [ "$API_ROUTE_READY" = true ] || log "Perlu menambahkan RPC allowlist dan rate limiter API."
  exit 0
fi
[ "$RUN_MODE" = "--apply" ] || die "Argumen hanya --audit atau --apply."
[ "$ACTIVE_COIN" = "0" ] || die "Masih ada sesi Coin requested/connected; jangan restart API."
[ "$ACTIVE_REMOTE" = "0" ] || die "Masih ada sesi Remote Play belum settled; jangan restart API."

SQL_FILE="$TMP_DIR/058_agent_idle_power_policy.sql"
SQL_JSON="$TMP_DIR/058-agent-idle-power.json"
curl -4 --fail --location --silent --show-error \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/repos/$REPO/contents/backend/android-db/migrations/058_agent_idle_power_policy.sql?ref=$SOURCE_REF" \
  -o "$SQL_JSON"
node - "$SQL_JSON" "$SQL_FILE" <<'NODE' || die "GitHub tidak mengembalikan migration SQL base64."
const fs=require("node:fs");
const [inputPath,outputPath]=process.argv.slice(2);
const payload=JSON.parse(fs.readFileSync(inputPath,"utf8"));
if(payload.encoding!=="base64" || typeof payload.content!=="string" || !payload.content.trim()) process.exit(2);
fs.writeFileSync(outputPath,Buffer.from(payload.content.replace(/\s/g,""),"base64"));
NODE
[ -s "$SQL_FILE" ] || die "Migration DB058 kosong."
[ "$(git_blob_sha "$SQL_FILE")" = "$EXPECTED_SQL_BLOB" ] || die "Git blob SHA migration DB058 tidak cocok."

# Validate both source insertion points before asking for confirmation.
node - "$API_FILE" <<'NODE' || die "API server.mjs tidak memiliki anchor RPC/rate-limit yang tepat."
const fs=require("node:fs");
const source=fs.readFileSync(process.argv[2],"utf8");
const anchors=[
  '  androiddb_v0_agent_session_context: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_session_context($1::text) AS result", args: [] },',
  '      "androiddb_v0_agent_session_context",'
];
for(const anchor of anchors) if(source.split(anchor).length-1!==1) process.exit(2);
NODE

printf '%s\n' "DB058 menambah tabel policy power, memperbarui fungsi enqueue/heartbeat, dan menambah RPC final power-context."
printf '%s\n' "API server.mjs hanya ditambahi satu allowlist RPC dan satu entri rate limiter."
printf '%s\n' "Diperlukan backup DB + server.mjs, lalu restart API port 8789 satu kali."
printf '%s\n' "Ketik APPLY-AGENT-IDLE-POWER-058 untuk melanjutkan:"
IFS= read -r confirmation </dev/tty
[ "$confirmation" = "APPLY-AGENT-IDLE-POWER-058" ] || die "Konfirmasi tidak cocok. DB/API tidak diubah."

mkdir -p "$BACKUP_DIR"
log "Membuat backup PostgreSQL..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" \
  --format=custom --no-owner --no-privileges -d "$DB_NAME" -f "$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak valid."
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
cp -p "$API_FILE" "$API_BACKUP"
sha256sum "$API_BACKUP" > "$API_BACKUP.sha256"
log "Backup DB: $DB_BACKUP"
log "Backup API: $API_BACKUP"

if [ "$DB058_INSTALLED" != true ]; then
  log "Menerapkan DB058 di bawah role owner..."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$SQL_FILE"; } |
    psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1
else
  log "DB058 sudah terpasang; lewati SQL."
fi

if [ "$API_ROUTE_READY" != true ]; then
  log "Menambahkan RPC power-context dan rate limiter ke server.mjs..."
  node - "$API_FILE" <<'NODE' || die "Patch API gagal; server.mjs tidak ditimpa."
const fs=require("node:fs");
const path=process.argv[2];
let source=fs.readFileSync(path,"utf8");
const rpcAnchor='  androiddb_v0_agent_session_context: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_session_context($1::text) AS result", args: [] },';
const rpcEntry='  androiddb_v0_agent_power_context: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_power_context($1::text) AS result", args: [] },';
const rateAnchor='      "androiddb_v0_agent_session_context",';
const rateEntry='      "androiddb_v0_agent_power_context",';
const count=(value,needle)=>value.split(needle).length-1;
if(count(source,rpcEntry)>1 || count(source,rateEntry)>1) process.exit(2);
if(count(source,rpcEntry)===0) {
  if(count(source,rpcAnchor)!==1) process.exit(3);
  source=source.replace(rpcAnchor,rpcAnchor+"\n"+rpcEntry);
}
if(count(source,rateEntry)===0) {
  if(count(source,rateAnchor)!==1) process.exit(4);
  source=source.replace(rateAnchor,rateAnchor+"\n"+rateEntry);
}
const temporary=path+".058.tmp";
fs.writeFileSync(temporary,source,{mode:fs.statSync(path).mode});
fs.renameSync(temporary,path);
NODE
fi

node --check "$API_FILE" || {
  cp -p "$API_BACKUP" "$API_FILE"
  die "Node syntax gagal; server.mjs dipulihkan dari backup. DB058 tetap additive."
}
POST_META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
[ "$POST_META" = "$EXPECTED_META" ] || die "Metadata DB berubah. Backup: $DB_BACKUP"
POST_STATE="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  (to_regclass('androiddb_v0.agent_power_policies') IS NOT NULL)::text
  ||'|'||
  (to_regprocedure('api.androiddb_v0_agent_power_context(text)') IS NOT NULL)::text
  ||'|'||
  (position('agent_power_policies' IN pg_get_functiondef('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure))>0)::text
  ||'|'||
  (position('power_policy' IN pg_get_functiondef('api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure))>0)::text
")"
[ "$POST_STATE" = "true|true|true|true" ] || die "DB058 postflight gagal: $POST_STATE. Backup: $DB_BACKUP"
GRANTS_OK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
  AND has_function_privilege('$API_DB_USER','api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
  AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')
  AND has_function_privilege('$API_DB_USER','api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')
  AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_agent_power_context(text)','EXECUTE')
  AND has_function_privilege('$API_DB_USER','api.androiddb_v0_agent_power_context(text)','EXECUTE')
")"
[ "$GRANTS_OK" = "t" ] || die "Grant RPC Agent belum lengkap. Backup: $DB_BACKUP"

log "Restart API StarDesk Custom port 8789; PostgreSQL tidak di-restart..."
"$PREFIX/bin/sv" restart "$SERVICE_NAME"
API_READY=false
for attempt in $(seq 1 20); do
  if service_running && api_health_ok; then API_READY=true; break; fi
  sleep 1
done
if [ "$API_READY" != true ]; then
  log "API /health gagal setelah restart; memulihkan server.mjs backup."
  cp -p "$API_BACKUP" "$API_FILE"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME"
  for attempt in $(seq 1 20); do
    if service_running && api_health_ok; then break; fi
    sleep 1
  done
  die "API dipulihkan dari backup. DB058 additive tetap terpasang; jangan pasang Agent 0.3.16 sampai API route diperiksa."
fi

API_AFTER="$(node - "$API_FILE" <<'NODE'
const fs=require("node:fs");
const source=fs.readFileSync(process.argv[2],"utf8");
const rpc='androiddb_v0_agent_power_context: { auth: "agent", sql: "SELECT api.androiddb_v0_agent_power_context($1::text) AS result", args: [] },';
const limiter='"androiddb_v0_agent_power_context"';
process.stdout.write(String(source.split(rpc).length-1)+"|"+String(source.split(limiter).length-1));
NODE
)"
[ "$API_AFTER" = "1|1" ] || die "API RPC/rate-limit postflight gagal. Backup: $API_BACKUP"
[ "$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")" = "$EXPECTED_META" ] || die "Metadata DB tidak lagi cocok."
log "BERHASIL: DB058 + API power-context terpasang; API /health port 8789 OK."
log "Metadata DB056/057 dipertahankan: $META"
log "Rental, Coin lot/wallet/ledger, tarif dan pairing tidak diubah."
log "PostgreSQL tidak di-restart. Backup DB: $DB_BACKUP"
log "Backup server.mjs: $API_BACKUP"
