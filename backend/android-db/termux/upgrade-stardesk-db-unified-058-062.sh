#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

# StarDesk DB unified update (DB057 Remote WoL dependency + DB058–DB062):
#   DB058/Admin = existing Admin rental archive remains a required baseline
#   DB057/WOL + DB058/WOL = multi-PC shared-Relay queue and recovery dependency
#   DB059 = public Partner referral registration RPC
#   DB060 = one valid Agent per Owner-enabled PC; Owner-disabled/revoked PCs are excluded
#   DB061 = FIFO-aware projected end time; Coin lots remain separate with provenance
#   DB062 = manual Partner commission rate + Partner turnover privacy / max five transactions per member
#   API   = Admin Partner commission-rate RPC + existing DB058 Admin and DB059 Partner routes
# Does not rewrite wallets, Coin lots/ledger, top-up rows, rental sessions, metadata, Agent, Relay,
# PostgreSQL service, or legacy API port 8788. No PC record is auto-deleted or merged.

TAG="[STAR-DESK-DB-UNIFIED-058-062]"
REPO="anigamesready/Billing_stardesk_custom"
SOURCE_REF="59576ed34d4cccb86191b944272fe6c9ed7e1772"
REMOTE_WOL_057_058_SOURCE_REF="2709622265d862c3940ec8cff81ffb1075edc6d3"
MIGRATION_057_WOL_BLOB="e1abc65974a618022da363e7c316709516dbe9e9"
MIGRATION_058_WOL_BLOB="4290c6aeebd818c6f2b65c84d9698d3e34583b6d"
MIGRATION_059_BLOB="688823caab8e81498ea3dfc3f25753a4bc665459"
MIGRATION_060_BLOB="f7b693a2931bb97713c4abb7e69c050c223cd33c"
MIGRATION_061_BLOB="183a486ebc4d4dc3d6dff3a7cca31fd8dea19ef3"
MIGRATION_062_BLOB="dfe1bb44c30f2db4a1b613e4526781e0614dac03"
API_BLOB="2a8c86d0e7ac0c8c9025b16832f8188f41a379b0"
API_PREVIOUS_058_061_BLOB="50f6ad7de1760e2522e181d02a18de9141ba73bf"
API_BASELINE_058_BLOB="8e762a6b3fa74d7ad1570c4286b025061f02d7ad"

DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"

APP_DIR="$HOME/ani-games-stardesk-custom-v0"
API_DIR="$APP_DIR/server"
API_FILE="$API_DIR/server.mjs"
ENV_FILE="$API_DIR/.env"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"

OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
MODE="${1:---audit}"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$APP_DIR/backups/db-unified-058-062"
TMP_DIR=""

log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
cleanup(){ [ -z "${TMP_DIR:-}" ] || [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT INT TERM

case "$MODE" in
  --audit|--apply|--activate-api) ;;
  *) die "Gunakan --audit, --apply, atau --activate-api." ;;
esac

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/sv" ] || die "Khusus Termux Android."
[ -r /dev/tty ] || die "Jalankan dari terminal interaktif Termux."

for bin in psql pg_isready pg_dump pg_restore node curl sha1sum sha256sum sv grep date mkdir cp mv chmod mktemp rm readlink seq awk wc tr sed; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia di Termux."
done

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan. Tidak ada start/restart otomatis."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL belum siap."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_FILE" ] || die "API StarDesk Custom atau .env tidak ditemukan."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die "PORT dalam .env harus didefinisikan tepat satu kali."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "API lokal bukan port khusus StarDesk Custom 8789."
if grep -q '^ANI_BIND=' "$ENV_FILE"; then
  grep -qx 'ANI_BIND=127.0.0.1' "$ENV_FILE" || die "API tidak terikat ke loopback 127.0.0.1."
else
  log "ANI_BIND tidak diatur eksplisit; source API memakai default loopback 127.0.0.1."
fi

