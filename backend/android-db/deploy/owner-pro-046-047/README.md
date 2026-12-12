# Owner Pro DB update — DB046 + DB047

Status: PREPARED AND CI-TESTED; NOT APPLIED TO THE LIVE DATABASE.

## What this installs

- DB046: Owner PC assignments, effective-dated fee policy, per-billing-event revenue ledger, separate Owner Pro claims, audit trail, and scoped Owner/Admin RPC functions.
- DB047: fixes projected session finish time across all unexpired Coin lots. Debit order remains the existing oldest-lot-first FIFO path; this migration changes the projected finish helper only.

Agreed default policy: 20% total fee = 15% Partner fee + 5% Admin fee. Admin can change the policy. Each revenue ledger row stores the fee snapshot used for that billing event. Normal Partner referral claims remain separate.

## Hard preconditions

The target database must already be on the native Coin DB044 baseline, optionally with additive Remote DB045:

- private.stardesk_custom_install_meta.schema_version = androiddb_v0_044_admin_daily_rental_pc_schedule
- source_ref = ADMIN_DAILY_RENTAL_PC_SCHEDULE_044 or REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045
- coin_scale = 1 and coin_price_rupiah = 10
- Required Partner, Coin billing event, wallet/lot, runtime role, and projected-finish objects are present.

Do not run against DB043, a legacy x100 Coin database, or an unverified schema. Preflight stops rather than guessing or upgrading an unknown database.

## Files

- preflight.sql: read-only baseline and partial-install guard.
- postflight.sql: verifies tables, RPCs, grants, trigger state, DB047 function, and unchanged shared schema marker.
- apply-owner-pro-046-047.sh: makes a custom-format full DB backup, verifies it can be listed, records SHA-256, applies 046 then 047, and runs postflight.
- backend/android-db/migrations/046_owner_pro_pc_revenue_claims.sql
- backend/android-db/migrations/047_coin_meter_total_lots_fifo_projection.sql

## Apply on the DB host

1. Use a repository checkout at tested commit eba8efed758ca39935642bc5c177d18cf5bcf6ab.
2. Confirm psql, pg_dump, pg_restore, and sha256sum are installed.
3. Export DATABASE_URL securely in the shell. Do not paste credentials into chat or commit them.
4. From the repository root, run:
   bash backend/android-db/deploy/owner-pro-046-047/apply-owner-pro-046-047.sh
5. Save the printed backup path and checksum. Keep the backup until live smoke tests are accepted.

The script exits before making changes if preflight fails. If DB046 commits but DB047 fails, DB046's additive objects remain. Preserve the backup and stop; inspect the error and postflight before retrying. Do not rerun blindly.

## After DB update

DB schema alone does not activate the app. Deploy the matching backend/android-db/server/server.mjs API build with Owner Pro RPC allowlist entries, restart only the intended API service, then run authenticated Admin and Partner/Owner smoke tests. Keep APK installation separate until API tests pass.

Minimum live checks:
- Admin login, Owner Pro directory, Partner destination list, PC assignment/unassignment, fee read/update (15% + 5% = 20% default).
- Partner login, Owner context, own-PC list, active session estimate, reports/history.
- Create one controlled test Coin billing event on an assigned PC and confirm exactly one Owner ledger row with correct gross/fees/net and hold.
- Confirm normal Partner referral claims remain independent.
- Submit a claim only with a designated test account and verify reserve/approval/payment audit lifecycle.
- Coin Meter test wallet: two lots 500 + 2,000 Coin at 700 Coin/hour. Expected aggregate estimate approximately 3h34m; after one hour's 700-Coin debit, oldest lot is depleted first and next lot has 1,800 Coin remaining.

## Rollback / recovery

This update is additive and does not drop or rewrite existing rental, wallet, lot, billing-event, or Partner referral data. If Owner Pro API must be rolled back, restore the previous API deployment and do not install the Owner/Admin test APKs. Leave additive DB tables and audit/ledger rows in place for investigation. Do not drop new tables or delete ledger/claim rows as a routine rollback.

If DB restoration is required, use the verified custom-format backup with a controlled PostgreSQL restore plan after stopping all writers. Never restore over the live DB without confirming target database identity and taking a fresh pre-restore backup.

## Verification boundary

Disposable PostgreSQL CI covers migration application, aggregate two-lot ETA, FIFO debit, fee split snapshot, hold, and separation of Owner vs normal Partner claims. It does not prove live DB baseline, live backup, or Android device/API path. Those require live preflight, backup, postflight, and authenticated device smoke tests.


## Recommended path for the existing Android Termux server

For the StarDesk Custom Termux installation, use the dedicated pinned updater rather than the generic DATABASE_URL script:

- Script: backend/android-db/termux/upgrade-stardesk-owner-pro-047.sh
- It validates the active PostgreSQL data directory, service .env target, database owner/runtime/login roles, DB044/045 marker and native Coin denomination.
- It downloads the server API, DB046/047 and pre/postflight SQL from an immutable commit, then verifies every Git blob SHA-1 before use.
- It makes and verifies a custom-format backup of stardesk_custom_v0, applies DB046 then DB047, checks postflight, backs up server.mjs, replaces only the StarDesk Custom API source, restarts only stardesk-custom-v0-api, and checks port 8789, 13 Owner Pro RPC routes, and 11 existing Admin/Partner/Agent routes.
- It does not restart PostgreSQL, touch the legacy database/API, or modify Relay/Worker/pairing data.

From the Termux shell, after updating the repository checkout to the tested branch commit, run:

    bash backend/android-db/termux/upgrade-stardesk-owner-pro-047.sh

Keep the printed database backup and checksum. If the script stops at preflight, do not bypass it. If DB046/047 complete but API health fails, the script restores the previous API file; the additive DB objects remain for inspection and the backup is retained.

This script has been added to CI for syntax and contract checks. The CI PostgreSQL smoke remains the proof for migration behavior; the Termux updater still needs to be run against the actual phone/database and verified from its printed output.


### Direct run from Termux without cloning the repository

The updater itself is pinned to immutable commit a271553e363484e4db4d2ecc91a62889ffc7c11b and its Git blob SHA is d29de7ce49edb455ddc6b2b1b88860b1f6e5f8c3. From an interactive Termux shell, run:

    SCRIPT="$PREFIX/tmp/upgrade-stardesk-owner-pro-047.sh"
    curl -4 --fail --location --silent --show-error "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/a271553e363484e4db4d2ecc91a62889ffc7c11b/backend/android-db/termux/upgrade-stardesk-owner-pro-047.sh" -o "$SCRIPT"
    ACTUAL="$({ printf 'blob %s\0' "$(wc -c < "$SCRIPT" | tr -d '[:space:]')"; cat "$SCRIPT"; } | sha1sum | awk '{print $1}')"
    [ "$ACTUAL" = "d29de7ce49edb455ddc6b2b1b88860b1f6e5f8c3" ] || { echo "STOP: updater checksum mismatch"; exit 1; }
    bash "$SCRIPT"

The updater then independently downloads and verifies the exact API/migration/preflight/postflight source blobs before touching the database. Do not paste or send the DATABASE_URL or any password; the script reads and validates the existing private Termux service configuration locally.


## Revenue history boundary

The Owner revenue ledger starts recording new billing events after a PC has been assigned to a Partner. It does not fabricate/backfill earnings for earlier sessions because historical PC ownership and fee policy may not have been recorded. Existing rental history and Coin billing events remain untouched. If historical Owner earnings are required, define and approve a per-PC ownership effective date and reconciliation method before any backfill.
