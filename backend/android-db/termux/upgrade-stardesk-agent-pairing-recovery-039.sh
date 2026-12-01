#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# Agent Pairing Recovery 037 — function-only repair, isolated StarDesk Custom DB.
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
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

log(){ printf '[STAR-DESK-AGENT-039] %s\n' "$*"; }
die(){ printf '[STAR-DESK-AGENT-039] STOP: %s\n' "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."
for bin in psql pg_dump pg_restore pg_isready node curl tar sha256sum sv grep readlink date mkdir cp rm find; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia."
done
[[ "$SOURCE_REF" =~ ^[0-9a-fA-F]{40}$ ]] || die "ANI_STARDESK_SOURCE_REF wajib SHA commit 40 karakter."
[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap; script tidak menyalakannya."
[ -d "$SERVICE_DIR" ] || die "Service StarDesk Custom tidak ditemukan."
[ -s "$APP_DIR/server/.env" ] || die "Konfigurasi API StarDesk Custom tidak ditemukan."
grep -q '^PORT=8789$' "$APP_DIR/server/.env" || die "API bukan port khusus StarDesk Custom 8789."

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom harus berjalan."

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
[ "$ROLE_CHECK" = "3" ] || die "Role isolated StarDesk Custom tidak lengkap."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton")"
case "$META" in
  "androiddb_v0_038_partner_admin_reporting|$RUNTIME_ROLE|$API_DB_USER") ;;
  "androiddb_v0_039_agent_pairing_recovery|$RUNTIME_ROLE|$API_DB_USER")
    log "Migration 037 sudah tercatat; akan memastikan ulang definisi fungsi secara idempoten." ;;
  *) die "DB harus berada pada baseline Partner 038 + native Coin Rp10; metadata sekarang: $META" ;;
esac

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs DB harus 1|10 sebelum repair; ditemukan $COIN_CONFIG."

TMP_DIR="$(mktemp -d "$PREFIX/tmp/stardesk-agent-037.XXXXXX")"
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT
ARCHIVE="$TMP_DIR/source.tar.gz"
MIGRATION="$TMP_DIR/039_agent_pairing_orphan_recovery.sql"

log "Mengambil migration 037 dari commit immutable $SOURCE_REF..."
curl --fail --location --silent --show-error \
  "https://codeload.github.com/anigamesready/Billing_stardesk_custom/tar.gz/$SOURCE_REF" -o "$ARCHIVE"
tar -tzf "$ARCHIVE" >/dev/null
tar -xzf "$ARCHIVE" -C "$TMP_DIR"
SOURCE_ROOT="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -print -quit)"
SOURCE_MIGRATION="$SOURCE_ROOT/backend/android-db/migrations/039_agent_pairing_orphan_recovery.sql"
[ -s "$SOURCE_MIGRATION" ] || die "Migration 037 tidak ditemukan pada commit yang dipin."
grep -q "androiddb_v0_agent_enroll_request" "$SOURCE_MIGRATION" || die "Fungsi enrollment recovery tidak ada."
grep -q "androiddb_v0_admin_agent_pair_manual" "$SOURCE_MIGRATION" || die "Fungsi pairing manual tidak ada."
grep -q "NOT EXISTS" "$SOURCE_MIGRATION" || die "Guard untuk Agent row yang hilang tidak ada."
grep -q "ANDROIDDB_V0_AGENT_REVOKED" "$SOURCE_MIGRATION" || die "Guard revocation tidak ada."
sed "s/ani_api_runtime/$RUNTIME_ROLE/g" "$SOURCE_MIGRATION" > "$MIGRATION"
[ -s "$MIGRATION" ] || die "Migration hasil penyesuaian role kosong."

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/database"
mkdir -p "$BACKUP_DIR"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-agent-pairing-037.$STAMP.dump"
log "Membuat backup database terlebih dahulu: $DB_BACKUP"
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
  --format=custom --no-owner --no-acl --file="$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup DB gagal/kosong."
pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup DB tidak lolos pemeriksaan."
chmod 600 "$DB_BACKUP"

log "Menerapkan fungsi recovery 037 pada $DB_NAME. Tidak menghapus record dan tidak mengubah saldo."
{ printf 'SET ROLE %s;\n' "$DB_OWNER_ROLE"; cat "$MIGRATION"; } |
  psql_admin -d "$DB_NAME"

FUNCTIONS_OK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT
  to_regprocedure('api.androiddb_v0_agent_enroll_request(uuid,text,text,text,text,text,text)') IS NOT NULL
  AND to_regprocedure('api.androiddb_v0_admin_agent_pair_manual(text,text,text,text,integer,integer)') IS NOT NULL
  AND (SELECT coin_scale=1 AND coin_price_rupiah=10 FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE)")"
[ "$FUNCTIONS_OK" = "t" ] || die "Post-check fungsi 037 atau kurs native Coin gagal."

psql_admin -d "$DB_NAME" -v source_ref="$SOURCE_REF" <<SQL >/dev/null
UPDATE private.stardesk_custom_install_meta
SET schema_version='androiddb_v0_039_agent_pairing_recovery',
    source_ref=:'source_ref'
WHERE singleton
  AND runtime_role='$RUNTIME_ROLE'
  AND api_login_role='$API_DB_USER';
SQL

HEALTH="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health")" || die "API StarDesk tidak sehat setelah migration."
printf '%s' "$HEALTH" | grep -q '"api":"online"' || die "API tidak melaporkan status online."
printf '%s' "$HEALTH" | grep -q '"database":"online"' || die "Database tidak melaporkan status online."
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service StarDesk Custom tidak lagi berjalan."

log "BERHASIL: Agent enrollment yang berstatus paired tetapi kehilangan agent_devices dapat kembali pending Owner approval."
log "Pairing ulang menggunakan rental_pc lama bila masih ada; tidak membuat PC ganda."
log "Agent berstatus revoked tetap ditolak. Pairing memerlukan persetujuan Owner seperti biasa."
log "Tidak ada record, tarif, wallet, saldo, API source, API 8788, atau service Billing yang dihapus/diubah."
log "Backup database: $DB_BACKUP"