export SVDIR="$PREFIX/var/service"
export LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API harus sudah aktif."
node --check "$API_FILE" || die "Syntax API lokal gagal."
wait_health(){
  local attempt body
  for attempt in $(seq 1 12); do
    body="$(curl --fail --silent --show-error --connect-timeout 2 --max-time 5 \
      "http://127.0.0.1:$API_PORT/health" 2>/dev/null || true)"
    if printf '%s' "$body" | grep -q '"api":"online"' &&
       printf '%s' "$body" | grep -q '"database":"online"' &&
       "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then
      printf '%s' "$body"
      return 0
    fi
    sleep 1
  done
  return 1
}
wait_health >/dev/null || die "Health API/database tidak online."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath, expectedDb, expectedUser] = process.argv.slice(2);
const lines = readFileSync(envPath, "utf8").split(/\r?\n/);
const entries = lines.filter(line => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(line));
if (entries.length !== 1) process.exit(2);
const raw = entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/, "").trim()
  .replace(/^(['"])(.*)\1$/, "$2");
try {
  const url = new URL(raw);
  const db = decodeURIComponent(url.pathname.replace(/^\/+/, ""));
  const user = decodeURIComponent(url.username);
  const host = url.hostname.toLowerCase();
  const localHost = ["127.0.0.1", "localhost", "::1"].includes(host);
  const localPort = !url.port || url.port === "5432";
  process.stdout.write(db === expectedDb && user === expectedUser && localHost && localPort ? "t" : "f");
} catch { process.stdout.write("f"); }
NODE
)" || die "DATABASE_URL service tidak dapat diverifikasi."
[ "$DB_URL_OK" = "t" ] || die "DATABASE_URL bukan stardesk_v0_login ke database lokal stardesk_custom_v0."

for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc \
      "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"
    break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
SERVER_PGDATA="$(psql_admin -d postgres -Atqc "SHOW data_directory")"
ACTUAL_PGDATA="$(readlink -f "$SERVER_PGDATA")"
[ -n "$EXPECTED_PGDATA" ] && [ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif tidak cocok."
PG_MAJOR="$(tr -d '\r\n ' < "$PGDATA/PG_VERSION")"
SERVER_VERSION_NUM="$(psql_admin -d postgres -Atqc "SHOW server_version_num")"
SERVER_MAJOR="${SERVER_VERSION_NUM:0:2}"
[ "$PG_MAJOR" = "$SERVER_MAJOR" ] || die "Major PostgreSQL aktif ($SERVER_MAJOR) tidak cocok dengan PG_VERSION ($PG_MAJOR)."


[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] || die "Database $DB_NAME tidak ditemukan."
DB_OWNER="$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")"
[ "$DB_OWNER" = "$DB_OWNER_ROLE" ] || die "Owner database bukan $DB_OWNER_ROLE."
ROLE_OK="$(psql_admin -d postgres -Atqc "
  SELECT
    (SELECT NOT rolsuper AND NOT rolcanlogin FROM pg_roles WHERE rolname='$DB_OWNER_ROLE')
    AND (SELECT NOT rolsuper AND NOT rolcanlogin FROM pg_roles WHERE rolname='$RUNTIME_ROLE')
    AND (SELECT NOT rolsuper AND rolcanlogin FROM pg_roles WHERE rolname='$API_DB_USER')
")"
[ "$ROLE_OK" = "t" ] || die "Role Owner/runtime/login StarDesk Custom tidak sesuai batas keamanan."

META="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
EXPECTED_META="androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056|$RUNTIME_ROLE|$API_DB_USER"
[ "$META" = "$EXPECTED_META" ] || die "Baseline DB tidak cocok: $META. Tidak ada downgrade/rebuild."

COIN_CONFIG="$(psql_admin -d "$DB_NAME" -Atqc \
  "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
[ "$COIN_CONFIG" = "1|10" ] || die "Kurs native Coin harus scale=1 dan Rp10/Coin; ditemukan $COIN_CONFIG."

# The DB058/Admin archive is part of the supported baseline; do not replace it.
REQUIRED_DB058="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT
    to_regprocedure('api.androiddb_v0_admin_delete_rental(text,uuid)') IS NOT NULL
    AND to_regprocedure('api.androiddb_v0_admin_set_rental_status(text,uuid,boolean)') IS NOT NULL
    AND EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid='androiddb_v0.rental_accounts'::regclass
                AND tgname='androiddb_v0_rental_disable_session_stop' AND NOT tgisinternal)
    AND EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid='androiddb_v0.client_sessions'::regclass
                AND tgname='androiddb_v0_client_session_revoke_session_stop' AND NOT tgisinternal)
")"
[ "$REQUIRED_DB058" = "t" ] || die "DB058 Admin archive / DB054 stop triggers belum lengkap. Jalankan audit khusus baseline dahulu."

# DB058 contains two distinct modules: Admin archive (required baseline)
# and Remote WoL Multi-PC (this bundle). The latter depends on a separate DB057
# Remote WoL queue patch; DB057 Agent Stop reconciliation is a different migration.
OLD_056_GUARD="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT NOT EXISTS (
  SELECT 1 FROM pg_index i
  JOIN pg_class x ON x.oid=i.indexrelid
  JOIN pg_namespace n ON n.oid=x.relnamespace
  WHERE n.nspname='androiddb_v0'
    AND x.relname='androiddb_v0_wol_relay_one_pc_uq'
    AND i.indisunique
) AND position(
  'WOL_RELAY_ALREADY_BOUND_TO_ANOTHER_PC'
  IN pg_get_functiondef('api.androiddb_v0_agent_pair_wol_relay(text,text)'::regprocedure)
)=0
")"
DB057_WOL_MARKER_COUNT="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  (CASE WHEN to_regprocedure('private.androiddb_v0_remote_wol_sync_request(uuid)') IS NOT NULL
    AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('private.androiddb_v0_remote_wol_sync_request(uuid)')))>0 THEN 1 ELSE 0 END)
 + (CASE WHEN to_regprocedure('api.androiddb_v0_remote_wol_power_on(text,uuid,text)') IS NOT NULL
    AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('api.androiddb_v0_remote_wol_power_on(text,uuid,text)')))>0 THEN 1 ELSE 0 END)
 + (CASE WHEN to_regprocedure('api.androiddb_v0_remote_wol_power_status(text,uuid)') IS NOT NULL
    AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('api.androiddb_v0_remote_wol_power_status(text,uuid)')))>0 THEN 1 ELSE 0 END)
 + (CASE WHEN to_regprocedure('api.androiddb_v0_admin_wol_enqueue(text,uuid)') IS NOT NULL
    AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('api.androiddb_v0_admin_wol_enqueue(text,uuid)')))>0 THEN 1 ELSE 0 END)
 + (CASE WHEN to_regprocedure('api.androiddb_v0_wol_relay_poll(text)') IS NOT NULL
    AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('api.androiddb_v0_wol_relay_poll(text)')))>0 THEN 1 ELSE 0 END)
 + (CASE WHEN to_regprocedure('api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)') IS NOT NULL
    AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)')))>0 THEN 1 ELSE 0 END)
