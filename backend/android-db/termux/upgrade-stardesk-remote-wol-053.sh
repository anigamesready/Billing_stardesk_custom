#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
umask 077

TAG="[STAR-DESK-REMOTE-WOL-053]"
log(){ printf '%s %s\n' "$TAG" "$*"; }
die(){ printf '%s STOP: %s\n' "$TAG" "$*" >&2; exit 1; }
psql_admin(){ psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -v ON_ERROR_STOP=1 "$@"; }

[ -n "${PREFIX:-}" ] && [ -x "$PREFIX/bin/pkg" ] || die "Khusus Termux."
[ -r /dev/tty ] || die "Jalankan dari Termux interaktif."
BUNDLE_SOURCE_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
BUNDLE_PACKAGE_ROOT="$(cd "$BUNDLE_SOURCE_ROOT/.." && pwd)"
MANIFEST="$BUNDLE_PACKAGE_ROOT/SHA256SUMS.txt"

DB_NAME="stardesk_custom_v0"
DB_PORT="5432"
API_PORT="8789"
DB_OWNER_ROLE="stardesk_v0_owner"
RUNTIME_ROLE="stardesk_v0_runtime"
API_DB_USER="stardesk_v0_login"
SERVICE_NAME="stardesk-custom-v0-api"
APP_DIR="$HOME/ani-games-stardesk-custom-v0"
API_DIR="$APP_DIR/server"
ENV_FILE="$API_DIR/.env"
SERVICE_DIR="$PREFIX/var/service/$SERVICE_NAME"
PGDATA="$PREFIX/var/lib/postgresql"
[ ! -f "$HOME/.postgres/postgresql.conf" ] || PGDATA="$HOME/.postgres"
OS_DB_USER="$(id -un)"
PG_ADMIN_USER=""
STAMP="$(date +%Y%m%d-%H%M%S)"
RUN_MODE="${1:-}"
case "$RUN_MODE" in
  ""|--apply|--resume-dry-run|--resume-051-053) ;;
  *) die "Mode tidak dikenal. Gunakan dry-run, --apply, --resume-dry-run, atau --resume-051-053." ;;
esac
RESUME_MODE=0
case "$RUN_MODE" in --resume-dry-run|--resume-051-053) RESUME_MODE=1 ;; esac
BACKUP_DIR="$APP_DIR/backups"
DB_BACKUP="$BACKUP_DIR/stardesk_custom_v0-before-remote-wol-053-$STAMP.dump"
SERVER_BACKUP="$BACKUP_DIR/server-files-before-remote-wol-053-$STAMP.tar.gz"
TMP_DIR="$(mktemp -d "$PREFIX/tmp/remote-wol-053.XXXXXX")"
ROLLBACK_ENABLED=0
DB_MIGRATIONS_STARTED=0
SERVER_CHANGED=0
API_STOPPED=0

cleanup(){ [ ! -d "$TMP_DIR" ] || rm -rf -- "$TMP_DIR"; }

restore_database_backup_safely(){
  local recovery_db="${DB_NAME}_recovery_${STAMP}"
  local failed_db="${DB_NAME}_failed_${STAMP}"
  local db_props db_encoding db_collate db_ctype db_tablespace
  local restored_meta restored_coin required_relations connections

  [ -s "$DB_BACKUP" ] || { log "Backup database tidak ditemukan untuk pemulihan."; return 1; }
  [ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname IN ('$recovery_db','$failed_db')")" = "0" ] || {
    log "Nama database recovery/quarantine sudah dipakai; pemulihan dibatalkan."
    return 1
  }

  db_props="$(psql_admin -d postgres -Atqc "SELECT pg_encoding_to_char(encoding)||'|'||datcollate||'|'||datctype||'|'||(SELECT spcname FROM pg_tablespace WHERE oid=dattablespace) FROM pg_database WHERE datname='$DB_NAME'")"
  [ -n "$db_props" ] || { log "Properti database produksi tidak dapat dibaca."; return 1; }
  IFS='|' read -r db_encoding db_collate db_ctype db_tablespace <<< "$db_props"

  log "Memulihkan backup ke database staging $recovery_db (tanpa --clean)..."
  psql_admin -d postgres \
    -v recovery_db="$recovery_db" \
    -v owner_role="$DB_OWNER_ROLE" \
    -v db_encoding="$db_encoding" \
    -v db_collate="$db_collate" \
    -v db_ctype="$db_ctype" \
    -v db_tablespace="$db_tablespace" <<'SQL'
CREATE DATABASE :"recovery_db"
  OWNER :"owner_role"
  TEMPLATE template0
  ENCODING :'db_encoding'
  LC_COLLATE :'db_collate'
  LC_CTYPE :'db_ctype'
  TABLESPACE :"db_tablespace";
SQL

  pg_restore -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" \
    --exit-on-error -d "$recovery_db" "$DB_BACKUP"

  restored_meta="$(psql_admin -d "$recovery_db" -Atqc "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
  [ "$restored_meta" = "$META" ] || {
    log "Metadata hasil restore tidak cocok dengan baseline. Database staging dipertahankan: $recovery_db"
    return 1
  }

  restored_coin="$(psql_admin -d "$recovery_db" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")"
  [ "$restored_coin" = "1|10" ] || {
    log "Konfigurasi Coin hasil restore tidak cocok. Database staging dipertahankan: $recovery_db"
    return 1
  }

  required_relations="$(psql_admin -d "$recovery_db" -Atqc "SELECT count(*)=6 FROM unnest(ARRAY['public.organizations','androiddb_v0.rental_pcs','androiddb_v0.agent_devices','androiddb_v0.coin_wallets','androiddb_v0.coin_lots','androiddb_v0.coin_rental_sessions']) AS x(name) WHERE to_regclass(name) IS NOT NULL")"
  [ "$required_relations" = "t" ] || {
    log "Relasi inti hasil restore tidak lengkap. Database staging dipertahankan: $recovery_db"
    return 1
  }

  connections="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_stat_activity WHERE datname='$DB_NAME' AND pid<>pg_backend_pid()")"
  [ "$connections" = "0" ] || {
    log "Database produksi masih memiliki koneksi; staging dipertahankan dan pergantian dibatalkan."
    return 1
  }

  log "Restore staging lolos verifikasi. Mengarantina database gagal menjadi $failed_db..."
  psql_admin -d postgres -v target_db="$DB_NAME" -v failed_db="$failed_db" <<'SQL'
