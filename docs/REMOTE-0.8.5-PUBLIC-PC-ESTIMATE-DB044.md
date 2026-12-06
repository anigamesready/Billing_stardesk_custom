# Remote 0.8.5 — public PC Coin balance and finish estimate on DB 044

## Purpose

Make the remaining AniCoin and finish-time estimate on a currently rented PC visible to other authenticated Remote users in the same StarDesk organization, while keeping renter identity private.

## Correct baseline and compatibility decision

- Work base: Admin/DB branch feature/admin-daily-rental-pc-schedule-044-20261206.
- Existing DB marker: androiddb_v0_044_admin_daily_rental_pc_schedule.
- DB 040 already contains the FIFO/lot-expiry-aware private function private.androiddb_v0_coin_projected_end_at(uuid).
- DB 044 reuses that projection for Admin PC schedule and rental reports.
- The Remote 0.8.4 HTML in the DB 044 source does not render a public PC estimate and does not consume the projected finish fields.
- The earlier Remote 0.9.6 / DB 037 updater is intentionally not used: its prerequisite is DB 036 and its migration number conflicts with the current 037/039 Agent pairing history.
- This patch adds migration 045 as a Remote-only projection, but deliberately preserves the shared schema_version at DB 044. source_ref='REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045' records the Remote feature so the installed Admin 044 updater remains compatible.

## Public contract

The authenticated androiddb_v0_remote_dashboard RPC adds one optional nested field per PC:
- remaining_coins
- remaining_seconds
- finish_at

No renter user ID, name, account code, account ID, client session ID, Coin session ID, PC ID or Agent ID is included in that nested object. The dashboard already scopes PC inventory to the authenticated renter's organization. A projection is returned only when the exact PC/Agent mapping has a connected Coin session and the StarDesk Host state is active.

The remaining Coin figure subtracts the not-yet-billed elapsed amount from unexpired positive wallet lots. The finish clock reuses the established FIFO/expiry-aware DB 040 projection. These values are informational; the actual debit and stop decision remains controlled by the existing Coin billing/Agent lifecycle.

## Change isolation

- The existing StarDesk streaming, pairing, login, wallet, top-up, tariff, history, reservation and Admin features are unchanged.
- No second database, table, API endpoint, Worker or Relay is added.
- No wallet, lot, ledger, rental session, PC or Agent data is mutated by migration 045.
- The updater is pinned to a Git commit and verifies the migration Git blob checksum, backs up the isolated database, and never restarts PostgreSQL or the API service.
- The Remote APK is a side-by-side SAFE-TEST package, not a production replacement.

## Verification

CI checks the WebView JavaScript syntax, source/privacy contract, disposable PostgreSQL cross-account scenarios, Android build, package identity, APK signature and ZIP integrity.

CI does not apply this migration to the live Redmi Termux database and does not test a real Android handset or live StarDesk host. Keep the APK in SAFE-TEST status until live updater output, device install/login, PC-list display, and one real connected session are verified.
