#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
ROOT="$(cd "$(dirname "\${BASH_SOURCE[0]}")/../../../.." && pwd)"
MIGRATIONS="$ROOT/backend/android-db/migrations"
OPS="$ROOT/backend/android-db/deploy/owner-pro-046-047"
BACKUP_DIR="\${BACKUP_DIR:-/var/backups/ani-games-ready}"
DATABASE_URL="\${DATABASE_URL:-}"
if [[ -z "$DATABASE_URL" ]]; then
  echo "STOP: set DATABASE_URL in the environment; do not put credentials in this script." >&2
  exit 2
fi
for bin in psql pg_dump pg_restore sha256sum; do
  command -v "$bin" >/dev/null 2>&1 || { echo "STOP: missing required command: $bin" >&2; exit 2; }
done
for file in "$OPS/preflight.sql" "$OPS/postflight.sql" \
  "$MIGRATIONS/046_owner_pro_pc_revenue_claims.sql" \
  "$MIGRATIONS/047_coin_meter_total_lots_fifo_projection.sql"; do
  [[ -s "$file" ]] || { echo "STOP: required file missing: $file" >&2; exit 2; }
done
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP="$BACKUP_DIR/ani-games-before-owner-pro-$STAMP.dump"
SUMFILE="$BACKUP.sha256"
echo "== 1/5 READ-ONLY PREFLIGHT =="
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f "$OPS/preflight.sql"
echo "== 2/5 DATABASE BACKUP =="
if [[ -e "$BACKUP" ]]; then
  echo "STOP: backup path already exists: $BACKUP" >&2
  exit 2
fi
pg_dump --dbname="$DATABASE_URL" --format=custom --no-owner --no-acl --file="$BACKUP"
pg_restore --list "$BACKUP" >/dev/null
sha256sum "$BACKUP" | tee "$SUMFILE"
chmod 600 "$BACKUP" "$SUMFILE"
echo "Verified backup: $BACKUP"
echo "== 3/5 APPLY DB046 OWNER PRO =="
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f "$MIGRATIONS/046_owner_pro_pc_revenue_claims.sql"
echo "== 4/5 APPLY DB047 MULTI-LOT COIN ETA =="
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f "$MIGRATIONS/047_coin_meter_total_lots_fifo_projection.sql"
echo "== 5/5 READ-ONLY POSTFLIGHT =="
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f "$OPS/postflight.sql"
echo
echo "SUCCESS: DB046 + DB047 installed and postflight passed."
echo "Backup: $BACKUP"
echo "Checksum: $SUMFILE"
echo "IMPORTANT: deploy the matching server API build separately before installing Owner/Admin APKs."