ALTER DATABASE :"target_db" WITH ALLOW_CONNECTIONS false;
ALTER DATABASE :"target_db" RENAME TO :"failed_db";
SQL

  if ! psql_admin -d postgres \
      -v recovery_db="$recovery_db" \
      -v target_db="$DB_NAME" \
      -v failed_db="$failed_db" \
      -v login_role="$API_DB_USER" \
      -v runtime_role="$RUNTIME_ROLE" <<'SQL'
ALTER DATABASE :"recovery_db" RENAME TO :"target_db";
GRANT CONNECT ON DATABASE :"target_db" TO :"login_role";
GRANT CONNECT ON DATABASE :"target_db" TO :"runtime_role";
SQL
  then
    log "Pergantian staging gagal; mencoba mengembalikan nama database produksi lama."
    psql_admin -d postgres -v target_db="$DB_NAME" -v failed_db="$failed_db" <<'SQL' || true
ALTER DATABASE :"failed_db" RENAME TO :"target_db";
ALTER DATABASE :"target_db" WITH ALLOW_CONNECTIONS true;
SQL
    return 1
  fi

  log "Pemulihan database berhasil. DB gagal disimpan tanpa dihapus: $failed_db"
  return 0
}

rollback(){
  local original=$?
  local RECOVERY_OK=1
  trap - EXIT INT TERM
  if [ "$ROLLBACK_ENABLED" = "1" ]; then
    log "GAGAL. Memulihkan database dan/atau file API dari backup terverifikasi..."
    if [ "$DB_MIGRATIONS_STARTED" = "1" ] && [ -s "$DB_BACKUP" ]; then
      if ! restore_database_backup_safely; then
        RECOVERY_OK=0
        log "KRITIS: DB belum dipulihkan. API sengaja tidak akan dinyalakan ke database parsial."
      fi
    fi
    if [ "$SERVER_CHANGED" = "1" ] && [ -s "$SERVER_BACKUP" ]; then
      if ! tar -xzf "$SERVER_BACKUP" -C "$APP_DIR"; then
        RECOVERY_OK=0
        log "KRITIS: pemulihan file API gagal. API akan dibiarkan down."
      else
        # Remove only updater-owned staging files left by interrupted/failed attempts.
        rm -f "$API_DIR/server.mjs.new" "$API_DIR/agent-event-rate-limit.mjs.new" \
          "$API_DIR/server.mjs.new.mjs" "$API_DIR/agent-event-rate-limit.mjs.new.mjs"
      fi
    fi
    log "Backup DB: $DB_BACKUP"
    log "Backup API: $SERVER_BACKUP"
  fi
  if [ "$API_STOPPED" = "1" ]; then
    export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
    if [ "$RECOVERY_OK" = "1" ]; then
      if "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then
        "$PREFIX/bin/sv" restart "$SERVICE_NAME" >/dev/null 2>&1 || log "PERINGATAN: API StarDesk belum berhasil dimuat ulang."
      else
        "$PREFIX/bin/sv" up "$SERVICE_NAME" >/dev/null 2>&1 || log "PERINGATAN: API StarDesk belum berhasil di-start ulang."
      fi
    else
      log "API sengaja dibiarkan down sampai database/file dipulihkan dan diverifikasi."
    fi
  fi
  cleanup
  exit "$original"
}
trap rollback EXIT INT TERM

for bin in psql pg_isready pg_dump pg_restore node curl sha256sum sha1sum sv grep date mkdir cp tar readlink awk wc tr cmp sleep seq; do
  command -v "$bin" >/dev/null 2>&1 || die "$bin belum tersedia. Script tidak memasang/memperbarui paket."
done
[ -s "$MANIFEST" ] || die "SHA256SUMS.txt paket tidak ditemukan. Jangan jalankan paket yang tidak utuh."

verify_bundle_file(){
  local rel="$1"
  (cd "$BUNDLE_PACKAGE_ROOT" && grep -F "  $rel" "$MANIFEST" | sha256sum -c - >/dev/null) || die "SHA256 paket tidak cocok/entri tidak ada: $rel"
}
MIGRATIONS=(
  045_remote_public_pc_session_estimate.sql
  045_partner_remote_public_pc_session_estimate.sql
  046_owner_pro_pc_revenue_claims.sql
  047_coin_meter_total_lots_fifo_projection.sql
  048_agent_pulse_request_batch.sql
  049_androiddb_v0_wol_multirelay.sql
  050_agent_sleep_command.sql
  051_agent_hibernate_auto_power_policy.sql
  052_remote_client_wol_power_on.sql
  053_partner_first_five_topups_turnover.sql
)
for file in "${MIGRATIONS[@]}"; do
  verify_bundle_file "source/backend/android-db/migrations/$file"
  [ -s "$BUNDLE_SOURCE_ROOT/backend/android-db/migrations/$file" ] || die "Migrasi hilang: $file"