")"
REMOTE_WOL_058_APPLIED="$(psql_admin -d "$DB_NAME" -Atqc "
SELECT
  position('REMOTE_WOL_MULTI_PC_058' IN pg_get_functiondef('api.androiddb_v0_remote_wol_power_on(text,uuid,text)'::regprocedure))>0
  AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('private.androiddb_v0_remote_wol_sync_request(uuid)')))>0
  AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('api.androiddb_v0_remote_wol_power_status(text,uuid)')))>0
  AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('api.androiddb_v0_admin_wol_enqueue(text,uuid)')))>0
  AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('api.androiddb_v0_wol_relay_poll(text)')))>0
  AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(to_regprocedure('api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)')))>0
")"
if [ "$REMOTE_WOL_058_APPLIED" = "t" ]; then
  REMOTE_WOL_058_STATE="APPLIED"
elif [ "$DB057_WOL_MARKER_COUNT" = "6" ]; then
  REMOTE_WOL_058_STATE="READY_FROM_DB057"
elif [ "$DB057_WOL_MARKER_COUNT" = "0" ] && [ "$OLD_056_GUARD" = "t" ]; then
  REMOTE_WOL_058_STATE="READY_FROM_DB056"
else
  die "Remote WoL source is partial/custom or not a recognized DB056/057/058 baseline. No function will be overwritten."
fi

# DB060: renter-visible PC cards must select exactly one valid, non-revoked Agent.
REMOTE_PC_060_APPLIED="$(psql_admin -d "$DB_NAME" -Atqc "
  WITH f AS (
    SELECT pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure) AS body
  )
  SELECT
    position('JOIN LATERAL (' IN body)>0
    AND position('FROM androiddb_v0.agent_devices ad' IN body)>0
    AND position('ad.rental_pc_id=pc.id' IN body)>0
    AND position('AND ad.revoked_at IS NULL' IN body)>0
    AND position(\$q\$AND ad.status IS DISTINCT FROM 'revoked'\$q\$ IN body)>0
    AND position('LIMIT 1' IN body)>0
    AND position('ON pc.enabled IS TRUE' IN body)>0
    AND position('LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id' IN body)=0
    AND position('public_session_estimate' IN body)>0
  FROM f
")"
if [ "$REMOTE_PC_060_APPLIED" = "t" ]; then
  REMOTE_PC_060_STATE="APPLIED"
else
  OLD_PC_JOIN="$(psql_admin -d "$DB_NAME" -Atqc "
    WITH f AS (
      SELECT pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)'::regprocedure) AS body
    )
    SELECT
      position('public_session_estimate' IN body)>0
      AND (
        position('LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id' IN body)>0
        OR (
          position('LEFT JOIN LATERAL (' IN body)>0
          AND position('FROM androiddb_v0.agent_devices ad' IN body)>0
          AND position('ad.rental_pc_id=pc.id' IN body)>0
        )
        OR (
          position('JOIN LATERAL (' IN body)>0
          AND position('FROM androiddb_v0.agent_devices ad' IN body)>0
          AND position('AND ad.revoked_at IS NULL' IN body)>0
          AND position('AND ad.status IS DISTINCT FROM' IN body)>0
          AND position('ON TRUE' IN body)>0
        )
      )
    FROM f
  ")"
  [ "$OLD_PC_JOIN" = "t" ] || die "Remote PC inventory function parsial/custom. Tidak dioverwrite."
  REMOTE_PC_060_STATE="READY"
fi

