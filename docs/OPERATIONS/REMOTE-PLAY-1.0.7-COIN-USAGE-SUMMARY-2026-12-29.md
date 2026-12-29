# Remote Play 1.0.7 — Coin Usage Summary Per Completed Session

**Tanggal:** 2026-12-29 (Asia/Jakarta)  
**Status:** SAFE-TEST candidate. Android APK build and DB064 PostgreSQL integration both PASS. Not LIVE / production.

## Baseline and branch control

- Parent: Remote Play v1.0.6, versionCode 43, branch `feature/remote-play-1.0.6-expiry-notify-20261229`, parent SHA `1cbe1417e74009a8cb82f54f13d7cb9befd2bb56`; Draft PR #61 remains separate and unchanged.
- Original fallback remains Remote Play v1.0.5, versionCode 42. Do not overwrite either prior build.
- Candidate: `feature/remote-play-1.0.7-coin-usage-summary-20261229`, Draft stacked PR [#62](https://github.com/anigamesready/Billing_stardesk_custom/pull/62), based on PR #61. Unmerged.
- Version: versionCode 44, versionName `1.0.7-coin-usage-summary-SAFE-TEST`, package `com.anigamesready.stardeskclient.coinrp10.optimization`.
- UI source change commit: `5ac089468829ce735a42ef438c76541be8e29c21`; DB migration, test and version-identity changes are additional commits. Final DB integration and Termux updater contracts were validated at candidate revision `0e19ffd7d4a8b65d87256b95153a12af9db7169b`; Android UI/source build was validated at revision `3811f210929e9c280f00d65b760f2d3238b6bfe7` (later docs/DB-test-only commits do not change APK assets).

## Requested behavior

The Remote Client Wallet History displays Coin usage as **one total for each completed rental session**, not a row for every metering tick.

Each row shows:
- Total actually used: `Terpakai N Coin`.
- Session start: `connected_at`.
- Session stop: `ended_at`.

A session row is returned only after the Agent confirms STOP (`termination_status='confirmed'`) and the session is ended/failed. While STOP is still pending, the session is not shown as final usage.

Normal transaction history filters only `session_debit` tick rows. Top-up entries, other ledger events, wallet balance, Coin lots, and other screen content remain visible.

## Technical implementation

### DB064 / existing history RPC

File: `backend/android-db/migrations/064_remote_coin_session_usage_history.sql`.

- Extends the existing `api.androiddb_v0_remote_coin_history(text,integer)` response with `usage_sessions`; it does not add a new API route or database table/column.
- Uses authoritative accumulated `androiddb_v0.coin_rental_sessions.debited_coin_units`, not a sum of a limited last-N ledger slice. This avoids undercounting longer sessions.
- Uses `connected_at` and `ended_at` as the real start/stop timestamps.
- Restricts records to completed `ended/failed` sessions with Agent STOP confirmed.
- Preserves the existing wallet expiry, ledger and top-up order response fields and the existing RPC authentication.
- No writes to Coin lots, wallet, ledger, rental sessions, billing events or balances are introduced by the migration. The existing history RPC retains its current wallet-expiry normalization behavior.

### Termux deployment updater

File: `backend/android-db/termux/upgrade-stardesk-db064-coin-usage-history.sh`.

- Default `--audit` is read-only. `--apply` requires zero CONNECTED sessions, zero active REQUESTED sessions, and zero pending Agent STOP commands.
- Downloads the reviewed migration from source commit `5d06c0d59d6ed0f2eb8bd4707780db3b1109cdea` and verifies Git blob SHA-1 `34ef8cae3581018f5a3d7f9218def0a05399b70b` before use.
- Requires explicit `APPLY-DB064-COIN-USAGE` confirmation, creates a custom-format `pg_dump`, validates it with `pg_restore --list`, writes a SHA-256 file, and applies only DB064.
- Verifies the DB064 marker and runtime/login RPC privileges after apply. The existing `androiddb_v0_remote_coin_history` API route already exists, so the updater never restarts API 8789, PostgreSQL, Relay, or Agent.

### Remote UI

File: `android-client/app/src/main/assets/index.html`.

- Adds a distinct `Riwayat Pemakaian Coin` list in Wallet History.
- Shows one aggregate total and start/stop timestamps per confirmed completed session.
- Hides individual `session_debit` billing ticks from the ordinary transaction list.
- Leaves top-up and other ledger entries visible.
- Does not alter timer, hourly rates, metering, debiting, FIFO, session lifecycle, STOP, PC notifications, inventory, PLAY, POWER ON, WA, login, expiry calculation or first-login policy.

## Tests and CI

Files:
- `backend/android-db/termux/upgrade-stardesk-db064-coin-usage-history.sh`
- `tests/coin-session-usage-history-064-termux-contract.test.mjs`
- `tests/coin-session-usage-history-064-contract.test.mjs`
- `tests/coin-session-usage-history-064-postgres-smoke.sql`
- `tests/db-unified-059-061-integration.sql` (DB064 added after DB063)
- `tests/remote-play-apk-only-policy-contract.test.mjs`
- `tests/remote-wol-multipc-058-contract.test.mjs` and `tests/remote-wol-queue-recovery-057-contract.test.mjs` (version guard updated for v1.0.7)
- `tests/release-version-consistency-contract.test.mjs`

The DB064 smoke constructs a completed session with two billing events (8 + 9.75 Coin) and checks the output is a single 17.75-Coin summary. It also verifies that an ended session whose Agent STOP is still pending is excluded. PostgreSQL tests run only against disposable CI PostgreSQL, not the live Redmi database.

Android CI: [run 52523021298 SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52523021298). The workflow verified package `com.anigamesready.stardeskclient.coinrp10.optimization`, versionCode 44, versionName `1.0.7-coin-usage-summary-SAFE-TEST`, manifest label, debug signature, and APK archive integrity. Artifact ID `18145497263`, artifact name `Ani-Games-Ready-Remote-1.0.7-Coin-Usage-Summary-SAFE-TEST`; artifact ZIP SHA-256 `668d19da779695aa16252ecd0638e76a2e3f4272406793f01259579a37c8901f`. APK SHA-256 `c0f787340e22c5b4707a76ff08f1ff0e9e74ae82345d2b30c72887d3cec8cd67` (2,713,520 bytes). The artifact was extracted and `unzip -t` passed locally.

PostgreSQL + Termux verification: [run 52523912161 SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52523912161). All 43 Node contracts passed, including the new audit-first updater contract, and `bash -n` passed for the DB064 Termux script. Disposable PostgreSQL 16 smoke logged: `PASS DB064: Remote history returns one authoritative Coin total per Agent-confirmed completed session; pending STOP and per-tick detail are not rendered as session rows.` DB test used an isolated CI fixture only; it did not access the live Redmi DB.

## Deployment state

- SAFE-TEST only. No migration DB064 has been applied to the production Android DB / Termux server.
- No production API activation or live history RPC check was performed.
- No physical Android installation, real customer session, or device START-to-confirmed-STOP acceptance test has been performed.
- The build uses debug signing and `.optimization` package suffix. Install side-by-side for testing; do not assume it can replace an existing differently signed production package.

## Risks, rollback and next action

- The final usage row intentionally waits for Agent-confirmed STOP. If STOP confirmation is delayed, the final summary appears later rather than displaying a misleading partial figure as final.
- Roll back the APK by using the preserved Remote v1.0.6 or v1.0.5 build. PR #62 can be reverted independently without changing the parent PR #61.
- DB rollback must use a verified pre-DB064 PostgreSQL backup. Do not manually rewrite Coin totals or ledger entries.
- Next: run live Termux `--audit` first, apply DB064 only after an idle/backup gate, then install the APK side-by-side and test one real session from PLAY/start through Agent-confirmed STOP. Compare the displayed total with the DB total before merge/deploy.