done
verify_bundle_file "source/backend/android-db/server/server.mjs"
verify_bundle_file "source/backend/android-db/server/agent-event-rate-limit.mjs"
node --check "$BUNDLE_SOURCE_ROOT/backend/android-db/server/server.mjs"
node --check "$BUNDLE_SOURCE_ROOT/backend/android-db/server/agent-event-rate-limit.mjs"

[ -f "$PGDATA/PG_VERSION" ] || die "Cluster PostgreSQL Termux tidak ditemukan."
pg_isready -h "$PREFIX/tmp" -p "$DB_PORT" >/dev/null 2>&1 || die "PostgreSQL yang sudah berjalan tidak siap. Script tidak akan menyalakan/restart PostgreSQL."
[ -d "$SERVICE_DIR" ] || die "Service $SERVICE_NAME tidak ditemukan."
[ -s "$ENV_FILE" ] && [ -s "$API_DIR/server.mjs" ] || die "API StarDesk Custom tidak lengkap."
[ "$(grep -c '^PORT=' "$ENV_FILE" || true)" = "1" ] || die ".env harus memiliki tepat satu PORT."
grep -qx "PORT=$API_PORT" "$ENV_FILE" || die "Port API bukan $API_PORT."
export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
"$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:' || die "Service API StarDesk Custom harus sedang berjalan."

DB_URL_OK="$(node --input-type=module - "$ENV_FILE" "$DB_NAME" "$API_DB_USER" <<'NODE'
import { readFileSync } from "node:fs";
const [envPath, expectedDb, expectedUser] = process.argv.slice(2);
const entries = readFileSync(envPath,"utf8").split(/\r?\n/).filter(x => /^\s*(?:export\s+)?DATABASE_URL\s*=/.test(x));
if (entries.length !== 1) process.exit(2);
const raw = entries[0].replace(/^\s*(?:export\s+)?DATABASE_URL\s*=/,"").trim().replace(/^(['"])(.*)\1$/,"$2");
try {
 const u = new URL(raw);
  const db = decodeURIComponent(u.pathname.startsWith("/") ? u.pathname.slice(1) : u.pathname);
 const host = u.hostname.toLowerCase();
 process.stdout.write(db===expectedDb && decodeURIComponent(u.username)===expectedUser &&
   ["127.0.0.1","localhost","::1"].includes(host) && (!u.port || u.port==="5432") ? "t":"f");
} catch { process.stdout.write("f"); }
NODE
)" || die "DATABASE_URL lokal tidak dapat diverifikasi."
[ "$DB_URL_OK" = "t" ] || die "DATABASE_URL bukan login lokal stardesk_v0_login ke stardesk_custom_v0."

EXPECTED_PGDATA="$(readlink -f "$PGDATA")"
[ -n "$EXPECTED_PGDATA" ] || die "PGDATA Termux tidak dapat dipastikan."
for candidate in "$OS_DB_USER" postgres; do
  if psql -X -h "$PREFIX/tmp" -p "$DB_PORT" -U "$candidate" -d postgres -Atqc "SELECT rolsuper FROM pg_roles WHERE rolname=current_user" 2>/dev/null | grep -qx t; then
    PG_ADMIN_USER="$candidate"; break
  fi
done
[ -n "$PG_ADMIN_USER" ] || die "Superuser PostgreSQL lokal tidak ditemukan."
ACTUAL_PGDATA="$(readlink -f "$(psql_admin -d postgres -Atqc 'SHOW data_directory')")"
[ "$EXPECTED_PGDATA" = "$ACTUAL_PGDATA" ] || die "Cluster PostgreSQL aktif berbeda dari PGDATA Termux."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")" = "1" ] || die "Database target $DB_NAME tidak ditemukan."
[ "$(psql_admin -d postgres -Atqc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$DB_NAME'")" = "$DB_OWNER_ROLE" ] || die "Owner database target tidak cocok."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$RUNTIME_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role runtime tidak cocok."
[ "$(psql_admin -d postgres -Atqc "SELECT CASE WHEN rolcanlogin AND rolinherit AND NOT rolsuper THEN 1 ELSE 0 END FROM pg_roles WHERE rolname='$API_DB_USER'")" = "1" ] || die "Role API login tidak cocok."

META="$(psql_admin -d "$DB_NAME" -Atqc "SELECT schema_version||'|'||source_ref||'|'||runtime_role||'|'||api_login_role FROM private.stardesk_custom_install_meta WHERE singleton IS TRUE")"
if [ "$RESUME_MODE" = "1" ]; then
  [ "$META" = "androiddb_v0_048_agent_pulse_request_batch|AGENT_PULSE_REQUEST_BATCH_048|$RUNTIME_ROLE|$API_DB_USER" ] || die "Resume hanya menerima baseline DB048 belum DB052/053. Ditemukan: $META"

  OWNER_TABLES_OK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*)=5 FROM pg_class WHERE relnamespace='androiddb_v0'::regnamespace AND relkind='r' AND relname=ANY(ARRAY['owner_pc_assignments','owner_fee_policies','owner_pc_revenue_ledger','owner_claim_requests','owner_audit_events']) AND pg_get_userbyid(relowner)='$DB_OWNER_ROLE'")"
  [ "$OWNER_TABLES_OK" = "t" ] || die "Resume ditolak: lima tabel Owner Pro belum lengkap/ownership belum benar."

  OWNER_FUNCTIONS_OK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*)=15 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE (n.nspname,p.proname) IN (('private','androiddb_v0_require_owner_partner'),('private','androiddb_v0_owner_revenue_on_billing_event'),('api','androiddb_v0_owner_context'),('api','androiddb_v0_owner_pc_list'),('api','androiddb_v0_owner_active_sessions'),('api','androiddb_v0_owner_reports'),('api','androiddb_v0_owner_history'),('api','androiddb_v0_owner_claim_create'),('api','androiddb_v0_admin_owner_directory'),('api','androiddb_v0_admin_owner_fee_get'),('api','androiddb_v0_admin_owner_fee_set'),('api','androiddb_v0_admin_owner_assign_pc'),('api','androiddb_v0_admin_owner_unassign_pc'),('api','androiddb_v0_admin_owner_claims'),('api','androiddb_v0_admin_owner_claim_action')) AND pg_get_userbyid(p.proowner)='$DB_OWNER_ROLE'")"
  [ "$OWNER_FUNCTIONS_OK" = "t" ] || die "Resume ditolak: 15 fungsi Owner Pro belum lengkap/ownership belum benar."

  WOL_TABLES_OK="$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*)=5 FROM pg_class WHERE relnamespace='androiddb_v0'::regnamespace AND relkind='r' AND relname=ANY(ARRAY['wol_relays','wol_relay_enrollments','wol_relay_pair_codes','wol_relay_commands','wol_relay_binding_events']) AND pg_get_userbyid(relowner)='$DB_OWNER_ROLE'")"
  [ "$WOL_TABLES_OK" = "t" ] || die "Resume ditolak: struktur/ownership WoL Multi-Relay DB049 belum lengkap."

  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NOT NULL AND to_regprocedure('api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)') IS NOT NULL")" = "t" ] || die "Resume ditolak: helper DB047 atau RPC Agent Pulse DB048 tidak ditemukan."

  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('androiddb_v0.remote_wol_power_requests') IS NULL AND to_regclass('androiddb_v0.remote_wol_power_audit_events') IS NULL")" = "t" ] || die "Resume ditolak: objek Remote WoL DB052 sudah ada; perlu audit lanjutan."

  REMOTE_052_DEPS="$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regprocedure('private.androiddb_v0_get_client(text)') IS NOT NULL AND to_regprocedure('private.androiddb_v0_expire_wallet(uuid)') IS NOT NULL AND to_regprocedure('api.androiddb_v0_wol_relay_ack(text,uuid,text,jsonb)') IS NOT NULL AND to_regclass('androiddb_v0.rental_accounts') IS NOT NULL AND to_regclass('androiddb_v0.client_sessions') IS NOT NULL")"
  [ "$REMOTE_052_DEPS" = "t" ] || die "Resume ditolak: dependensi Remote WoL DB052 belum lengkap."

  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE') AND has_function_privilege('$API_DB_USER','api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE') AND has_function_privilege('$RUNTIME_ROLE','api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE') AND has_function_privilege('$API_DB_USER','api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')")" = "t" ] || die "Resume ditolak: ACL RPC Agent yang lama tidak lengkap."

  PARTNER_053_ANCHORS="$(psql_admin -d "$DB_NAME" -Atq <<'SQL'