# Safe read-only duplicate diagnostics: names are candidates only, never proof of physical identity.
PC_INVENTORY_AUDIT="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT
    (SELECT count(*) FROM androiddb_v0.rental_pcs),
    (SELECT count(*) FROM androiddb_v0.agent_devices WHERE revoked_at IS NULL AND status IS DISTINCT FROM 'revoked'),
    (SELECT count(*) FROM androiddb_v0.agent_devices WHERE revoked_at IS NOT NULL OR status='revoked'),
    (SELECT count(*) FROM androiddb_v0.rental_pcs pc WHERE NOT EXISTS (
      SELECT 1 FROM androiddb_v0.agent_devices ad
      WHERE ad.rental_pc_id=pc.id AND ad.org_id=pc.org_id
        AND ad.revoked_at IS NULL AND ad.status IS DISTINCT FROM 'revoked'
    )),
    (SELECT count(*) FROM (
      SELECT org_id,lower(btrim(computer_name)) AS computer_name
      FROM androiddb_v0.agent_devices
      WHERE revoked_at IS NULL AND status IS DISTINCT FROM 'revoked'
        AND btrim(coalesce(computer_name,''))<>''
      GROUP BY org_id,lower(btrim(computer_name))
      HAVING count(DISTINCT rental_pc_id)>1
    ) candidates),
    (SELECT count(*) FROM androiddb_v0.rental_pcs WHERE enabled IS FALSE),
    (SELECT count(*) FROM (
      SELECT rental_pc_id FROM androiddb_v0.agent_devices
      WHERE revoked_at IS NULL AND status IS DISTINCT FROM 'revoked'
      GROUP BY rental_pc_id HAVING count(*)>1
    ) multiple_valid_agents_same_pc),
    (SELECT count(*) FROM (
      SELECT org_id,lower(btrim(display_name)) AS display_name
      FROM androiddb_v0.rental_pcs
      GROUP BY org_id,lower(btrim(display_name))
      HAVING count(*)>1
    ) same_display_name_multi_pc)
")"

# DB062 state. The column, Admin setter, function rewrites and trigger marker must all agree.
PARTNER_062_APPLIED="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema='androiddb_v0' AND table_name='partner_profiles'
        AND column_name='commission_rate_percent'
    )
    AND to_regprocedure('api.androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric)') IS NOT NULL
    AND position('PARTNER_COMMISSION_RATE_062' IN coalesce(obj_description(
      to_regprocedure('private.androiddb_v0_partner_commission_on_topup()')::oid,'pg_proc'),''))>0
    AND position('topup_volume_rp' IN pg_get_functiondef(
      'api.androiddb_v0_partner_context(text)'::regprocedure))=0
")"
if [ "$PARTNER_062_APPLIED" = "t" ]; then
  PARTNER_062_STATE="APPLIED"
else
  PARTNER_062_COLUMN="$(psql_admin -d "$DB_NAME" -Atqc "
    SELECT EXISTS (SELECT 1 FROM information_schema.columns
      WHERE table_schema='androiddb_v0' AND table_name='partner_profiles'
        AND column_name='commission_rate_percent')
  ")"
  [ "$PARTNER_062_COLUMN" = "f" ] || die "DB062 Partner terpasang parsial/tidak lengkap. Tidak dioverwrite."
  PARTNER_062_STATE="READY"
fi

# Guard against replacing pre-existing custom functions with unrelated definitions.
EXISTING_059="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT CASE WHEN to_regprocedure('api.androiddb_v0_partner_public_register_client(text,text,text,text)') IS NULL
    THEN ''
    ELSE coalesce(obj_description(to_regprocedure('api.androiddb_v0_partner_public_register_client(text,text,text,text)')::oid,'pg_proc'),'')
  END
")"
[ -z "$EXISTING_059" ] || [ "$EXISTING_059" = "STAR_DESK_PARTNER_PUBLIC_REFERRAL_REGISTRATION_059" ] || die "RPC DB059 sudah ada dengan marker berbeda: $EXISTING_059."

EXISTING_061="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT CASE WHEN to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NULL
    THEN ''
    ELSE coalesce(obj_description(to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)')::oid,'pg_proc'),'')
  END
")"
[ -z "$EXISTING_061" ] || [ "$EXISTING_061" = "STAR_DESK_COIN_LOT_CONTINUITY_061" ] || die "Coin projected helper memiliki marker custom berbeda: $EXISTING_061."

FIFO_DEBIT_OK="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT position('ORDER BY expires_at,created_at,id' IN pg_get_functiondef(
           'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'::regprocedure))>0
     AND position('v_left:=v_charge;' IN pg_get_functiondef(
           'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'::regprocedure))>0
     AND position('v_left:=v_left-v_taken;' IN pg_get_functiondef(
           'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'::regprocedure))>0
     AND position('v_exhausted:=v_due>=v_available;' IN pg_get_functiondef(
           'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'::regprocedure))>0
")"
[ "$FIFO_DEBIT_OK" = "t" ] || die "Debit function bukan kontrak FIFO/exact-zero yang diharapkan. Tidak dioverwrite."

COUNTS="$(psql_admin -d "$DB_NAME" -Atqc "
  SELECT
    (SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status='connected'),
    (SELECT count(*) FROM androiddb_v0.coin_rental_sessions
      WHERE status='requested' AND request_expires_at>clock_timestamp()),
    (SELECT count(*) FROM androiddb_v0.agent_stop_commands WHERE status='pending')
