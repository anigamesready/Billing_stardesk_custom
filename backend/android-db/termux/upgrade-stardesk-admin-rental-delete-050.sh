#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

TAG="[STAR-DESK-ADMIN-RENTAL-DELETE-050]"
log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; return 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "\${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || { die "Khusus Termux Android."; exit 1; }
[ -r /dev/tty ] || { die "Jalankan dari terminal interaktif Termux."; exit 1; }

REPO="anigamesready/Billing_stardesk_custom"
API_SOURCE_REF="94f1d031be4109f81fb4004b958a454d02d0650e"
SLEEP_SOURCE_REF="61a39cbd50a65c3a066008274f2d4547a4d74c27"
UI_SOURCE_REF="3f4c72c8ac6691320266d1f2d843dc90eed95a86"
POWER_SOURCE_REF="e72be37db05d7e75b105185da37b5f2489cc8af3"

EXPECTED_SERVER_BLOB="9898e5dadd83409b525eb68b7f8c8c0b4814de8f"
EXPECTED_LIMITER_BLOB="3b47c0b9cb5b6b79a0906d407e6df0332d58a9a1"
EXPECTED_046_BLOB="44dae78c0f3098fef748cb7feaa89241ce032048"
EXPECTED_047_BLOB="9715bb030d37d700e35d0e4247306f25f172ab3c"
EXPECTED_048_BLOB="ee5aa190e51fa47be10197c34f3693cf76588d2c"
EXPECTED_049_BLOB="a519a0d30b61c81a0bf00ef83116846eb9f7e4bc"
EXPECTED_PREFLIGHT_BLOB="5e283d91e85aa33c886a333f6c5464ce09452a06"
EXPECTED_POSTFLIGHT_BLOB="c4eaa7592de52388d6f0c832edffaab845ba7d83"
EXPECTED_ADMIN_HTML_BLOB="f6bbd76f92b5800c375363b9578f166958204c5d"
EXPECTED_OWNER_HTML_BLOB="92035f2872a6d4f21e52bbaa589a10e7bec1ec62"
EXPECTED_PARTNER_HTML_BLOB="e11f0e9e67f5e3b8d3f5ee511dd308ebdc03e3fc"
EXPECTED_REMOTE_HTML_BLOB="31611c1675ab58cb3f4f904d297f2ae7609c81e9"

APP_DIR="$HOME/ani-games-stardesk-custom-v0"
DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
API_DIR="$APP_DIR/server"
API_FILE="$API_DIR/server.mjs"
LIMITER_FILE="$API_DIR/agent-event-rate-limit.mjs"
ENV_FILE="$API_DIR/.env"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"

OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
STAMP="$(date +%Y%m%d-%H%M%S)"
TMP_DIR=""
DB_BACKUP=""
API_BACKUP=""
LIMITER_BACKUP=""

for bin in psql pg_isready pg_dump pg_restore node curl sha1sum sha256sum sv grep date mkdir cp mv chmod mktemp rm readlink awk wc tr cmp sleep; do
  command -v "$bin" >/dev/null 2>&1 || { die "$bin belum tersedia."; exit 1; }
done

