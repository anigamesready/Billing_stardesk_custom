# StarDesk Custom — Unified Android DB checkpoint

Date: 2026-12-26 (Asia/Jakarta)
Subsystem: Android PostgreSQL DB / API 8789 / Remote Web / Partner
Branch: `feature/db-unified-partner-coin-continuity-061-20261226`
Code/test snapshot before docs: `ed12aaf566374561f760f59a01dc14718a2aea01`
Updater latest commit at checkpoint: `a460cdfd0376ef33223e264313c385b1e3e31ca1`
Source pin embedded in updater: `0fa96e4f1ffa730de1141687483a5248f7e30088`

## Goal

Consolidate DB functions and RPC source needed by current StarDesk Android DB clients without replacing known-good features. Add Partner public referral registration (DB059) and make the all-lot Coin end-time projection work on the current DB048/WOL_MULTI_PC_056 marker (DB061). Prove a live rental does not disconnect when a billing event crosses from one Coin lot into the next.

## Source findings

1. `private.androiddb_v0_coin_rental_charge(uuid,uuid,timestamptz)` in DB031/040 already locks the session/wallet/eligible lot rows, loops FIFO (`expires_at, created_at, id`), debits each consumed lot with a lot-specific ledger key, and uses the aggregate available balance/exact-zero rule. Therefore the debit function is not replaced by DB061.
2. The old DB047 projected-end helper continued only to the first lot boundary; DB061 rebases that helper onto the expected DB048 + WOL_MULTI_PC_056 baseline and preserves per-lot expiry.
3. Admin DB058 server branch and Partner DB059 server branch diverged: one omitted the Admin archive route, the other omitted Partner public-signup RPC. The unified API source restores both.
4. DB060 policy acknowledgement/expiry logic is deliberately excluded because the currently selected Remote 1.0.4 policy flow is APK-only. Owner DB046/047 is also excluded pending a separate current-marker rebase and approval of the Owner fee policy.

## Bundled files

- `backend/android-db/migrations/059_partner_public_referral_registration.sql`
- `backend/android-db/migrations/061_coin_lot_continuity_fifo_projection.sql`
- `backend/android-db/server/server.mjs` — combined Admin DB058 + Partner DB059 RPC routes
- `web-remote/index.html` and `netlify/functions/remote-api.mjs` — Remote Web 0.2.0 iOS-safe source
- `backend/android-db/termux/upgrade-stardesk-db-unified-059-061.sh`
- `tests/db-unified-059-061-integration.sql`
- `tests/coin-lot-continuity-061-postgres-smoke.sql`
- `tests/db-unified-059-061-contract.test.mjs`
- `.github/workflows/db-unified-059-061.yml`

## Lot transition regression

Fixture: oldest lot 500 Coin, next lot 2,000 Coin, 700 Coin/hour. One hour's billing event must debit 500 from the first lot and 200 from the next; wallet total becomes 1,800. Assert both the SQL result and the persisted session are still `connected`, Agent `active_coin_session_id` remains the same, no pending Agent STOP exists, exactly two source-lot ledger entries and one billing event exist, and replay with the same event ID does not debit again. An additional projection assertion checks that a 500-Coin lot expiring in 30 minutes is not incorrectly projected beyond expiry.

Lots remain physically separate to preserve expiry/provenance. The session-level wallet is logically aggregated; only a true aggregate shortfall or exact zero ends the session.

## Baseline, migration and rollback

Expected live baseline: `androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056`; Coin scale 1; Rp10 per Coin; existing DB058 archive functions and DB054 triggers present. The updater checks local PostgreSQL data directory, API 8789 loopback, database, roles, schema/source marker, native Coin, existing FIFO debit function and live rental/STOP counts.

- `--audit`: read-only.
- `--apply`: requires CONNECTED=0, unexpired REQUESTED=0 and PENDING STOP=0; verifies a custom-format `pg_dump`, then applies DB059 and DB061 in one transaction. Functions only; no Coin/customer row changes.
- `--activate-api`: separate phase; checks DB059/061 markers and idle counts, pins API blob, backs up current source, restarts only `stardesk-custom-v0-api`, verifies health and rolls back the source on failure.
- No PostgreSQL, Agent, Relay/WoL or legacy port 8788 restart.

## Validation state

An early source-contract CI attempt failed two stale static assertions; the assertions were corrected. The latest GitHub Actions run must be rechecked before declaring CI PASS. The full disposable PostgreSQL job is designed to replay DB053 baseline plus DB054/055/056/057/058/059/061 and execute the cross-lot smoke.

No live Redmi/Termux audit, production pg_dump, DB apply, API restart, Netlify deployment, iPhone test, APK install or rental-PC acceptance was executed. This checkpoint is a SAFE-TEST candidate, not a live DB update.

## Next action

Verify final CI; then copy the pinned updater to Termux and run `--audit`. Stop if the live marker, guards or route baseline differs. Proceed to `--apply` and later `--activate-api` only during an approved idle window with verified backups and zero active/running session or pending STOP counts.


## Validation closure — 2026-12-26

- Workflow run #8: [SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51909111620).
- Commit tested: `c2ba46c3fdaea56fa46766cb9385a0cea04d7dd7`.
- Node/API/Netlify/Web syntax, static DB contracts, Termux shell syntax, full disposable PostgreSQL 16 migration integration and lot-continuity/expiry/idempotency smoke all passed.
- Result: **CI_PASS / SAFE-TEST / NOT LIVE**. No production Termux audit/apply, API restart or Netlify deployment was performed; physical iPhone/Android/Agent/PC acceptance remains pending.


## Review handoff

- Draft PR [#54](https://github.com/anigamesready/Billing_stardesk_custom/pull/54) opened against `feature/admin-rental-archive-058-20261220`.
- Do not merge until the separate live Termux audit/backup/apply/API activation and device acceptance gates are complete.
