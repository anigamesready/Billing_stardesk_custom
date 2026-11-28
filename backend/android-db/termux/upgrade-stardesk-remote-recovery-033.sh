#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom isolated database/API only; legacy Ani Games Ready services are never touched.
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
SERVER_DIR="$APP_DIR/server"
ENV_FILE="$SERVER_DIR/.env"
DB_NAME="stardesk_custom_v0"
DB_PORT=5432
API_PORT=8789
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
PGDATA="$PREFIX/var/lib/postgresql"
SOURCE_REF="${ANI_STARDESK_SOURCE_REF:-}"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""

log(){ printf '[STAR-DESK-REMOTE-033] %s\n' "$*"; }
die(){ printf '[STAR-DESK-REMOTE-033] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore node curl tar readlink date sv grep chmod find cp mv mkdir mktemp sleep seq; do
 command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "ANI_STARDESK_SOURCE_REF wajib berisi commit SHA 40 karakter."
[ -s "$SERVER_DIR/server.mjs" ] && [ -s "$ENV_FILE" ] || die "API StarDesk Custom tidak ditemukan."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom tidak ditemukan."
grep -q '^PORT=8789$' "$ENV_FILE" || die "API bukan port 8789."
export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom harus berjalan."

# Older Termux installs may have the data cluster in $HOME/.postgres.
if [ -f "$HOME/.postgres/postgresql.conf" ] && [ ! -f "$PGDATA/PG_VERSION" ]; then
 PGDATA="$HOME/.postgres"
fi
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan di path standar."
for candidate in "$(id -un)" postgres; do
 if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
  PG_ADMIN_USER="$candidate"; break
 fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."
EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
[ "$EXPECTED_PGDATA" = "$(readlink -f "$SERVER_PGDATA")" ] || die "Cluster PostgreSQL aktif tidak cocok."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database owner StarDesk Custom tidak cocok."

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
 "androiddb_v0_031_stardesk_coin_sessions|$RUNTIME_ROLE|$API_DB_USER"|
 "androiddb_v0_032_stardesk_host_state_recovery|$RUNTIME_ROLE|$API_DB_USER"|
 "androiddb_v0_033_remote_session_reservation_recovery|$RUNTIME_ROLE|$API_DB_USER") ;;
 *) die "Metadata DB bukan baseline StarDesk 031/032/033: $META" ;;
esac

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-remote-033.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
ARCHIVE="$TMP_DIR/source.tar.gz"
log "Mengambil source immutable $SOURCE_REF..."
curl --fail --location --silent --show-error "https://codeload.github.com/anigamesready/Billing_stardesk_custom/tar.gz/$SOURCE_REF" -o "$ARCHIVE"
tar -tzf "$ARCHIVE" >/dev/null
tar -xzf "$ARCHIVE" -C "$TMP_DIR"
SOURCE_ROOT="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -print -quit)"
MIGRATION_032="$SOURCE_ROOT/backend/android-db/migrations/032_stardesk_host_state_recovery.sql"
MIGRATION_033="$SOURCE_ROOT/backend/android-db/migrations/033_remote_session_reservation_recovery.sql"
NEW_SERVER="$SOURCE_ROOT/backend/android-db/server/server.mjs"
[ -s "$MIGRATION_032" ] && [ -s "$MIGRATION_033" ] && [ -s "$NEW_SERVER" ] || die "Source migration/API 032+033 tidak lengkap."
for name in androiddb_v0_remote_host_readiness androiddb_v0_remote_cancel_session androiddb_v0_agent_stardesk_session_event_v032 androiddb_v0_remote_request_session_v032 androiddb_v0_agent_stardesk_session_tick_v032; do
 grep -q "$name" "$MIGRATION_033" || die "Objek migration 033 tidak lengkap: $name"
done
for rpc in androiddb_v0_remote_host_readiness androiddb_v0_remote_cancel_session androiddb_v0_agent_stardesk_session_event; do
 grep -q "$rpc" "$NEW_SERVER" || die "API route hilang: $rpc"
done
node --check "$NEW_SERVER" || die "Syntax API baru gagal."

backup_database(){
 local label="$1" stamp dir file
 stamp="$(date +%Y%m%d-%H%M%S)"
 dir="$APP_DIR/backups/database"; mkdir -p "$dir"
 file="$dir/stardesk_custom_v0.before-$label.$stamp.dump"
 log "Backup DB sebelum $label..."
 pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" --format=custom --no-owner --no-acl --file="$file"
 [ -s "$file" ] || die "Backup DB kosong/gagal: $file"
 pg_restore --list "$file" >/dev/null || die "Backup DB tidak valid: $file"
 chmod 600 "$file"
 log "Backup aman: $file"
}

