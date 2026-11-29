#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Admin 035 — repair Rp10/Coin PC tariffs and expose current Agent access toggle.
# Scope is limited to stardesk_custom_v0, API port 8789 and its dedicated runit service.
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

log(){ printf '[STAR-DESK-ADMIN-035] %s\n' "$*"; }
die(){ printf '[STAR-DESK-ADMIN-035] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl sha1sum sv grep chmod readlink date mkdir cp rm wc tr awk; do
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
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom harus sedang run."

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
  "androiddb_v0_034_anicoin_rp10|$RUNTIME_ROLE|$API_DB_USER") DB_LEVEL=34 ;;
  "androiddb_v0_035_admin_unified_agent_tariff|$RUNTIME_ROLE|$API_DB_USER") DB_LEVEL=35 ;;
  *) die "DB harus tepat pada baseline 034 Rp10 atau 035; metadata: $META" ;;
esac

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-admin-035.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
MIGRATION="$TMP_DIR/035_admin_unified_agent_tariff.sql"
NEW_SERVER="$TMP_DIR/server.mjs"

fetch_pinned_file(){
  local path="$1" dest="$2" json="$TMP_DIR/contents.json" got=0 expected actual size
  rm -f "$dest" "$json"
  if curl -fsSL --retry 2 "https://cdn.jsdelivr.net/gh/anigamesready/Billing_stardesk_custom@$SOURCE_REF/$path" -o "$dest"; then
    got=1
  else
    rm -f "$dest"
    if curl -fsSL --retry 2 "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$SOURCE_REF/$path" -o "$dest"; then
      got=1
    elif curl -fsSL --retry 2 -H 'Accept: application/vnd.github+json' \
      "https://api.github.com/repos/anigamesready/Billing_stardesk_custom/contents/$path?ref=$SOURCE_REF" -o "$json"; then
      node --input-type=module -e '
        import fs from "node:fs";
        const x=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));
        if(x.encoding!=="base64"||!/^[0-9a-f]{40}$/.test(x.sha||""))process.exit(1);
        fs.writeFileSync(process.argv[2],Buffer.from(x.content.replace(/\\s/g,""),"base64"),{mode:0o600});
      ' "$json" "$dest" && got=1
    fi
  fi
  [ "$got" -eq 1 ] && [ -s "$dest" ] || die "Gagal mengambil source immutable: $path"
}

log "Mengambil migration dan API dari commit immutable $SOURCE_REF..."
fetch_pinned_file "backend/android-db/migrations/035_admin_unified_agent_tariff.sql" "$MIGRATION"
fetch_pinned_file "backend/android-db/server/server.mjs" "$NEW_SERVER"
grep -q "androiddb_v0_admin_agent_set_enabled" "$MIGRATION" || die "Migration tidak berisi RPC Agent access toggle."
grep -q "androiddb_v0_admin_agent_set_enabled" "$NEW_SERVER" || die "API source belum mengizinkan RPC Agent access toggle."
node --check "$NEW_SERVER" || die "Syntax API baru tidak valid."

PRECHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regclass('androiddb_v0.rental_pcs') IS NOT NULL
  AND to_regclass('androiddb_v0.agent_devices') IS NOT NULL
  AND to_regclass('androiddb_v0.coin_rental_sessions') IS NOT NULL
  AND to_regclass('androiddb_v0.audit_events') IS NOT NULL
  AND to_regclass('private.stardesk_custom_install_meta') IS NOT NULL
  AND (SELECT coin_scale=100 AND coin_price_rupiah=10 FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)")"
[ "$PRECHECK" = "t" ] || die "Schema Agent/Coin atau kurs Rp10 tidak lengkap. Database tidak diubah."

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
API_BACKUP_DIR="$APP_DIR/backups/api"
mkdir -p "$BACKUP_DIR" "$API_BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-admin-035.$STAMP.dump"
API_BACKUP="$API_BACKUP_DIR/server.mjs.before-admin-035.$STAMP"
log "Membuat backup PostgreSQL sebelum migrasi."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database kosong/gagal."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database tidak lolos pemeriksaan."
chmod 600 "$DB_BACKUP"

if [ "$DB_LEVEL" -eq 34 ]; then
  log "Menerapkan migration 035 dalam transaksi terisolasi."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } |
    psql_admin -d "$DB_NAME" >/dev/null
  psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_035_admin_unified_agent_tariff',
    source_ref=:'source_ref'
WHERE singleton AND runtime_role='$RUNTIME_ROLE' AND api_login_role='$API_DB_USER';
SQL
fi

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regprocedure('api.androiddb_v0_admin_agent_set_enabled(text,uuid,boolean)') IS NOT NULL
  AND (SELECT coin_scale=100 AND coin_price_rupiah=10 FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)
  AND NOT EXISTS(SELECT 1 FROM androiddb_v0.rental_pcs
    WHERE hourly_coin_units::numeric IS DISTINCT FROM hourly_rupiah::numeric*10)
  AND (SELECT schema_version='androiddb_v0_035_admin_unified_agent_tariff'
       FROM private.stardesk_custom_install_meta WHERE singleton)")"
[ "$POSTCHECK" = "t" ] || die "Post-check tarif/RPC/migrasi 035 gagal. Database backup: $DB_BACKUP"

cp -p "$SERVER_DIR/server.mjs" "$API_BACKUP"
chmod 600 "$API_BACKUP"
cp "$NEW_SERVER" "$SERVER_DIR/server.mjs"
chmod 600 "$SERVER_DIR/server.mjs"
if ! node --check "$SERVER_DIR/server.mjs"; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  die "Syntax API baru gagal; file API sebelumnya dipulihkan. Backup API: $API_BACKUP"
fi

log "Restart hanya service stardesk-custom-v0-api (8789). PostgreSQL tidak direstart."
if ! "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Restart API gagal; API sebelumnya dipulihkan. Database 035 tetap terpasang; backup: $DB_BACKUP"
fi

if ! curl --fail --silent --connect-timeout 2 --max-time 8 \
    "http://127.0.0.1:$API_PORT/health" >"$TMP_DIR/health.json"; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "Health API gagal; API sebelumnya dipulihkan. Database 035 tetap terpasang; backup: $DB_BACKUP"
fi

RPC_STATUS="$(curl --silent --connect-timeout 2 --max-time 8 -o "$TMP_DIR/rpc.json" -w '%{http_code}' \
  -X POST -H 'content-type: application/json' --data '{}' \
  "http://127.0.0.1:$API_PORT/rest/v1/rpc/androiddb_v0_admin_agent_set_enabled" 2>/dev/null || true)"
if [ "$RPC_STATUS" != "401" ] || ! grep -q 'AUTH_REQUIRED' "$TMP_DIR/rpc.json"; then
  cp "$API_BACKUP" "$SERVER_DIR/server.mjs"
  "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || true
  die "RPC Agent access toggle tidak lolos auth preflight. API lama dipulihkan; database 035 tetap terpasang."
fi

log "BERHASIL: migration 035, kurs 100|10, seluruh rental_pcs dinormalkan ke Rupiah x10, API health, dan RPC auth preflight lulus."
log "Backup database: $DB_BACKUP"
log "Backup API lama: $API_BACKUP"
log "Saldo Coin, Coin lot, ledger, top-up, sesi aktif/historis, PostgreSQL, Legacy Billing, Relay, Worker dan Supabase tidak disentuh."