[ -f "$PGDATA/PG_VERSION" ] || { die "Cluster PostgreSQL Termux tidak ditemukan."; exit 1; }
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || { die "PostgreSQL existing belum aktif. Script tidak akan menyalakan atau me-restart PostgreSQL."; exit 1; }
[ -d "$SERVICE_DIR" ] || { die "Service $SERVICE_NAME tidak ditemukan."; exit 1; }
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || { die "API/.env StarDesk Custom tidak ditemukan."; exit 1; }
[ -s "$LIMITER_FILE" ] || { die "Dependency API agent-event-rate-limit.mjs tidak ditemukan; tidak akan menimpa API parsial."; exit 1; }
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || { die "PORT harus didefinisikan tepat satu kali pada .env."; exit 1; }
grep -qx "PORT=$API_PORT" "$ENV_FILE" || { die "API lokal bukan port khusus StarDesk Custom 8789."; exit 1; }

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || { die "Service API StarDesk Custom harus sudah berjalan."; exit 1; }

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath, expectedDb, expectedUser] = process.argv.slice(2);
const lines = readFileSync(envPath, "utf8").split(/\r?\n/);
const entries = lines.filter(line => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(line));
if (entries.length !== 1) process.exit(2);
const raw = entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/, "").trim().replace(/^(['"])(.*)\1$/, "$2");
try {
  const url = new URL(raw);
  const db = decodeURIComponent(url.pathname.replace(/^\/+/, ""));
  const user = decodeURIComponent(url.username);
  const host = url.hostname.toLowerCase();
  const portOk = !url.port || url.port === "5432";
  process.stdout.write(db === expectedDb && user === expectedUser &&
    ["127.0.0.1", "localhost", "::1"].includes(host) && portOk ? "t" : "f");
} catch { process.stdout.write("f"); }
NODE
)" || { die "DATABASE_URL lokal tidak dapat diverifikasi."; exit 1; }
[ "$DB_URL_OK" = "t" ] || { die "DATABASE_URL bukan stardesk_v0_login ke database lokal stardesk_custom_v0."; exit 1; }

BIND_OK="$(node --input-type=module - "$ENV_FILE" <<'NODE'
import { readFileSync } from "node:fs";
const lines = readFileSync(process.argv[2], "utf8").split(/\r?\n/);
const values = lines.filter(line => /^\s*(?:export\s+)?ANI_BIND\s*=/.test(line));
if (values.length > 1) process.exit(2);
const raw = values.length ? values[0].replace(/^\s*(?:export\s+)?ANI_BIND\s*=/, "").trim().replace(/^(['"])(.*)\1$/, "$2") : "127.0.0.1";
process.stdout.write(["127.0.0.1", "localhost", "::1"].includes(raw.toLowerCase()) ? "t" : "f");
NODE
)" || { die "ANI_BIND di .env tidak dapat diverifikasi."; exit 1; }
[ "$BIND_OK" = "t" ] || { die "API harus tetap bind ke loopback; updater menolak bind LAN/public."; exit 1; }

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || { die "Superuser PostgreSQL lokal tidak terdeteksi."; exit 1; }
psql_admin -d postgres -Atqc "SELECT 1" >/dev/null || { die "Koneksi administrasi PostgreSQL gagal."; exit 1; }

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || { die "Cluster PostgreSQL aktif tidak cocok."; exit 1; }

[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] || { die "Database $DB_NAME tidak ditemukan."; exit 1; }
[ "$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")" = "$DB_OWNER_ROLE" ] || { die "Owner database bukan $DB_OWNER_ROLE."; exit 1; }
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || { die "Role DB owner tidak sesuai."; exit 1; }
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || { die "Role runtime tidak sesuai."; exit 1; }
LOGIN_ROLE_STATE="$(psql_admin -d postgres -Atqc "SELECT CASE WHEN rolcanlogin AND rolinherit AND NOT rolsuper THEN 't' ELSE 'f' END FROM pg_roles WHERE rolname='$API_DB_USER'")"
[ "$LOGIN_ROLE_STATE" = "t" ] || { die "Role API login harus LOGIN, INHERIT, dan bukan superuser."; exit 1; }

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
case "$META" in
  "androiddb_v0_044_admin_daily_rental_pc_schedule|ADMIN_DAILY_RENTAL_PC_SCHEDULE_044|$RUNTIME_ROLE|$API_DB_USER"|"androiddb_v0_044_admin_daily_rental_pc_schedule|REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045|$RUNTIME_ROLE|$API_DB_USER") ;;
  *) die "Baseline wajib DB044/045 native Coin. Ditemukan: $META"; exit 1 ;;
esac
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")" = "1|10" ] || { die "Kurs wajib 1 Coin = Rp10."; exit 1; }

for relation in androiddb_v0.partner_profiles androiddb_v0.coin_session_billing_events androiddb_v0.coin_lots androiddb_v0.coin_wallets androiddb_v0.coin_rental_sessions androiddb_v0.rental_pcs androiddb_v0.agent_commands androiddb_v0.agent_devices remote_play.sessions; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$relation') IS NOT NULL")" = "t" ] || { die "Relasi wajib tidak ditemukan: $relation"; exit 1; }
done

ACTIVE_COIN_SESSIONS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')")"
ACTIVE_REMOTE_SESSIONS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM remote_play.sessions WHERE status IN ('starting','active') AND settled_at IS NULL")"
[ "$ACTIVE_COIN_SESSIONS" = "0" ] || { die "Ada $ACTIVE_COIN_SESSIONS sesi Coin requested/connected. Akhiri sesi dulu; tidak ada perubahan dilakukan."; exit 1; }
[ "$ACTIVE_REMOTE_SESSIONS" = "0" ] || { die "Ada $ACTIVE_REMOTE_SESSIONS sesi Remote Play starting/active belum settled. Tunggu selesai; tidak ada perubahan dilakukan."; exit 1; }

TMP_DIR="$(mktemp -d "$PREFIX/tmp/admin-rental-delete-050.XXXXXX")"
cleanup(){ [ -z "\${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT

download_pinned(){
  local path="$1" expected="$2" dest="$3" ref="$4" actual
  curl -4 --fail --location --silent --show-error \
    "https://raw.githubusercontent.com/$REPO/$ref/$path" -o "$dest"
  [ -s "$dest" ] || { die "Download source kosong: $path"; return 1; }
  actual="$({ printf 'blob %s\0' "$(wc -c < "$dest" | tr -d '[:space:]')"; cat "$dest"; } | sha1sum | awk '{print $1}')"
  [ "$actual" = "$expected" ] || { die "Git blob SHA tidak cocok untuk $path."; return 1; }
}

log "Mengunduh source API, migration, dan UI dari commit immutable; setiap file diverifikasi dengan Git blob SHA..."
NEW_SERVER="$TMP_DIR/server.mjs"
NEW_LIMITER="$TMP_DIR/agent-event-rate-limit.mjs"
MIGRATION_046="$TMP_DIR/046_owner_pro_pc_revenue_claims.sql"
MIGRATION_047="$TMP_DIR/047_coin_meter_total_lots_fifo_projection.sql"
MIGRATION_048="$TMP_DIR/048_agent_sleep_command.sql"
MIGRATION_049="$TMP_DIR/049_agent_hibernate_auto_power_policy.sql"
MIGRATION_050="$TMP_DIR/050_admin_rental_soft_delete.sql"
PREFLIGHT="$TMP_DIR/preflight.sql"
POSTFLIGHT="$TMP_DIR/postflight.sql"
ADMIN_HTML="$TMP_DIR/admin.html"
OWNER_HTML="$TMP_DIR/owner.html"
PARTNER_HTML="$TMP_DIR/partner.html"
REMOTE_HTML="$TMP_DIR/remote.html"

download_pinned "backend/android-db/server/server.mjs" "$EXPECTED_SERVER_BLOB" "$NEW_SERVER" "$API_SOURCE_REF" || exit 1
download_pinned "backend/android-db/server/agent-event-rate-limit.mjs" "$EXPECTED_LIMITER_BLOB" "$NEW_LIMITER" "$API_SOURCE_REF" || exit 1
download_pinned "backend/android-db/migrations/046_owner_pro_pc_revenue_claims.sql" "$EXPECTED_046_BLOB" "$MIGRATION_046" "$API_SOURCE_REF" || exit 1
download_pinned "backend/android-db/migrations/047_coin_meter_total_lots_fifo_projection.sql" "$EXPECTED_047_BLOB" "$MIGRATION_047" "$API_SOURCE_REF" || exit 1
download_pinned "backend/android-db/migrations/048_agent_sleep_command.sql" "$EXPECTED_048_BLOB" "$MIGRATION_048" "$SLEEP_SOURCE_REF" || exit 1
download_pinned "backend/android-db/migrations/049_agent_hibernate_auto_power_policy.sql" "$EXPECTED_049_BLOB" "$MIGRATION_049" "$POWER_SOURCE_REF" || exit 1
EXPECTED_050_BLOB="3e44ebcdeb90727afd6798f89a3160d89aa98647"
download_pinned "backend/android-db/migrations/050_admin_rental_soft_delete.sql" "$EXPECTED_050_BLOB" "$MIGRATION_050" "$API_SOURCE_REF" || exit 1
download_pinned "backend/android-db/deploy/owner-pro-046-047/preflight.sql" "$EXPECTED_PREFLIGHT_BLOB" "$PREFLIGHT" "$API_SOURCE_REF" || exit 1
download_pinned "backend/android-db/deploy/owner-pro-046-047/postflight.sql" "$EXPECTED_POSTFLIGHT_BLOB" "$POSTFLIGHT" "$API_SOURCE_REF" || exit 1
download_pinned "admin-androiddb-v0/app/src/main/assets/index.html" "$EXPECTED_ADMIN_HTML_BLOB" "$ADMIN_HTML" "$API_SOURCE_REF" || exit 1
download_pinned "owner-android/app/src/main/assets/index.html" "$EXPECTED_OWNER_HTML_BLOB" "$OWNER_HTML" "$UI_SOURCE_REF" || exit 1
download_pinned "reseller-android/app/src/main/assets/index.html" "$EXPECTED_PARTNER_HTML_BLOB" "$PARTNER_HTML" "$UI_SOURCE_REF" || exit 1
download_pinned "android-client/app/src/main/assets/index.html" "$EXPECTED_REMOTE_HTML_BLOB" "$REMOTE_HTML" "$UI_SOURCE_REF" || exit 1

node --check "$NEW_SERVER" || { die "server.mjs baru gagal node --check."; exit 1; }
node --check "$NEW_LIMITER" || { die "agent-event-rate-limit.mjs gagal node --check."; exit 1; }

node --input-type=module - "$NEW_SERVER" "$API_FILE" "$ADMIN_HTML" "$OWNER_HTML" "$PARTNER_HTML" "$REMOTE_HTML" "$TMP_DIR" <<'NODE'
import { readFileSync, writeFileSync } from "node:fs";
const [newPath, oldPath, adminPath, ownerPath, partnerPath, remotePath, outDir] = process.argv.slice(2);
const src = readFileSync(newPath, "utf8");
const rpcBlock = src.match(/const RPC = \{([\s\S]*?)^\};/m)?.[1];
if (!rpcBlock) throw new Error("RPC_MAP_PARSE_FAILED");
const rpcLines = rpcBlock.split(/\r?\n/);
const mapEntries = [];
const protectedRoutes = [];
for (const line of rpcLines) {
  const key = line.match(/^\s*([A-Za-z0-9_]+):\s*\{/);
  if (!key) continue;
  mapEntries.push(key[1]);
  const auth = line.match(/\bauth:\s*["']([^"']+)["']/);
  if (auth) protectedRoutes.push(key[1]);
}
const unique = values => [...new Set(values)];
if (mapEntries.length !== 163 || unique(mapEntries).length !== 163) throw new Error("RPC_MAP_COUNT_MISMATCH:" + mapEntries.length);
const requestStart = src.indexOf("async function rpcRequest(");
const requestEnd = src.indexOf("\nasync function ", requestStart + 10);
if (requestStart < 0 || requestEnd < 0) throw new Error("RPC_REQUEST_BLOCK_PARSE_FAILED");
const requestBlock = src.slice(requestStart, requestEnd);
const specialRoutes = unique([...requestBlock.matchAll(/\bif\s*\(\s*name\s*===\s*["']([A-Za-z0-9_]+)["']/g)].map(m => m[1]));
const publicRoutes = unique([...mapEntries, ...specialRoutes]).sort();
if (publicRoutes.length !== 173 || publicRoutes.includes("app.stardesk.net")) throw new Error("PUBLIC_RPC_ROUTE_COUNT_MISMATCH:" + publicRoutes.length);
const specialProtected = [
  "androiddb_v0_agent_sync_stardesk_pairing",
  "androiddb_v0_agent_stardesk_session_event",
  "androiddb_v0_remote_request_session"
];
for (const name of specialProtected) {
  if (!specialRoutes.includes(name)) throw new Error("SPECIAL_PROTECTED_ROUTE_MISSING:" + name);
  protectedRoutes.push(name);
}
const protectedUnique = unique(protectedRoutes).sort();
if (protectedUnique.length !== 163 || protectedUnique.some(n => !publicRoutes.includes(n))) throw new Error("PROTECTED_ROUTE_COUNT_MISMATCH:" + protectedUnique.length);

const signatures = new Set();
for (const match of src.matchAll(/\bapi\.([A-Za-z0-9_]+)\(([^()]*)\)/g)) {
  const name = match[1], args = match[2].trim();
  if (!args) { signatures.add("api." + name + "()"); continue; }
  if (!/^\$\d+::[A-Za-z0-9_]+(?:\[\])?(?:\s*,\s*\$\d+::[A-Za-z0-9_]+(?:\[\])?)*$/.test(args)) throw new Error("UNPARSEABLE_SQL_FUNCTION_CALL:" + name + ":" + args);
  const types = [...args.matchAll(/\$\d+::([A-Za-z0-9_]+(?:\[\])?)/g)].map(m => m[1]);
  signatures.add("api." + name + "(" + types.join(",") + ")");
}
signatures.add("api.androiddb_v0_coin_response_metadata(jsonb)");
const sqlFunctions = [...signatures].sort();
if (sqlFunctions.length !== 206 || !sqlFunctions.includes("api.remote_play_watchdog_sweep()")) throw new Error("SQL_SIGNATURE_COUNT_MISMATCH:" + sqlFunctions.length);
for (const sig of sqlFunctions) if (!/^api\.[A-Za-z0-9_]+\([A-Za-z0-9_,\[\]]*\)$/.test(sig)) throw new Error("UNSAFE_SIGNATURE:" + sig);

const oldSrc = readFileSync(oldPath, "utf8");
const oldMap = oldSrc.match(/const RPC = \{([\s\S]*?)^\};/m)?.[1];
if (!oldMap) throw new Error("INSTALLED_API_RPC_MAP_PARSE_FAILED");
const oldKeys = [...oldMap.matchAll(/^\s*([A-Za-z0-9_]+):\s*\{/gm)].map(m => m[1]);
const oldStart = oldSrc.indexOf("async function rpcRequest(");
const oldEnd = oldSrc.indexOf("\nasync function ", oldStart + 10);
if (oldStart < 0 || oldEnd < 0) throw new Error("INSTALLED_API_RPC_REQUEST_PARSE_FAILED");
const oldSpecial = [...oldSrc.slice(oldStart, oldEnd).matchAll(/\bif\s*\(\s*name\s*===\s*["']([A-Za-z0-9_]+)["']/g)].map(m => m[1]);
const oldRoutes = unique([...oldKeys, ...oldSpecial]);
const newSet = new Set(publicRoutes);
const removed = oldRoutes.filter(x => !newSet.has(x));
if (removed.length) throw new Error("EXISTING_API_ROUTES_WOULD_BE_REMOVED:" + removed.join(","));

const clientRoutes = new Set();
for (const path of [adminPath, ownerPath, partnerPath, remotePath]) {
  const html = readFileSync(path, "utf8");
  for (const m of html.matchAll(/\b(?:api|callApi|nativeRpc)\(\s*["']([A-Za-z0-9_]+)["']/g)) { if (!m[1].startsWith("__")) clientRoutes.add(m[1]); }
  for (const m of html.matchAll(/["'](androiddb_v0_[A-Za-z0-9_]+)["']/g)) {
    if (m[1] !== "androiddb_v0_admin_refresh_token") clientRoutes.add(m[1]);
  }
}
const missingClient = [...clientRoutes].filter(x => !newSet.has(x));
if (missingClient.length) throw new Error("CLIENT_RPC_NOT_IN_API_ALLOWLIST:" + missingClient.join(","));

writeFileSync(outDir + "/public-routes.txt", publicRoutes.join("\n") + "\n");
writeFileSync(outDir + "/protected-routes.txt", protectedUnique.join("\n") + "\n");
writeFileSync(outDir + "/api-function-signatures.txt", sqlFunctions.join("\n") + "\n");
writeFileSync(outDir + "/rpc-manifest-summary.txt",
  "RPC_MAP=" + mapEntries.length + "\n" +
  "PUBLIC_ROUTES=" + publicRoutes.length + "\n" +
  "PROTECTED_ROUTES=" + protectedUnique.length + "\n" +
  "SQL_FUNCTION_SIGNATURES=" + sqlFunctions.length + "\n" +
  "CLIENT_ROUTES=" + clientRoutes.size + "\n" +
  "INSTALLED_ROUTES=" + oldRoutes.length + "\n");
NODE

log "Source audit lulus: 163 map entries, 173 public routes, 163 protected routes, 206 SQL function signatures; semua route lama dan referensi Admin/Owner/Partner/Remote dipertahankan."
cat "$TMP_DIR/rpc-manifest-summary.txt"

OWNER_TABLES="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='androiddb_v0' AND c.relkind IN ('r','p') AND c.relname IN ('owner_pc_assignments','owner_fee_policies','owner_pc_revenue_ledger','owner_claim_requests','owner_audit_events')")"
[ "$OWNER_TABLES" = "0" ] || [ "$OWNER_TABLES" = "5" ] || { die "Owner Pro schema parsial ($OWNER_TABLES/5 tabel); jangan rerun otomatis."; exit 1; }

OWNER_COMPLETE=0
if [ "$OWNER_TABLES" = "5" ]; then
  OWNER_FN_COUNT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='api' AND p.proname IN ('androiddb_v0_owner_context','androiddb_v0_owner_pc_list','androiddb_v0_owner_active_sessions','androiddb_v0_owner_reports','androiddb_v0_owner_history','androiddb_v0_owner_claim_create','androiddb_v0_admin_owner_directory','androiddb_v0_admin_owner_fee_get','androiddb_v0_admin_owner_fee_set','androiddb_v0_admin_owner_assign_pc','androiddb_v0_admin_owner_unassign_pc','androiddb_v0_admin_owner_claims','androiddb_v0_admin_owner_claim_action')")"
  OWNER_TRIGGER_COUNT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_trigger WHERE tgname='androiddb_v0_owner_revenue_after_coin_billing' AND NOT tgisinternal AND tgenabled IN ('O','A')")"
  [ "$OWNER_FN_COUNT" = "13" ] && [ "$OWNER_TRIGGER_COUNT" = "1" ] || { die "Tabel Owner Pro sudah ada tetapi RPC/trigger tidak lengkap; audit manual diperlukan."; exit 1; }
  OWNER_COMPLETE=1
fi
if [ "$OWNER_TABLES" = "0" ]; then
  OWNER_FUNCTIONS_EXIST="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='api' AND p.proname IN ('androiddb_v0_owner_context','androiddb_v0_owner_pc_list','androiddb_v0_owner_active_sessions','androiddb_v0_owner_reports','androiddb_v0_owner_history','androiddb_v0_owner_claim_create','androiddb_v0_admin_owner_directory','androiddb_v0_admin_owner_fee_get','androiddb_v0_admin_owner_fee_set','androiddb_v0_admin_owner_assign_pc','androiddb_v0_admin_owner_unassign_pc','androiddb_v0_admin_owner_claims','androiddb_v0_admin_owner_claim_action')")"
  OWNER_TRIGGER_COUNT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_trigger WHERE tgname='androiddb_v0_owner_revenue_after_coin_billing' AND NOT tgisinternal")"
  [ "$OWNER_FUNCTIONS_EXIST" = "0" ] && [ "$OWNER_TRIGGER_COUNT" = "0" ] || { die "Objek Owner Pro ditemukan tanpa lima tabel; kemungkinan migrasi parsial, audit manual diperlukan."; exit 1; }
fi

PROJECTED_FN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT pg_get_functiondef('private.androiddb_v0_coin_projected_end_at(uuid)'::regprocedure)")" || { die "Fungsi projected Coin finish tidak ditemukan."; exit 1; }
if printf '%s' "$PROJECTED_FN" | grep -Fq 'v_cursor:=v_cursor+' &&
   ! printf '%s' "$PROJECTED_FN" | grep -Fq 'RETURN v_cursor+'; then
  FIFO_COMPLETE=1
else
  FIFO_COMPLETE=0
fi

OLD_COMMAND_CONSTRAINT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_constraint WHERE conrelid='androiddb_v0.agent_commands'::regclass AND conname='agent_commands_command_check' AND contype='c' AND pg_get_constraintdef(oid) ILIKE '%message%' AND pg_get_constraintdef(oid) ILIKE '%shutdown%' AND pg_get_constraintdef(oid) NOT ILIKE '%sleep%'")"
NEW_COMMAND_CONSTRAINT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_constraint WHERE conrelid='androiddb_v0.agent_commands'::regclass AND conname='androiddb_v0_agent_commands_command_check' AND contype='c' AND pg_get_constraintdef(oid) ILIKE '%sleep%'")"
AGENT_ENQUEUE_FN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT pg_get_functiondef('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure)")" || { die "RPC Agent enqueue baseline tidak ditemukan."; exit 1; }
SLEEP_FN_COMPLETE=0
SLEEP_LEGACY_COMPLETE=0
if [ "$NEW_COMMAND_CONSTRAINT" = "1" ] && [ "$OLD_COMMAND_CONSTRAINT" = "0" ] &&
   printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' &&
   printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' &&
   printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "interval '7 days'" &&
   printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "'sleep'" &&
   printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_OFFLINE' &&
   printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_NOT_FOUND'; then
  SLEEP_FN_COMPLETE=1
elif [ "$NEW_COMMAND_CONSTRAINT" = "1" ] && [ "$OLD_COMMAND_CONSTRAINT" = "0" ] &&
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' &&
     ! printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' &&
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "interval '7 days'" &&
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "'sleep'" &&
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_OFFLINE' &&
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_NOT_FOUND'; then
  # Recognized predecessor: DB048 already enabled Sleep but only had the
  # Coin-session guard. DB048 is re-run to upgrade the function body in place.
  SLEEP_LEGACY_COMPLETE=1
elif [ "$OLD_COMMAND_CONSTRAINT" = "1" ] && [ "$NEW_COMMAND_CONSTRAINT" = "0" ]; then
  if printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq "'sleep'" ||
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' ||
     printf '%s' "$AGENT_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION'; then
    die "Fungsi Agent sudah sebagian memuat Sleep tetapi constraint lama masih ada; audit manual diperlukan."
    exit 1
  fi
else
  die "DB048 berada pada kondisi campuran/tidak dikenal; tidak ada migration yang dijalankan."
  exit 1
fi

POWER_COMMAND_CONSTRAINT="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM pg_constraint WHERE conrelid='androiddb_v0.agent_commands'::regclass AND conname='androiddb_v0_agent_commands_command_check' AND contype='c' AND pg_get_constraintdef(oid) ILIKE '%hibernate%' AND pg_get_constraintdef(oid) ILIKE '%power_policy%'")"
POWER_ENQUEUE_FN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT pg_get_functiondef('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure)")" || { die "Agent enqueue RPC tidak ditemukan untuk audit DB049."; exit 1; }
POWER_HEARTBEAT_FN="$(psql_admin -d "$DB_NAME" -Atqc "SELECT pg_get_functiondef('api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure)")" || { die "Agent heartbeat RPC tidak ditemukan untuk audit DB049."; exit 1; }
POWER_COMPLETE=0
if [ "$SLEEP_FN_COMPLETE" = "1" ] && [ "$POWER_COMMAND_CONSTRAINT" = "1" ] &&
   printf '%s' "$POWER_ENQUEUE_FN" | grep -Fq "'hibernate'" &&
   printf '%s' "$POWER_ENQUEUE_FN" | grep -Fq "'power_policy'" &&
   printf '%s' "$POWER_ENQUEUE_FN" | grep -Fq 'sleep_after_minutes' &&
   printf '%s' "$POWER_ENQUEUE_FN" | grep -Fq 'hibernate_after_minutes' &&
   printf '%s' "$POWER_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' &&
   printf '%s' "$POWER_ENQUEUE_FN" | grep -Fq 'ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' &&
   printf '%s' "$POWER_HEARTBEAT_FN" | grep -Fq "'power_guard'"; then
  POWER_COMPLETE=1
elif [ "$POWER_COMMAND_CONSTRAINT" = "0" ] &&
     ! printf '%s' "$POWER_ENQUEUE_FN" | grep -Fq "'hibernate'" &&
     ! printf '%s' "$POWER_ENQUEUE_FN" | grep -Fq "'power_policy'" &&
     ! printf '%s' "$POWER_HEARTBEAT_FN" | grep -Fq "'power_guard'"; then
  POWER_COMPLETE=0
else
  die "DB049 berada pada kondisi campuran constraint/enqueue/heartbeat; tidak ada perubahan dilakukan."
  exit 1
fi

log "Status awal: Owner Pro=$([ "$OWNER_COMPLETE" = "1" ] && echo sudah-ada || echo perlu-install), DB047=$([ "$FIFO_COMPLETE" = "1" ] && echo sudah-ada || echo perlu-install), DB048=$([ "$SLEEP_FN_COMPLETE" = "1" ] && echo sudah-ada || echo perlu-install), DB049=$([ "$POWER_COMPLETE" = "1" ] && echo sudah-ada || echo perlu-install)."

grep -vE '^api\.(androiddb_v0_owner_context|androiddb_v0_owner_pc_list|androiddb_v0_owner_active_sessions|androiddb_v0_owner_reports|androiddb_v0_owner_history|androiddb_v0_owner_claim_create|androiddb_v0_admin_owner_directory|androiddb_v0_admin_owner_fee_get|androiddb_v0_admin_owner_fee_set|androiddb_v0_admin_owner_assign_pc|androiddb_v0_admin_owner_unassign_pc|androiddb_v0_admin_owner_claims|androiddb_v0_admin_owner_claim_action|androiddb_v0_admin_delete_rental)\(' "$TMP_DIR/api-function-signatures.txt" > "$TMP_DIR/non-owner-api-signatures.txt"
MISSING_BASE_FN="$(while IFS= read -r sig; do
  [ -n "$sig" ] || continue
  exists="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('$sig') IS NOT NULL")"
  [ "$exists" = "t" ] || printf '%s\n' "$sig"
done < "$TMP_DIR/non-owner-api-signatures.txt")"
[ -z "$MISSING_BASE_FN" ] || { printf '%s\n' "$MISSING_BASE_FN" >&2; die "Ada fungsi SQL API lama yang tidak ditemukan. Updater berhenti agar tidak menghasilkan RPC_NOT_ALLOWED/SQL missing."; exit 1; }

log "Preflight DB/API/role passed. RPC source lama tidak akan dihapus oleh source API baru."

DB_BACKUP_DIR="$APP_DIR/backups/database"
API_BACKUP_DIR="$APP_DIR/backups/api"
API_BACKUP="$API_BACKUP_DIR/server.mjs.before-admin-rental-delete-050.$STAMP"
LIMITER_BACKUP="$API_BACKUP_DIR/agent-event-rate-limit.mjs.before-admin-rental-delete-050.$STAMP"
[ ! -e "$API_BACKUP" ] && [ ! -e "$LIMITER_BACKUP" ] || { die "File backup API sudah ada; jalankan ulang pada waktu berbeda."; exit 1; }
mkdir -p "$DB_BACKUP_DIR" "$API_BACKUP_DIR"
DB_BACKUP="$DB_BACKUP_DIR/stardesk_custom_v0.before-admin-rental-delete-050.$STAMP.dump"
[ ! -e "$DB_BACKUP" ] || { die "Nama backup database sudah ada; ulangi pada waktu berbeda."; exit 1; }
log "Membuat full backup database custom-format..."
cp -p "$API_FILE" "$API_BACKUP"
cp -p "$LIMITER_FILE" "$LIMITER_BACKUP"
chmod 600 "$API_BACKUP" "$LIMITER_BACKUP"
[ -s "$API_BACKUP" ] && [ -s "$LIMITER_BACKUP" ] || { die "Backup API source gagal."; exit 1; }

pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -f "$DB_BACKUP" "$DB_NAME"
[ -s "$DB_BACKUP" ] || { die "Backup DB kosong."; exit 1; }
pg_restore --list "$DB_BACKUP" >/dev/null || { die "Backup DB gagal diverifikasi."; exit 1; }
sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
chmod 600 "$DB_BACKUP" "$DB_BACKUP.sha256"
log "Backup DB terverifikasi: $DB_BACKUP"
log "SHA256: $(cat "$DB_BACKUP.sha256")"

if [ "$OWNER_COMPLETE" = "0" ]; then
  log "Owner Pro DB046 belum ada; menjalankan preflight read-only..."
  psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$PREFLIGHT"
  log "Menerapkan DB046 Owner Pro..."
  psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_046"
else
  log "DB046 Owner Pro lengkap; melewati migration."
fi

if [ "$FIFO_COMPLETE" = "0" ]; then
  log "DB047 multi-lot meter belum terpasang; menerapkan migration..."
  psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_047"
else
  log "DB047 multi-lot meter sudah benar; melewati migration."
fi

if [ "$SLEEP_FN_COMPLETE" = "0" ]; then
  log "DB048 Sleep belum terpasang; menerapkan migration..."
  psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_048"
else
  log "DB048 Sleep sudah lengkap; melewati migration."
fi

if [ "$POWER_COMPLETE" = "0" ]; then
  log "DB049 Hibernate/Auto Sleep belum terpasang; menerapkan migration..."
  psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_049"
else
  log "DB049 Hibernate/Auto Sleep sudah lengkap; melewati migration."
fi

log "Menerapkan DB050 Admin rental soft-delete; sesi dan riwayat keuangan tetap dipertahankan..."
psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$MIGRATION_050"

MISSING_API_FN="$(while IFS= read -r sig; do
  [ -n "$sig" ] || continue
  exists="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('$sig') IS NOT NULL")"
  [ "$exists" = "t" ] || printf '%s\n' "$sig"
done < "$TMP_DIR/api-function-signatures.txt")"
[ -z "$MISSING_API_FN" ] || { printf '%s\n' "$MISSING_API_FN" >&2; die "Ada fungsi API yang belum tersedia setelah DB046/047/048/049/050. Hak EXECUTE tidak diubah."; exit 1; }

{
  printf '%s\n' "BEGIN;" \
    "GRANT USAGE ON SCHEMA api TO stardesk_v0_runtime;" \
    "GRANT stardesk_v0_runtime TO stardesk_v0_login;" \
    "DO \$api_grants\$" \
    "DECLARE sig text; proc regprocedure;" \
    "BEGIN";
  while IFS= read -r sig; do
    [ -n "$sig" ] || continue
    printf "  sig := '%s';\n" "$sig"
    printf "  proc := to_regprocedure(sig);\n"
    printf "  IF proc IS NULL THEN RAISE EXCEPTION 'API_FUNCTION_MISSING:%%', sig; END IF;\n"
    printf "  EXECUTE format('GRANT EXECUTE ON FUNCTION %%s TO stardesk_v0_runtime', proc);\n"
  done < "$TMP_DIR/api-function-signatures.txt"
  printf '%s\n' "END;" "\$api_grants\$;" \
    "DO \$api_grant_postflight\$" \
    "DECLARE sig text;" \
    "BEGIN";
  while IFS= read -r sig; do
    [ -n "$sig" ] || continue
    printf "  sig := '%s';\n" "$sig"
    printf "  IF NOT has_function_privilege('stardesk_v0_runtime',sig,'EXECUTE') THEN RAISE EXCEPTION 'RUNTIME_EXECUTE_MISSING:%%',sig; END IF;\n"
    printf "  IF NOT has_function_privilege('stardesk_v0_login',sig,'EXECUTE') THEN RAISE EXCEPTION 'LOGIN_EXECUTE_MISSING:%%',sig; END IF;\n"
  done < "$TMP_DIR/api-function-signatures.txt"
  printf '%s\n' "END;" "\$api_grant_postflight\$;" "COMMIT;"
} > "$TMP_DIR/api-exact-grants.sql"
psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$TMP_DIR/api-exact-grants.sql"

log "Menjalankan postflight Owner Pro/DB047 dan RPC grants..."
psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$POSTFLIGHT"

[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_owner_context(text)','EXECUTE') AND has_function_privilege('stardesk_v0_login','api.androiddb_v0_owner_context(text)','EXECUTE')")" = "t" ] || { die "Owner context RPC tidak memiliki EXECUTE untuk runtime/login."; exit 1; }
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT has_function_privilege('stardesk_v0_runtime','api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE') AND has_function_privilege('stardesk_v0_login','api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')")" = "t" ] || { die "Agent enqueue RPC tidak memiliki EXECUTE untuk runtime/login."; exit 1; }
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT NOT has_table_privilege('stardesk_v0_runtime','androiddb_v0.owner_pc_revenue_ledger','SELECT') AND NOT has_table_privilege('stardesk_v0_runtime','androiddb_v0.owner_claim_requests','SELECT') AND NOT has_table_privilege('stardesk_v0_runtime','androiddb_v0.partner_commission_ledger','SELECT') AND NOT has_table_privilege('stardesk_v0_login','androiddb_v0.owner_pc_revenue_ledger','SELECT') AND NOT has_table_privilege('stardesk_v0_login','androiddb_v0.owner_claim_requests','SELECT') AND NOT has_table_privilege('stardesk_v0_login','androiddb_v0.partner_commission_ledger','SELECT')")" = "t" ] || { die "Runtime/login memiliki direct SELECT pada ledger/claim terlindungi; hentikan dan audit."; exit 1; }
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT has_schema_privilege('stardesk_v0_runtime','api','USAGE')")" = "t" ] || { die "Runtime role kehilangan USAGE pada schema api."; exit 1; }


# Recheck both session domains immediately before replacing/restarting API.
# A session may have started while additive DB migrations were running.
ACTIVE_COIN_SESSIONS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')")"
ACTIVE_REMOTE_SESSIONS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM remote_play.sessions WHERE status IN ('starting','active') AND settled_at IS NULL")"
[ "$ACTIVE_COIN_SESSIONS" = "0" ] || { die "Rental Coin baru dimulai ketika migration berjalan; API belum di-restart. Sesi tidak disentuh."; exit 1; }
[ "$ACTIVE_REMOTE_SESSIONS" = "0" ] || { die "Remote Play baru aktif ketika migration berjalan; API belum di-restart. Sesi tidak disentuh."; exit 1; }

NEW_SERVER_STAGE="$API_DIR/server.admin-rental-delete-050.tmp.mjs"
NEW_LIMITER_STAGE="$API_DIR/agent-event-rate-limit.admin-rental-delete-050.tmp.mjs"
cp "$NEW_SERVER" "$NEW_SERVER_STAGE"
cp "$NEW_LIMITER" "$NEW_LIMITER_STAGE"
chmod 600 "$NEW_SERVER_STAGE" "$NEW_LIMITER_STAGE"
node --check "$NEW_SERVER_STAGE" || { die "API staging node --check gagal."; exit 1; }
node --check "$NEW_LIMITER_STAGE" || { die "Limiter staging node --check gagal."; exit 1; }

if ! cmp -s "$API_FILE" "$NEW_SERVER"; then
  mv -f "$NEW_SERVER_STAGE" "$API_FILE"
fi
if ! cmp -s "$LIMITER_FILE" "$NEW_LIMITER"; then
  mv -f "$NEW_LIMITER_STAGE" "$LIMITER_FILE"
fi
rm -f "$NEW_SERVER_STAGE" "$NEW_LIMITER_STAGE"
chmod 600 "$API_FILE" "$LIMITER_FILE"

restore_api(){
  cp -p "$API_BACKUP" "$API_FILE"
  cp -p "$LIMITER_BACKUP" "$LIMITER_FILE"
  chmod 600 "$API_FILE" "$LIMITER_FILE"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
}

log "Restart hanya $SERVICE_NAME pada port 8789..."
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME"; then
  restore_api
  die "Restart API 8789 gagal; API source sebelumnya dipulihkan."
  exit 1
fi

HEALTH=""
for attempt in $(seq 1 20); do
  HEALTH="$(curl -4 --silent --show-error --connect-timeout 2 --max-time 4 "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
  if printf '%s' "$HEALTH" | grep -q '"api":"online"' &&
     printf '%s' "$HEALTH" | grep -q '"database":"online"'; then break; fi
  sleep 1
done
if ! printf '%s' "$HEALTH" | grep -q '"api":"online"' ||
   ! printf '%s' "$HEALTH" | grep -q '"database":"online"'; then
  restore_api
  die "Health API/database gagal; API sebelumnya dipulihkan. DB additive dan backup dipertahankan."
  exit 1
fi

ROUTE_FAILURES=0
while IFS= read -r route; do
  [ -n "$route" ] || continue
  RESPONSE="$TMP_DIR/route-$route.json"
  CODE="$(curl -4 --silent --show-error --connect-timeout 2 --max-time 5 \
    -o "$RESPONSE" -w '%{http_code}' \
    -X POST "http://127.0.0.1:$API_PORT/rest/v1/rpc/$route" \
    -H 'Content-Type: application/json' -d '{}' || true)"
  if [ "$CODE" != "401" ] || ! grep -q 'AUTH_REQUIRED' "$RESPONSE" || grep -q 'RPC_NOT_ALLOWED' "$RESPONSE"; then
    log "Route smoke gagal: $route HTTP=$CODE response=$(head -c 220 "$RESPONSE" 2>/dev/null || true)"
    ROUTE_FAILURES=$((ROUTE_FAILURES+1))
  fi
done < "$TMP_DIR/protected-routes.txt"
if [ "$ROUTE_FAILURES" != "0" ]; then
  restore_api
  die "$ROUTE_FAILURES dari 163 protected HTTP RPC checks gagal; API file lama dipulihkan."
  exit 1
fi

"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || { restore_api; die "Service API tidak berstatus run setelah route smoke."; exit 1; }

API_SHA="$(sha256sum "$API_FILE" | awk '{print $1}')"
LIMITER_SHA="$(sha256sum "$LIMITER_FILE" | awk '{print $1}')"
log "BERHASIL: Owner Pro DB046, Coin Meter DB047, Agent Sleep DB048, Hibernate/Auto Power DB049, 206 exact SQL grants dan route audit selesai."
log "Route source: $(wc -l < "$TMP_DIR/public-routes.txt" | tr -d '[:space:]') public; protected smoke: $(wc -l < "$TMP_DIR/protected-routes.txt" | tr -d '[:space:]')/163 PASS."
log "SQL API functions: $(wc -l < "$TMP_DIR/api-function-signatures.txt" | tr -d '[:space:]')/206 present + EXECUTE runtime/login."
log "API health: api=online database=online; service=$SERVICE_NAME; port=$API_PORT."
log "DB backup: $DB_BACKUP"
log "DB backup SHA256: $(cat "$DB_BACKUP.sha256")"
log "API backup: $API_BACKUP"
log "Limiter backup: $LIMITER_BACKUP"
log "API SHA256: $API_SHA"
log "Limiter SHA256: $LIMITER_SHA"
log "PostgreSQL, legacy API 8788, Relay/Worker, pairing data, wallet/lots/ledger/session rows tidak di-restart/dihapus/di-convert."
log "Tes login Admin, Partner, Owner dan Remote secara live sebelum menandai update selesai."