if [[ "$META" == androiddb_v0_031_stardesk_coin_sessions* ]]; then
 BASE031="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_agent_stardesk_session_event(text,text,uuid)') IS NOT NULL AND to_regprocedure('api.androiddb_v0_remote_dashboard(text)') IS NOT NULL AND to_regclass('androiddb_v0.agent_devices') IS NOT NULL")"
 [ "$BASE031" = "t" ] || die "Objek DB 031 tidak lengkap; tidak menjalankan migration."
 backup_database "host-state-032"
 log "Menerapkan migration host state 032..."
 { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION_032"; } | psql_admin -d "$DB_NAME" >/dev/null
 META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
 [ "$META" = "androiddb_v0_032_stardesk_host_state_recovery|$RUNTIME_ROLE|$API_DB_USER" ] || die "Migration 032 tidak terverifikasi: $META"
 log "Migration 032 terverifikasi."
fi

if [[ "$META" == androiddb_v0_032_stardesk_host_state_recovery* ]]; then
 BASE032="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('api.androiddb_v0_remote_request_session(text,uuid,text)') IS NOT NULL AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick(text,uuid)') IS NOT NULL AND to_regclass('androiddb_v0.agent_devices') IS NOT NULL")"
 [ "$BASE032" = "t" ] || die "Objek DB 032 tidak lengkap."
 backup_database "remote-recovery-033"
 log "Menerapkan migration Remote recovery 033..."
 { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION_033"; } | psql_admin -d "$DB_NAME" >/dev/null
 POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regprocedure('api.androiddb_v0_remote_cancel_session(text,uuid,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_host_readiness(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_event_v032(text,text,uuid)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_request_session_v032(text,uuid,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick_v032(text,uuid)') IS NOT NULL")"
 [ "$POSTCHECK" = "t" ] || die "Post-check migration 033 gagal."
 psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_033_remote_session_reservation_recovery',source_ref=:'source_ref'
WHERE singleton AND runtime_role='$RUNTIME_ROLE' AND api_login_role='$API_DB_USER';
SQL
 META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version FROM private.stardesk_custom_install_meta WHERE singleton")"
 [ "$META" = "androiddb_v0_033_remote_session_reservation_recovery" ] || die "Metadata 033 tidak terverifikasi: $META"
elif [[ "$META" == androiddb_v0_033_remote_session_reservation_recovery* ]]; then
 log "DB sudah 033; migrasi SQL tidak dijalankan ulang."
 POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regprocedure('api.androiddb_v0_remote_cancel_session(text,uuid,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_host_readiness(text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_event_v032(text,text,uuid)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_remote_request_session_v032(text,uuid,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_stardesk_session_tick_v032(text,uuid)') IS NOT NULL")"
 [ "$POSTCHECK" = "t" ] || die "DB meta 033 ada tetapi objek migrasi tidak lengkap."
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups"; mkdir -p "$BACKUP_DIR"
API_BACKUP="$BACKUP_DIR/server.mjs.before-remote-033.$STAMP"
cp "$SERVER_DIR/server.mjs" "$API_BACKUP"
cp "$NEW_SERVER" "$SERVER_DIR/server.mjs.new"
node --input-type=module - "$SERVER_DIR/server.mjs.new" <<'NODE'
import fs from 'node:fs';
const file=process.argv[2]; let s=fs.readFileSync(file,'utf8');
const pairs=[
 ['Ani Games Ready Local Server','StarDesk Custom Local API'],
 ['Setup Admin Ani Games Ready','Setup StarDesk Custom Owner'],
 ['Database lokal Ani Games Ready. Blynk/WoL tidak disentuh.','Database khusus StarDesk Custom. Database Ani Games Ready lama tidak disentuh.'],
 ['ani-games-ready-local-api','stardesk-custom-v0-api']
];
for(const [from,to] of pairs)s=s.split(from).join(to);
fs.writeFileSync(file,s,{mode:0o600});
NODE
node --check --input-type=module < "$SERVER_DIR/server.mjs.new" || die "Syntax API branding gagal."
mv "$SERVER_DIR/server.mjs.new" "$SERVER_DIR/server.mjs"
log "Restart hanya $SERVICE_NAME..."
"$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true

HEALTH=0
for _ in $(seq 1 30); do
 if curl --fail --silent --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" >/dev/null 2>&1 &&
    "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then HEALTH=1; break; fi
 sleep 1
done
rpc_check(){
 local rpc="$1" body="$TMP_DIR/rpc-$rpc.json" status
 status="$(curl --silent --connect-timeout 2 --max-time 6 -o "$body" -w '%{http_code}' -X POST -H 'content-type: application/json' --data '{}' "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" 2>/dev/null || true)"
 [ "$status" = "401" ] && grep -q "AUTH_REQUIRED" "$body"
}
if [ "$HEALTH" = "1" ]; then
 for rpc in androiddb_v0_remote_dashboard androiddb_v0_remote_session_status androiddb_v0_remote_host_readiness androiddb_v0_remote_cancel_session androiddb_v0_remote_request_session androiddb_v0_agent_stardesk_session_event androiddb_v0_agent_stardesk_session_tick; do
  if ! rpc_check "$rpc"; then HEALTH=0; log "RPC preflight gagal: $rpc"; break; fi
 done
fi
if [ "$HEALTH" != "1" ]; then
 log "Preflight API gagal; memulihkan server.mjs lama. Migration DB tidak dibatalkan."
 cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
 "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
 die "API lama dipulihkan. DB migration sudah tersimpan dan bisa lanjut deployment API saat diulang."
fi
chmod 600 "$ENV_FILE"
log "BERHASIL: DB 033 + API remote readiness/cancel aktif; health dan RPC preflight lolos."
log "Backup API lama: $API_BACKUP"
log "Tidak mengubah Ani Games Ready legacy DB/API, relay, PostgreSQL service atau Cloudflare."