SELECT
  position($needle$SELECT count(DISTINCT m.rental_account_id),
         coalesce(sum(o.amount_rupiah),0)
    INTO v_paying,v_topup_volume
  FROM androiddb_v0.partner_member_attributions m
  JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
  WHERE m.partner_org_id=a.org_id AND o.payment_method='qris_static' AND o.status='approved';$needle$
    IN pg_get_functiondef('api.androiddb_v0_partner_context(text)'::regprocedure))>0
AND
  position($needle$SELECT coalesce(sum(o.amount_rupiah),0) INTO v_topups
  FROM androiddb_v0.partner_member_attributions m
  JOIN androiddb_v0.coin_topup_orders o ON o.rental_account_id=m.rental_account_id
  WHERE m.owner_org_id=a.org_id AND o.payment_method='qris_static' AND o.status='approved'
    AND o.approved_at>=v_from AND o.approved_at<v_to+interval '1 microsecond';$needle$
    IN pg_get_functiondef('api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)'::regprocedure))>0
AND to_regclass('androiddb_v0.partner_member_attributions') IS NOT NULL
AND to_regclass('androiddb_v0.coin_topup_orders') IS NOT NULL;
SQL
)"
  [ "$PARTNER_053_ANCHORS" = "t" ] || die "Resume ditolak: fungsi Partner 053 tidak cocok dengan anchor rilis; API tetap berjalan."

  AGENT_050_STATE="$(psql_admin -d "$DB_NAME" -Atqc "WITH f AS (SELECT pg_get_constraintdef(c.oid) AS ck, pg_get_functiondef('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure) AS enq, pg_get_functiondef('api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure) AS hb FROM pg_constraint c WHERE c.conrelid='androiddb_v0.agent_commands'::regclass AND c.conname='androiddb_v0_agent_commands_command_check' AND c.contype='c') SELECT CASE WHEN ck ILIKE '%sleep%' AND ck ILIKE '%hibernate%' AND ck ILIKE '%power_policy%' AND position('sleep' IN enq)>0 AND position('hibernate' IN enq)=0 AND position('power_policy' IN enq)=0 AND position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN enq)>0 AND position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN enq)>0 AND position('remote_play.sessions' IN hb)>0 THEN 't' ELSE 'f' END FROM f")"
  [ "$AGENT_050_STATE" = "t" ] || die "Resume ditolak: keadaan Agent 050/051 bukan kombinasi DB050 yang telah diaudit."

  log "Mode RESUME: DB046-050 terdeteksi; hanya DB051-053 yang akan diterapkan."
