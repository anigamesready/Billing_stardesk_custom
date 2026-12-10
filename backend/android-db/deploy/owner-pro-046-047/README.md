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
