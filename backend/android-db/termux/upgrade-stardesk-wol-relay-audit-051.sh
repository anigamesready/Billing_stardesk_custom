#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk Custom DB051 — narrow repair for WoL Agent audit actor constraint.
# Never changes Agent identity, PC binding, relay codes, Coin, Workers, or API source.
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
SERVER_DIR="$APP_DIR/server"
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

# Immutable source revision containing DB051 and its checksum.
SOURCE_REF="15bf776eb9f626b9def15d0345dc158a0abe825b"
EXPECTED_MIGRATION_BLOB="eb878329168e7566c2c3c6e89f3772e63360aef9"

log(){ printf '[STAR-DESK-WOL-AUDIT-051] %s\n' "$*"; }
die(){ printf '[STAR-DESK-WOL-AUDIT-051] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }
git_blob_sha(){
  local file="$1" size
  size="$(wc -c < "$file" | tr -d '[:space:]')"
  { printf 'blob %s\0' "$size"; cat "$file"; } | sha1sum | awk '{print $1}'
}
health_check(){
  local body
  body="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 6 \
    "http://127.0.0.1:$API_PORT/health")" || return 1
  printf '%s' "$body" | grep -q '"api":"online"' &&
    printf '%s' "$body" | grep -q '"database":"online'"
}

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/sv" ] || die "Jalankan dari Termux Android."
for bin in psql pg_dump pg_restore pg_isready node curl sha1sum sv grep readlink date mkdir cp chmod mktemp rm wc tr awk; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[ -s "$SERVER_DIR/server.mjs" ] && [ -s "$SERVER_DIR/.env" ] || die "API StarDesk Custom tidak ditemukan."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
grep -qx "PORT=$API_PORT" "$SERVER_DIR/.env" || die "API bukan port StarDesk Custom 8789."
grep -qx 'ANI_BIND=127.0.0.1' "$SERVER_DIR/.env" || die "API tidak terikat ke loopback 127.0.0.1; hentikan untuk audit keamanan."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API harus sedang run."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Script tidak menyalakannya."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap. Script tidak me-restart PostgreSQL."
health_check || die "API 8789 atau database belum sehat. Tidak ada perubahan."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."

DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Database target bukan milik $DB_OWNER_ROLE."
ROLE_CHECK="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname IN ('$DB_OWNER_ROLE','$RUNTIME_ROLE','$API_DB_USER')")"
[ "$ROLE_CHECK" = "3" ] || die "Role khusus StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
[ "$META" = "$RUNTIME_ROLE|$API_DB_USER" ] || die "Metadata database bukan instalasi StarDesk Custom yang diharapkan."

OBJECTS_OK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  to_regclass('androiddb_v0.audit_events') IS NOT NULL
  AND to_regclass('androiddb_v0.wol_relays') IS NOT NULL
  AND to_regclass('androiddb_v0.wol_relay_pair_codes') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_pair_wol_relay(text,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_agent_unpair_wol_relay(text)') IS NOT NULL
")"
[ "$OBJECTS_OK" = "t" ] || die "DB049 WoL Multi-Relay belum terpasang lengkap; repair dibatalkan."

AUDIT_OWNER="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT pg_get_userbyid(relowner) FROM pg_class WHERE oid='androiddb_v0.audit_events'::regclass")"
[ "$AUDIT_OWNER" = "$DB_OWNER_ROLE" ] || die "Owner tabel audit_events tidak cocok; tidak mencoba mengubah ownership."

ACTOR_DEF="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT pg_get_constraintdef(c.oid)
FROM pg_constraint c
WHERE c.conrelid='androiddb_v0.audit_events'::regclass
  AND c.contype='c'
  AND pg_get_constraintdef(c.oid) ILIKE '%actor_family%'
")"
[ -n "$ACTOR_DEF" ] || die "CHECK actor_family tidak ditemukan."

for family in admin client host system; do
  printf '%s' "$ACTOR_DEF" | grep -qi "$family" || die "Constraint actor_family bukan baseline DB025 yang dikenali."
done

if printf '%s' "$ACTOR_DEF" | grep -qi agent; then
  log "Constraint actor_family sudah mengizinkan agent. DDL tidak diperlukan."
  BACKUP_NOTE="tidak diperlukan (sudah diperbaiki)"