")"
IFS='|' read -r CONNECTED REQUESTED PENDING_STOP <<EOF_COUNTS
$COUNTS
EOF_COUNTS
PENDING_STOP_DETAIL="$(psql_admin -d "$DB_NAME" -At -F '|' -c "
  SELECT
    c.id,
    coalesce(pc.display_name,'unknown'),
    coalesce(ad.computer_name,'unknown'),
    c.reason,
    coalesce(ad.status,'unknown'),
    coalesce(to_char(ad.last_heartbeat_at,'YYYY-MM-DD HH24:MI:SSOF'),'never'),
    c.attempt_count,
    coalesce(c.session_id::text,'')
  FROM androiddb_v0.agent_stop_commands c
  LEFT JOIN androiddb_v0.agent_devices ad ON ad.id=c.agent_device_id
  LEFT JOIN androiddb_v0.rental_pcs pc ON pc.id=c.rental_pc_id
  WHERE c.status='pending'
  ORDER BY c.requested_at,c.id
")"

git_blob_sha(){
  local file="$1" size
  size="$(wc -c < "$file" | tr -d '[:space:]')"
  { printf 'blob %s\0' "$size"; cat "$file"; } | sha1sum | awk '{print $1}'
}
assert_custom_api_routes_match_pinned(){
  local route expected actual expected_count actual_count
  for route in \
    androiddb_v0_admin_delete_rental \
    androiddb_v0_partner_public_register_client \
    androiddb_v0_admin_partner_set_commission_rate; do
    expected="$(grep -F "$route:" "$NEW_API" || true)"
    actual="$(grep -F "$route:" "$API_FILE" || true)"
    expected_count="$(grep -Fc "$route:" "$NEW_API" || true)"
    actual_count="$(grep -Fc "$route:" "$API_FILE" || true)"
    [ "$expected_count" = "1" ] && [ "$actual_count" = "1" ] && [ "$actual" = "$expected" ] \
      || die "Mapping RPC $route tidak persis cocok; API custom dipertahankan dan tidak direstart."
  done
}
log "Health API/DB OK; database=$DB_NAME; metadata=$META; Coin=$COIN_CONFIG"
log "DB058/Admin+DB054 guards=$REQUIRED_DB058; Remote WoL DB058=$REMOTE_WOL_058_STATE; DB057 WoL marker_count=$DB057_WOL_MARKER_COUNT"
log "DB060 Remote PC inventory=$REMOTE_PC_060_STATE; PC audit pc_rows|valid_agents|revoked_agents|pc_without_valid_agent|same_windows_name_multi_pc|owner_disabled_pc|multi_valid_agent_same_pc|same_display_name_multi_pc=$PC_INVENTORY_AUDIT"
log "DB062 Partner rate/privacy=$PARTNER_062_STATE"
log "FIFO debit contract=$FIFO_DEBIT_OK"
log "CONNECTED=$CONNECTED UNEXPIRED_REQUESTED=$REQUESTED PENDING_STOP=$PENDING_STOP"
if [ -n "$PENDING_STOP_DETAIL" ]; then
  while IFS='|' read -r stop_id pc_name computer_name reason agent_status heartbeat attempts session_id; do
    [ -n "$stop_id" ] || continue
    log "PENDING_STOP_DETAIL id=$stop_id pc=$pc_name computer=$computer_name reason=$reason agent=$agent_status heartbeat=$heartbeat attempts=$attempts session=${session_id:-none}"
  done <<EOF_STOP_DETAILS
$PENDING_STOP_DETAIL
EOF_STOP_DETAILS
fi
log "Existing DB059 marker=${EXISTING_059:-absent}; DB061 marker=${EXISTING_061:-absent}; DB060=$REMOTE_PC_060_STATE; DB062=$PARTNER_062_STATE"
API_LOCAL_SHA="$(git_blob_sha "$API_FILE")"
API_SOURCE_MODE="PRESERVE_CUSTOM"
case "$API_LOCAL_SHA" in
  "$API_BLOB" )
    API_SOURCE_MODE="REPLACE_PINNED"
    log "API_SOURCE=UNIFIED_058_062_READY"
    ;;
  "$API_BASELINE_058_BLOB"|"$API_PREVIOUS_058_061_BLOB" )
    API_SOURCE_MODE="REPLACE_PINNED"
    log "API_SOURCE=KNOWN_BASELINE; unified RPC routes will be activated from pinned source"
    ;;
  * )
    log "API_SOURCE=LOCAL_CUSTOM_PRESERVE sha=$API_LOCAL_SHA; activation compares required route mappings and preserves the file"
    ;;
esac

if [ "$MODE" = "--audit" ]; then
  log "AUDIT-ONLY selesai. DB, API, Coin lot, rental, Agent, Relay dan services tidak diubah."
  exit 0
fi

require_idle(){
  [ "$CONNECTED" = "0" ] || die "Masih ada CONNECTED=$CONNECTED; tidak ada perubahan."
  [ "$REQUESTED" = "0" ] || die "Masih ada REQUESTED aktif=$REQUESTED; tidak ada perubahan."
  [ "$PENDING_STOP" = "0" ] || die "Masih ada Agent STOP PENDING=$PENDING_STOP; tidak ada perubahan."
}