else
  case "$META" in
    "androiddb_v0_044_admin_daily_rental_pc_schedule|ADMIN_DAILY_RENTAL_PC_SCHEDULE_044|$RUNTIME_ROLE|$API_DB_USER"|"androiddb_v0_044_admin_daily_rental_pc_schedule|REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045|$RUNTIME_ROLE|$API_DB_USER") ;;
    *) die "Baseline harus DB044/045 pra-rilis. Database parsial/terpasang ulang wajib diaudit. Untuk kondisi DB048 yang telah diaudit, gunakan --resume-dry-run. Ditemukan: $META" ;;
  esac
fi
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT coin_scale||'|'||coin_price_rupiah FROM androiddb_v0.coin_unit_config WHERE singleton IS TRUE")" = "1|10" ] || die "Kurs wajib 1 Coin = Rp10."
for rel in androiddb_v0.rental_pcs androiddb_v0.agent_devices androiddb_v0.coin_wallets androiddb_v0.coin_lots androiddb_v0.coin_rental_sessions remote_play.sessions; do
  [ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT to_regclass('$rel') IS NOT NULL")" = "t" ] || die "Relasi wajib hilang: $rel"
done
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')")" = "0" ] || die "Masih ada sesi Coin aktif. Tidak ada perubahan dilakukan."
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM remote_play.sessions WHERE status IN ('starting','active') AND settled_at IS NULL")" = "0" ] || die "Masih ada sesi Remote Play aktif. Tidak ada perubahan dilakukan."
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.agent_devices WHERE coalesce(stardesk_session_active,false) OR coalesce(stardesk_session_state,'unknown')='active'")" = "0" ] || die "Masih ada sesi StarDesk aktif. Tidak ada perubahan dilakukan."
[ "$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_roles WHERE rolname='$DB_OWNER_ROLE' AND NOT rolsuper AND NOT rolcanlogin")" = "1" ] || die "Role owner tidak sesuai."

log "Target lolos preflight: database khusus StarDesk, API loopback:8789, service $SERVICE_NAME."
log "Baseline wajib DB044/045 dengan coin_scale=1 dan coin_price_rupiah=10."
log "Tidak menjalankan migrasi DB034/DB036 atau konversi ulang Coin; tidak menyentuh Worker/secret Cloudflare, Relay pairing, Agent pairing, PostgreSQL service atau legacy Billing/port 8788."
if [ "$RESUME_MODE" = "1" ]; then
  log "Migrasi mode RESUME: 051_agent_hibernate_auto_power_policy.sql 052_remote_client_wol_power_on.sql 053_partner_first_five_topups_turnover.sql"
else
  log "Migrasi mode BASELINE: ${MIGRATIONS[*]}"
fi
if [ "$RUN_MODE" != "--apply" ] && [ "$RUN_MODE" != "--resume-051-053" ]; then
  log "DRY-RUN SELESAI. Tidak ada database/file/service diubah."
  exit 0
fi
if [ "$RESUME_MODE" = "1" ]; then
  EXPECTED_CONFIRM="RESUME-STAR-DESK-051-053"
  CONFIRM_PROMPT="Ketik RESUME-STAR-DESK-051-053 untuk backup live DB048 dan menerapkan DB051-053: "
else
  EXPECTED_CONFIRM="APPLY-STAR-DESK-053"
  CONFIRM_PROMPT="Ketik APPLY-STAR-DESK-053 untuk membuat backup dan menerapkan rilis: "
fi

if [ "${STAR_DESK_CONFIRM:-}" = "$EXPECTED_CONFIRM" ]; then
  log "Konfirmasi eksplisit diterima dari STAR_DESK_CONFIRM."
else
  printf '%s' "$CONFIRM_PROMPT" > /dev/tty
  read -r CONFIRM < /dev/tty
  [ "$CONFIRM" = "$EXPECTED_CONFIRM" ] || die "Konfirmasi tidak cocok; tidak ada perubahan."
fi

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
log "Menghentikan sementara hanya service API StarDesk agar tidak ada write saat migrasi. PostgreSQL tetap hidup."
"$PREFIX/bin/sv" down "$SERVICE_NAME" >/dev/null 2>&1 || die "Tidak dapat menghentikan service API StarDesk."
API_STOPPED=1
API_DOWN=0
for attempt in $(seq 1 30); do
  if "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^down:'; then API_DOWN=1; break; fi
  sleep 1
done
[ "$API_DOWN" = "1" ] || die "API tidak mencapai status down; migrasi dibatalkan."
OPEN_DB_CONNECTIONS="$(psql_admin -d postgres -Atqc "SELECT count(*) FROM pg_stat_activity WHERE datname='$DB_NAME' AND pid<>pg_backend_pid()")"
[ "$OPEN_DB_CONNECTIONS" = "0" ] || die "Masih ada koneksi ke $DB_NAME setelah API dihentikan; tidak akan memutus koneksi pihak lain."
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.coin_rental_sessions WHERE status IN ('requested','connected')")" = "0" ] || die "Sesi Coin aktif terdeteksi setelah API dihentikan."
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM remote_play.sessions WHERE status IN ('starting','active') AND settled_at IS NULL")" = "0" ] || die "Sesi Remote Play aktif terdeteksi setelah API dihentikan."
[ "$(psql_admin -d "$DB_NAME" -Atqc "SELECT count(*) FROM androiddb_v0.agent_devices WHERE coalesce(stardesk_session_active,false) OR coalesce(stardesk_session_state,'unknown')='active'")" = "0" ] || die "Sesi StarDesk aktif terdeteksi setelah API dihentikan."