else
  TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-wol-audit-051.XXXXXX")"
  cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
  trap cleanup EXIT

  MIGRATION="$TMP_DIR/051_wol_relay_agent_audit_actor.sql"
  MIGRATION_URL="https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$SOURCE_REF/backend/android-db/migrations/051_wol_relay_agent_audit_actor.sql"
  log "Mengunduh migration DB051 dari commit immutable..."
  curl --fail --location --silent --show-error --connect-timeout 10 --max-time 60 "$MIGRATION_URL" -o "$MIGRATION"
  [ -s "$MIGRATION" ] || die "Migration kosong."
  [ "$(git_blob_sha "$MIGRATION")" = "$EXPECTED_MIGRATION_BLOB" ] || die "Checksum migration DB051 tidak cocok."
  grep -q "WOL_RELAY_AUDIT_051_UNRECOGNIZED_ACTOR_FAMILY_CONSTRAINT" "$MIGRATION" || die "Guard preflight migration tidak ditemukan."
  grep -q "'admin','client','host','system','agent'" "$MIGRATION" || die "Allowlist audit Agent tidak ditemukan."

  STAMP="$(date +%Y%m%d-%H%M%S)"
  BACKUP_DIR="$APP_DIR/backups/database"
  mkdir -p "$BACKUP_DIR"
  DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-wol-audit-051.$STAMP.dump"
  log "Membuat backup database sebelum perubahan: $DB_BACKUP"
  pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
    --format=custom --no-owner --no-acl --file="$DB_BACKUP"
  [ -s "$DB_BACKUP" ] || die "Backup database gagal/kosong."
  pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database tidak lolos verifikasi."
  chmod 600 "$DB_BACKUP"

  log "Menerapkan hanya constraint actor_family pada database $DB_NAME..."
  { printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } | psql_admin -d "$DB_NAME"
  BACKUP_NOTE="$DB_BACKUP"
fi

POSTCHECK="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  position('admin' IN lower(pg_get_constraintdef(c.oid)))>0
  AND position('client' IN lower(pg_get_constraintdef(c.oid)))>0
  AND position('host' IN lower(pg_get_constraintdef(c.oid)))>0
  AND position('system' IN lower(pg_get_constraintdef(c.oid)))>0
  AND position('agent' IN lower(pg_get_constraintdef(c.oid)))>0
FROM pg_constraint c
WHERE c.conrelid='androiddb_v0.audit_events'::regclass
  AND c.contype='c'
  AND pg_get_constraintdef(c.oid) ILIKE '%actor_family%'
")"
[ "$POSTCHECK" = "t" ] || die "Post-check allowlist actor_family gagal."

# Prove actor_family='agent' can be inserted, then roll the probe back.
psql_admin -d "$DB_NAME" <<'SQL'
BEGIN;
DO $wol_agent_audit_probe$
DECLARE v_org_id uuid;
BEGIN
  SELECT id INTO v_org_id FROM public.organizations ORDER BY id LIMIT 1;
  IF v_org_id IS NULL THEN
    RAISE EXCEPTION 'WOL_RELAY_AUDIT_051_NO_ORGANIZATION_FOR_PROBE';
  END IF;
  INSERT INTO androiddb_v0.audit_events(
    org_id,actor_family,actor_id,event_name,target_id,payload
  ) VALUES(
    v_org_id,'agent','db051-rollback-probe','wol_relay_pair_probe',
    'db051-rollback-probe','{}'::jsonb
  );
END;
$wol_agent_audit_probe$;
ROLLBACK;
SQL

# Schema-only repair needs no API, PostgreSQL, or Cloudflare restart.
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "API service tidak lagi run setelah repair."
health_check || die "Health API/DB gagal setelah repair."

log "BERHASIL: actor_family='agent' sekarang diterima; admin/client/host/system tetap diizinkan."
log "Tidak ada perubahan pada relay binding, pairing code aktif, token, Agent, Coin, tarif, sesi, Worker atau API source."
log "API 8789 dan PostgreSQL tidak di-restart."
log "Backup database: $BACKUP_NOTE"