TMP_DIR="$(mktemp -d "$PREFIX/tmp/db-unified-058-062.XXXXXX")"
download_from_ref(){
  local source_ref="$1" path="$2" expected="$3" destination="$4" actual
  curl -4 --fail --silent --show-error --location \
    "https://raw.githubusercontent.com/$REPO/$source_ref/$path" -o "$destination"
  [ -s "$destination" ] || die "Download source kosong: $path"
  actual="$(git_blob_sha "$destination")"
  [ "$actual" = "$expected" ] || die "Git blob SHA tidak cocok untuk $path (got $actual)."
}
download_pinned(){
  download_from_ref "$SOURCE_REF" "$1" "$2" "$3"
}

if [ "$MODE" = "--apply" ]; then
  require_idle
  MIGRATION_057_WOL="$TMP_DIR/057_remote_wol_queue_recovery.sql"
  MIGRATION_058_WOL="$TMP_DIR/058_remote_wol_multi_pc.sql"
  MIGRATION_059="$TMP_DIR/059_partner_public_referral_registration.sql"
  MIGRATION_060="$TMP_DIR/060_remote_pc_inventory_active_agent.sql"
  MIGRATION_061="$TMP_DIR/061_coin_lot_continuity_fifo_projection.sql"
  MIGRATION_062="$TMP_DIR/062_partner_manual_rate_privacy.sql"
  if [ "$REMOTE_WOL_058_STATE" = "READY_FROM_DB056" ]; then
    download_from_ref "$REMOTE_WOL_057_058_SOURCE_REF" \
      "backend/android-db/migrations/057_remote_wol_queue_recovery.sql" \
      "$MIGRATION_057_WOL_BLOB" "$MIGRATION_057_WOL"
    grep -q "REMOTE_WOL_QUEUE_057" "$MIGRATION_057_WOL" || die "Marker DB057 Remote WoL tidak ditemukan."
  fi
  if [ "$REMOTE_WOL_058_STATE" != "APPLIED" ]; then
    download_from_ref "$REMOTE_WOL_057_058_SOURCE_REF" \
      "backend/android-db/migrations/058_remote_wol_multi_pc.sql" \
      "$MIGRATION_058_WOL_BLOB" "$MIGRATION_058_WOL"
    grep -q "REMOTE_WOL_MULTI_PC_058" "$MIGRATION_058_WOL" || die "Marker Remote WoL DB058 tidak ditemukan."
    grep -q "REMOTE_WOL_QUEUE_057" "$MIGRATION_058_WOL" || die "Dependency DB057 pada migration Remote WoL tidak ditemukan."
  fi
  download_pinned "backend/android-db/migrations/059_partner_public_referral_registration.sql" \
    "$MIGRATION_059_BLOB" "$MIGRATION_059"
  download_pinned "backend/android-db/migrations/060_remote_pc_inventory_active_agent.sql" \
    "$MIGRATION_060_BLOB" "$MIGRATION_060"
  download_pinned "backend/android-db/migrations/061_coin_lot_continuity_fifo_projection.sql" \
    "$MIGRATION_061_BLOB" "$MIGRATION_061"
  download_pinned "backend/android-db/migrations/062_partner_manual_rate_privacy.sql" \
    "$MIGRATION_062_BLOB" "$MIGRATION_062"
  grep -q "STAR_DESK_PARTNER_PUBLIC_REFERRAL_REGISTRATION_059" "$MIGRATION_059" || die "Marker DB059 tidak ditemukan."
  grep -q "REMOTE_PC_INVENTORY_060" "$MIGRATION_060" || die "Marker DB060 tidak ditemukan."
  grep -q "STAR_DESK_COIN_LOT_CONTINUITY_061" "$MIGRATION_061" || die "Marker DB061 tidak ditemukan."
  grep -q "PARTNER_COMMISSION_RATE_062" "$MIGRATION_062" || die "Marker DB062 tidak ditemukan."
  grep -q "commission_rate_percent" "$MIGRATION_062" || die "Kolom fee Partner DB062 tidak ditemukan."
  grep -q "topup_volume_rp" "$MIGRATION_062" || die "Guard penghapusan omzet Partner DB062 tidak ditemukan."
  grep -q "COIN_LOT_061_EXISTING_FIFO_DEBIT_CONTRACT_MISMATCH" "$MIGRATION_061" || die "Guard FIFO debit DB061 tidak ditemukan."

  printf '%s\n' "DB060 memperbaiki seleksi Agent PC; DB062 menambah fee Partner + privasi; tidak menghapus/merge row PC atau mengubah Coin/top-up/session rows."
  printf '%s\n' "DB057/058 WoL, DB059, DB060, DB061 dan DB062 akan diterapkan dalam satu transaksi setelah backup terverifikasi."
  printf '%s\n' "PC dengan nama Windows sama pada rental_pc_id berbeda hanya ditandai kandidat; tidak auto-merge."
  printf '%s\n' "Ketik APPLY-DB-UNIFIED-058-062 untuk membuat backup dan menerapkan SQL:"
  IFS= read -r confirmation </dev/tty
  [ "$confirmation" = "APPLY-DB-UNIFIED-058-062" ] || die "Konfirmasi tidak cocok. Database tidak disentuh."

  mkdir -p "$BACKUP_DIR"
  DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0.before-db-unified-058-062.$STAMP.dump"
  log "Membuat backup PostgreSQL custom-format..."
  pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -d "$DB_NAME" \
    --format=custom --no-owner --no-acl --file="$DB_BACKUP"
  [ -s "$DB_BACKUP" ] || die "Backup database kosong."
  pg_restore --list "$DB_BACKUP" >/dev/null || die "Backup database tidak valid."
  chmod 600 "$DB_BACKUP"
  sha256sum "$DB_BACKUP" > "$DB_BACKUP.sha256"
  chmod 600 "$DB_BACKUP.sha256"

  log "Menerapkan DB058 Remote WoL bila belum aktif, DB059, DB060 PC inventory, DB061 FIFO dan DB062 Partner dalam satu transaction..."
  {
    printf 'BEGIN;\nSET ROLE %s;\n' "$DB_OWNER_ROLE"
    if [ "$REMOTE_WOL_058_STATE" = "READY_FROM_DB056" ]; then
      sed '/^BEGIN;$/d;/^COMMIT;$/d' "$MIGRATION_057_WOL"
    fi
    if [ "$REMOTE_WOL_058_STATE" != "APPLIED" ]; then
      sed '/^BEGIN;$/d;/^COMMIT;$/d' "$MIGRATION_058_WOL"
    fi
    sed '/^BEGIN;$/d;/^COMMIT;$/d' "$MIGRATION_059"
    if [ "$REMOTE_PC_060_STATE" != "APPLIED" ]; then
      sed '/^BEGIN;$/d;/^COMMIT;$/d' "$MIGRATION_060"
    fi
    sed '/^BEGIN;$/d;/^COMMIT;$/d' "$MIGRATION_061"
    if [ "$PARTNER_062_STATE" != "APPLIED" ]; then
      sed '/^BEGIN;$/d;/^COMMIT;$/d' "$MIGRATION_062"
    fi
    printf '\nCOMMIT;\n'
  } | psql_admin -d "$DB_NAME" -v ON_ERROR_STOP=1

  POSTFLIGHT="$(psql_admin -d "$DB_NAME" -Atqc "
    SELECT
      obj_description(to_regprocedure('api.androiddb_v0_partner_public_register_client(text,text,text,text)')::oid,'pg_proc')
        ='STAR_DESK_PARTNER_PUBLIC_REFERRAL_REGISTRATION_059'
      AND has_function_privilege('stardesk_v0_runtime',
        'api.androiddb_v0_partner_public_register_client(text,text,text,text)','EXECUTE')
      AND obj_description(to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)')::oid,'pg_proc')
        ='STAR_DESK_COIN_LOT_CONTINUITY_061'
      AND position('v_cursor:=v_cursor+' IN pg_get_functiondef(
        'private.androiddb_v0_coin_projected_end_at(uuid)'::regprocedure))>0
      AND position('v_left:=v_left-v_taken;' IN pg_get_functiondef(
        'private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamp with time zone)'::regprocedure))>0
      AND position('REMOTE_WOL_MULTI_PC_058' IN pg_get_functiondef(
        'api.androiddb_v0_remote_wol_power_on(text,uuid,text)'::regprocedure))>0
      AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(
        'private.androiddb_v0_remote_wol_sync_request(uuid)'::regprocedure))>0
      AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(
        'api.androiddb_v0_remote_wol_power_status(text,uuid)'::regprocedure))>0
      AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(
        'api.androiddb_v0_admin_wol_enqueue(text,uuid)'::regprocedure))>0
      AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(
        'api.androiddb_v0_wol_relay_poll(text)'::regprocedure))>0
      AND position('REMOTE_WOL_QUEUE_057' IN pg_get_functiondef(
        'api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)'::regprocedure))>0
      AND position('JOIN LATERAL (' IN pg_get_functiondef(
        'api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0
      AND position('AND ad.revoked_at IS NULL' IN pg_get_functiondef(
        'api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0
      AND position(\$q\$AND ad.status IS DISTINCT FROM 'revoked'\$q\$ IN pg_get_functiondef(
        'api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0
      AND position('LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id' IN pg_get_functiondef(
        'api.androiddb_v0_remote_dashboard(text)'::regprocedure))=0
      AND position('ON pc.enabled IS TRUE' IN pg_get_functiondef(
        'api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0
      AND position('public_session_estimate' IN pg_get_functiondef(
        'api.androiddb_v0_remote_dashboard(text)'::regprocedure))>0
      AND to_regprocedure('api.androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric)') IS NOT NULL
      AND position('PARTNER_COMMISSION_RATE_062' IN coalesce(obj_description(
        to_regprocedure('private.androiddb_v0_partner_commission_on_topup()')::oid,'pg_proc'),''))>0
      AND position('topup_volume_rp' IN pg_get_functiondef(
        'api.androiddb_v0_partner_context(text)'::regprocedure))=0
      AND (SELECT schema_version||'|'||source_ref
           FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE)
           ='androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056'
  ")"
  [ "$POSTFLIGHT" = "t" ] || die "DB postflight gagal. Backup dipertahankan: $DB_BACKUP"
  log "DB058 Remote WoL + DB059 + DB060 PC inventory + DB061 FIFO + DB062 Partner POSTFLIGHT PASS. Backup: $DB_BACKUP"
  log "API belum direstart. Jalankan --audit ulang; aktivasi API hanya saat CONNECTED/REQUESTED/STOP semuanya 0."
  exit 0
fi

if [ "$MODE" = "--activate-api" ]; then
  require_idle
  [ "$EXISTING_059" = "STAR_DESK_PARTNER_PUBLIC_REFERRAL_REGISTRATION_059" ] || die "DB059 belum terpasang/postflight."
  [ "$EXISTING_061" = "STAR_DESK_COIN_LOT_CONTINUITY_061" ] || die "DB061 belum terpasang/postflight."
  [ "$REMOTE_PC_060_STATE" = "APPLIED" ] || die "DB060 Remote PC inventory belum terpasang/postflight."
  [ "$PARTNER_062_STATE" = "APPLIED" ] || die "DB062 Partner rate/privacy belum terpasang/postflight."
  NEW_API="$TMP_DIR/server.mjs"
  download_pinned "backend/android-db/server/server.mjs" "$API_BLOB" "$NEW_API"
  grep -q "androiddb_v0_admin_delete_rental:" "$NEW_API" || die "RPC Admin archive hilang dari API gabungan."
  grep -q "androiddb_v0_partner_public_register_client:" "$NEW_API" || die "RPC Partner public register hilang dari API gabungan."
  grep -q "androiddb_v0_admin_partner_set_commission_rate:" "$NEW_API" || die "RPC Admin set commission rate DB062 hilang dari API gabungan."
  node --check "$NEW_API" || die "Syntax API gabungan tidak valid."
  API_NEW_SHA="$(git_blob_sha "$NEW_API")"
  [ "$API_NEW_SHA" = "$API_BLOB" ] || die "Checksum API gabungan berubah dari pin."

  # Preserve custom API only when each required RPC mapping is byte-identical
  # to the reviewed pinned source. Any difference fails closed.
  if [ "$API_SOURCE_MODE" = "PRESERVE_CUSTOM" ]; then
    node --check "$API_FILE" || die "Syntax API custom lokal gagal; tidak restart."
    assert_custom_api_routes_match_pinned
    API_ACTIVATION_MODE="PRESERVE_CUSTOM"
  else
    API_ACTIVATION_MODE="INSTALL_PINNED"
  fi

  mkdir -p "$BACKUP_DIR"
  API_BACKUP="$BACKUP_DIR/server.mjs.before-db-unified-058-062.$STAMP"
  cp -p "$API_FILE" "$API_BACKUP"
  chmod 600 "$API_BACKUP"

  if [ "$API_ACTIVATION_MODE" = "INSTALL_PINNED" ]; then
    cp "$NEW_API" "$API_FILE.new"
    chmod 600 "$API_FILE.new"
    mv -f "$API_FILE.new" "$API_FILE"
    node --check "$API_FILE" || {
      cp "$API_BACKUP" "$API_FILE"
      die "Syntax API gagal; file lama dipulihkan."
    }
    log "API canonical dipasang dari source yang dipin."
  else
    log "API custom lokal dipertahankan utuh; 3 mapping RPC wajib cocok persis dengan source yang dipin."
  fi

  log "Memulai ulang hanya $SERVICE_NAME untuk memuat allowlist RPC DB059/Admin DB058..."
  "$PREFIX/bin/sv" restart "$SERVICE_NAME"
  if ! wait_health >/dev/null; then
    if [ "$API_ACTIVATION_MODE" = "INSTALL_PINNED" ]; then
      log "Health gagal; memulihkan file API sebelumnya dan restart hanya API."
      cp "$API_BACKUP" "$API_FILE"
      "$PREFIX/bin/sv" restart "$SERVICE_NAME" || true
      wait_health >/dev/null || true
      die "Aktivasi gagal. API source lama dipulihkan dari $API_BACKUP."
    fi
    die "Health gagal sesudah restart API custom. File API tidak diubah; backup: $API_BACKUP."
  fi

  FINAL_SHA="$(git_blob_sha "$API_FILE")"
  if [ "$API_ACTIVATION_MODE" = "INSTALL_PINNED" ]; then
    [ "$FINAL_SHA" = "$API_BLOB" ] || die "API hidup tetapi checksum final tidak sesuai; periksa backup $API_BACKUP."
  else
    [ "$FINAL_SHA" = "$API_LOCAL_SHA" ] || die "API custom berubah selama aktivasi; backup: $API_BACKUP."
    assert_custom_api_routes_match_pinned
  fi
  log "API aktif dan health PASS. mode=$API_ACTIVATION_MODE sha=$FINAL_SHA"
  log "Backup API: $API_BACKUP"
  log "Tidak ada restart PostgreSQL, Agent, Relay/WoL atau legacy API 8788."
  exit 0
fi