log "Membuat backup PostgreSQL custom format sebelum DDL..."
pg_dump -h "$PREFIX/tmp" -p "$DB_PORT" -U "$PG_ADMIN_USER" -Fc -d "$DB_NAME" -f "$DB_BACKUP"
[ -s "$DB_BACKUP" ] || die "Backup database kosong."
pg_restore -l "$DB_BACKUP" >/dev/null || die "Backup PostgreSQL tidak dapat dibaca."
tar -czf "$SERVER_BACKUP" -C "$APP_DIR" server
[ -s "$SERVER_BACKUP" ] || die "Backup source API gagal."
ROLLBACK_ENABLED=1

apply_sql(){
  local file="$1"
  log "Menerapkan $file ke $DB_NAME..."
  {
    printf "SET lock_timeout='10s';\n"
    printf "SET statement_timeout='20min';\n"
    printf "SET ROLE %s;\n" "$DB_OWNER_ROLE"
    cat "$BUNDLE_SOURCE_ROOT/backend/android-db/migrations/$file"
  } | psql_admin -d "$DB_NAME"
}
DB_MIGRATIONS_STARTED=1
if [ "$RESUME_MODE" = "1" ]; then
  apply_sql "051_agent_hibernate_auto_power_policy.sql"
  apply_sql "052_remote_client_wol_power_on.sql"
  apply_sql "053_partner_first_five_topups_turnover.sql"
else
  CURRENT_SOURCE="$(printf '%s' "$META" | cut -d'|' -f2)"
  if [ "$CURRENT_SOURCE" = "ADMIN_DAILY_RENTAL_PC_SCHEDULE_044" ]; then
    apply_sql "045_remote_public_pc_session_estimate.sql"
    apply_sql "045_partner_remote_public_pc_session_estimate.sql"
  fi
  apply_sql "046_owner_pro_pc_revenue_claims.sql"
  apply_sql "047_coin_meter_total_lots_fifo_projection.sql"
  apply_sql "048_agent_pulse_request_batch.sql"
  apply_sql "049_androiddb_v0_wol_multirelay.sql"
  apply_sql "050_agent_sleep_command.sql"
  apply_sql "051_agent_hibernate_auto_power_policy.sql"
  apply_sql "052_remote_client_wol_power_on.sql"
  apply_sql "053_partner_first_five_topups_turnover.sql"
fi

log "Memverifikasi seluruh struktur/rpc Owner Pro, WoL, Remote Power On, Agent dan Partner sebelum API diganti..."
psql_admin -d "$DB_NAME" <<'SQL'
DO $release_053_postflight$
DECLARE
  v_marker text;
  v_coin text;
  v_ck text;
  v_enqueue text;
  v_heartbeat text;
  v_partner_context text;
  v_partner_reporting text;
  v_bad integer;
BEGIN
  SELECT schema_version||'|'||source_ref
    INTO v_marker
  FROM private.stardesk_custom_install_meta
  WHERE singleton IS TRUE;
  IF v_marker IS DISTINCT FROM
     'androiddb_v0_048_agent_pulse_request_batch|PARTNER_5_TOPUP_CAP_053' THEN
    RAISE EXCEPTION 'RELEASE_053_METADATA_POSTFLIGHT_FAILED: %',v_marker;
  END IF;

  SELECT coin_scale||'|'||coin_price_rupiah
    INTO v_coin
  FROM androiddb_v0.coin_unit_config
  WHERE singleton IS TRUE;
  IF v_coin IS DISTINCT FROM '1|10' THEN
    RAISE EXCEPTION 'RELEASE_053_COIN_CONFIGURATION_CHANGED: %',v_coin;
  END IF;

  SELECT count(*) INTO v_bad
  FROM (VALUES
    ('owner_pc_assignments'),('owner_fee_policies'),('owner_pc_revenue_ledger'),
    ('owner_claim_requests'),('owner_audit_events'),
    ('wol_relays'),('wol_relay_enrollments'),('wol_relay_pair_codes'),
    ('wol_relay_commands'),('wol_relay_binding_events'),
    ('remote_wol_power_requests'),('remote_wol_power_audit_events')
  ) AS required(name)
  LEFT JOIN pg_class c
    ON c.relnamespace='androiddb_v0'::regnamespace
   AND c.relname=required.name
   AND c.relkind IN ('r','p')
  WHERE c.oid IS NULL
     OR pg_get_userbyid(c.relowner)<>'stardesk_v0_owner'
     OR NOT c.relrowsecurity;
  IF v_bad<>0 THEN
    RAISE EXCEPTION 'RELEASE_053_TABLE_OWNERSHIP_OR_RLS_POSTFLIGHT_FAILED: %',v_bad;
  END IF;

  SELECT count(*) INTO v_bad
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE (n.nspname,p.proname) IN (
    ('private','androiddb_v0_require_owner_partner'),
    ('private','androiddb_v0_owner_revenue_on_billing_event'),
    ('api','androiddb_v0_owner_context'),
    ('api','androiddb_v0_owner_pc_list'),
    ('api','androiddb_v0_owner_active_sessions'),
    ('api','androiddb_v0_owner_reports'),
    ('api','androiddb_v0_owner_history'),
    ('api','androiddb_v0_owner_claim_create'),
    ('api','androiddb_v0_admin_owner_directory'),
    ('api','androiddb_v0_admin_owner_fee_get'),
    ('api','androiddb_v0_admin_owner_fee_set'),
    ('api','androiddb_v0_admin_owner_assign_pc'),
    ('api','androiddb_v0_admin_owner_unassign_pc'),
    ('api','androiddb_v0_admin_owner_claims'),
    ('api','androiddb_v0_admin_owner_claim_action')
  )
    AND pg_get_userbyid(p.proowner)='stardesk_v0_owner';
  IF v_bad<>15 THEN
    RAISE EXCEPTION 'RELEASE_053_OWNER_PRO_FUNCTION_OWNERSHIP_POSTFLIGHT_FAILED: %',v_bad;
  END IF;

  IF to_regprocedure('private.androiddb_v0_coin_projected_end_at(uuid)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_pulse(text,text,text,text,text,boolean,uuid,uuid)') IS NULL
     OR to_regprocedure('api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)') IS NULL
     OR to_regprocedure('api.androiddb_v0_agent_heartbeat(text,text,text,text,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_remote_wol_power_on(text,uuid,text)') IS NULL
     OR to_regprocedure('api.androiddb_v0_remote_wol_power_status(text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'RELEASE_053_REQUIRED_FUNCTION_POSTFLIGHT_FAILED';
  END IF;

  SELECT pg_get_constraintdef(oid) INTO v_ck
  FROM pg_constraint
  WHERE conrelid='androiddb_v0.agent_commands'::regclass
    AND conname='androiddb_v0_agent_commands_command_check'
    AND contype='c';
  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)'::regprocedure
  ) INTO v_enqueue;
  SELECT pg_get_functiondef(
    'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)'::regprocedure
  ) INTO v_heartbeat;

  IF v_ck IS NULL
     OR v_ck NOT ILIKE '%sleep%'
     OR v_ck NOT ILIKE '%hibernate%'
     OR v_ck NOT ILIKE '%power_policy%'
     OR position('hibernate' IN v_enqueue)=0
     OR position('power_policy' IN v_enqueue)=0
     OR position('sleep_after_minutes' IN v_enqueue)=0
     OR position('hibernate_after_minutes' IN v_enqueue)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_COIN_SESSION' IN v_enqueue)=0
     OR position('ANDROIDDB_V0_AGENT_ACTIVE_REMOTE_PLAY_SESSION' IN v_enqueue)=0
     OR position('power_guard' IN v_heartbeat)=0
     OR position('remote_play.sessions' IN v_heartbeat)=0 THEN
    RAISE EXCEPTION 'RELEASE_053_AGENT_POWER_GUARD_POSTFLIGHT_FAILED';
  END IF;

  SELECT pg_get_functiondef('api.androiddb_v0_partner_context(text)'::regprocedure)
    INTO v_partner_context;
  SELECT pg_get_functiondef(
    'api.androiddb_v0_admin_partner_reporting_summary(text,timestamp with time zone,timestamp with time zone)'::regprocedure
  ) INTO v_partner_reporting;
  IF position('ranked_partner_topups' IN v_partner_context)=0
     OR position('ranked_owner_partner_topups' IN v_partner_reporting)=0 THEN
    RAISE EXCEPTION 'RELEASE_053_PARTNER_TOPUP_CAP_POSTFLIGHT_FAILED';
  END IF;

  IF NOT has_function_privilege('stardesk_v0_runtime',
       'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login',
       'api.androiddb_v0_agent_heartbeat(text,text,text,text,text)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_runtime',
       'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE')
     OR NOT has_function_privilege('stardesk_v0_login',
       'api.androiddb_v0_admin_agent_enqueue_command(text,uuid,text,jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'RELEASE_053_AGENT_RPC_ACL_POSTFLIGHT_FAILED';
  END IF;
END;
$release_053_postflight$;
SQL

log "Memasang dua file API final; .env, node_modules, Worker, secret dan Relay tidak disentuh."
SERVER_CHANGED=1
SERVER_STAGE="$API_DIR/server.mjs.new.mjs"
AGENT_STAGE="$API_DIR/agent-event-rate-limit.mjs.new.mjs"
# Clear staging names from the failed pre-fix attempt; these are updater-owned paths.
rm -f "$API_DIR/server.mjs.new" "$API_DIR/agent-event-rate-limit.mjs.new" "$SERVER_STAGE" "$AGENT_STAGE"
cp "$BUNDLE_SOURCE_ROOT/backend/android-db/server/server.mjs" "$SERVER_STAGE"
cp "$BUNDLE_SOURCE_ROOT/backend/android-db/server/agent-event-rate-limit.mjs" "$AGENT_STAGE"
# Keep .mjs as the final extension so Node 26 can determine the module format.
node --check "$SERVER_STAGE"
node --check "$AGENT_STAGE"
mv "$SERVER_STAGE" "$API_DIR/server.mjs"
mv "$AGENT_STAGE" "$API_DIR/agent-event-rate-limit.mjs"

log "Menyalakan kembali hanya service API StarDesk: $SERVICE_NAME"
"$PREFIX/bin/sv" up "$SERVICE_NAME" >/dev/null 2>&1 || die "Gagal menyalakan API StarDesk; rollback akan dijalankan."
API_STARTED=0
for attempt in $(seq 1 30); do
  if "$PREFIX/bin/sv" status "$SERVICE_NAME" 2>&1 | grep -q '^run:'; then API_STARTED=1; break; fi
  sleep 1
done
[ "$API_STARTED" = "1" ] || die "API StarDesk belum berstatus run."

HEALTH_OK=0
for attempt in $(seq 1 30); do
  if curl --fail --silent --show-error --connect-timeout 2 --max-time 5 "http://127.0.0.1:$API_PORT/health" -o "$TMP_DIR/health.json"; then
    if node --input-type=module - "$TMP_DIR/health.json" <<'NODE'
import { readFileSync } from "node:fs";
const data = JSON.parse(readFileSync(process.argv[2],"utf8"));
if (data.api !== "online" || data.database !== "online" || data.ok === false) process.exit(1);
NODE
    then HEALTH_OK=1; break; fi
  fi
  sleep 1
done
[ "$HEALTH_OK" = "1" ] || die "Health lokal API/DB 8789 gagal; rollback DB dan file API akan dijalankan."

check_rpc_route(){
  local rpc="$1" response="$TMP_DIR/rpc-$rpc.json" code
  code="$(curl --silent --show-error --connect-timeout 2 --max-time 8 -o "$response" -w '%{http_code}' \
    -X POST -H 'content-type: application/json' --data '{}' \
    "http://127.0.0.1:$API_PORT/rest/v1/rpc/$rpc" 2>/dev/null || true)"
  [ "$code" = "401" ] && grep -q 'AUTH_REQUIRED' "$response" || die "RPC $rpc tidak lolos allowlist/auth preflight (HTTP $code)."
}
for rpc in \
  androiddb_v0_agent_pulse \
  androiddb_v0_owner_context \
  androiddb_v0_owner_pc_list \
  androiddb_v0_owner_active_sessions \
  androiddb_v0_owner_reports \
  androiddb_v0_owner_history \
  androiddb_v0_owner_claim_create \
  androiddb_v0_admin_owner_directory \
  androiddb_v0_admin_owner_fee_get \
  androiddb_v0_admin_owner_fee_set \
  androiddb_v0_admin_owner_assign_pc \
  androiddb_v0_admin_owner_unassign_pc \
  androiddb_v0_admin_owner_claims \
  androiddb_v0_admin_owner_claim_action \
  androiddb_v0_admin_wol_create_enrollment \
  androiddb_v0_admin_wol_relays \
  androiddb_v0_admin_wol_revoke \
  androiddb_v0_admin_wol_enqueue \
  androiddb_v0_admin_wol_command_status \
  androiddb_v0_agent_pair_wol_relay \
  androiddb_v0_agent_unpair_wol_relay \
  androiddb_v0_agent_wol_relay_status \
  androiddb_v0_agent_update_wol_network \
  androiddb_v0_remote_wol_power_on \
  androiddb_v0_remote_wol_power_status \
  androiddb_v0_partner_context; do
  check_rpc_route "$rpc"
done

check_http_route(){
  local path="$1" expected_code="$2" marker="$3"
  local response="$TMP_DIR/http-route-$RANDOM.json" code
  code="$(curl --silent --show-error --connect-timeout 2 --max-time 8 \
    -o "$response" -w '%{http_code}' -X POST \
    -H 'content-type: application/json' --data '{}' \
    "http://127.0.0.1:$API_PORT$path" 2>/dev/null || true)"
  [ "$code" = "$expected_code" ] && grep -q "$marker" "$response" || die "HTTP route $path tidak lolos pemeriksaan (HTTP $code)."
}
# Relay transport endpoints are intentionally not /rest/v1/rpc routes.
check_http_route "/device/wol/enroll" "400" "INVALID_WOL_RELAY_ENROLLMENT"
check_http_route "/device/wol/pair-code" "401" "WOL_RELAY_AUTH_REQUIRED"
check_http_route "/device/wol/revoke" "401" "WOL_RELAY_AUTH_REQUIRED"
check_http_route "/device/wol/heartbeat" "401" "WOL_RELAY_AUTH_REQUIRED"
check_http_route "/device/wol/poll" "401" "WOL_RELAY_AUTH_REQUIRED"
check_http_route "/device/wol/ack" "401" "WOL_RELAY_AUTH_REQUIRED"

log "Memeriksa Gateway Cloudflare hanya sebagai diagnostik; kegagalan WAN tidak membatalkan DB/API lokal."
GATEWAY_URL="https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/_ani_gateway/health"
if curl --fail --silent --show-error --connect-timeout 3 --max-time 8 "$GATEWAY_URL" -o "$TMP_DIR/gateway-health.json" 2>/dev/null; then
  log "Gateway health response diterima: $(tr -d '\n' < "$TMP_DIR/gateway-health.json" | cut -c1-600)"
else
  log "Gateway health tidak terjangkau dari jaringan Termux saat ini. DB/API lokal tetap lolos; ikuti runbook konektivitas sebelum memakai Remote/WoL."
fi

ROLLBACK_ENABLED=0
DB_MIGRATIONS_STARTED=0
API_STOPPED=0
log "BERHASIL. DB/API StarDesk Custom diperbarui. Backup dipertahankan:"
log "  DB: $DB_BACKUP"
log "  API: $SERVER_BACKUP"
log "Tidak ada deployment Cloudflare, perubahan secret, rotasi token atau perubahan pairing."
cleanup
trap - EXIT INT TERM
