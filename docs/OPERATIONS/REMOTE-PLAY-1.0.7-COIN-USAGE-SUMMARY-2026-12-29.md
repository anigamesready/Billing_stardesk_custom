# Remote Play 1.0.7 — Coin Usage Summary Per Completed Session

**Tanggal:** 2026-12-29 (Asia/Jakarta)  
**Status:** SAFE-TEST candidate. Android APK and DB064 integration CI are being validated. Not LIVE / production.

## Baseline and branch control

- Parent: Remote Play v1.0.6, versionCode 43, branch `feature/remote-play-1.0.6-expiry-notify-20261229`, parent SHA `1cbe1417e74009a8cb82f54f13d7cb9befd2bb56`; Draft PR #61 remains separate and unchanged.
- Original fallback remains Remote Play v1.0.5, versionCode 42. Do not overwrite either prior build.
- Candidate: `feature/remote-play-1.0.7-coin-usage-summary-20261229`, Draft stacked PR [#62](https://github.com/anigamesready/Billing_stardesk_custom/pull/62), based on PR #61. Unmerged.
- Version: versionCode 44, versionName `1.0.7-coin-usage-summary-SAFE-TEST`, package `com.anigamesready.stardeskclient.coinrp10.optimization`.
- UI source change commit: `5ac089468829ce735a42ef438c76541be8e29c21`; DB migration/test and release identity changes are additional commits on the candidate branch. Latest branch head must be read from the PR/branch record after CI/docs commits.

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

### Remote UI

File: `android-client/app/src/main/assets/index.html`.

- Adds a distinct `Riwayat Pemakaian Coin` list in Wallet History.
- Shows one aggregate total and start/stop timestamps per confirmed completed session.
- Hides individual `session_debit` billing ticks from the ordinary transaction list.
- Leaves top-up and other ledger entries visible.
- Does not alter timer, hourly rates, metering, debiting, FIFO, session lifecycle, STOP, PC notifications, inventory, PLAY, POWER ON, WA, login, expiry calculation or first-login policy.

## Tests and CI

Files:
- `tests/coin-session-usage-history-064-contract.test.mjs`
- `tests/coin-session-usage-history-064-postgres-smoke.sql`
- `tests/db-unified-059-061-integration.sql` (DB064 added after DB063)
- `tests/remote-play-apk-only-policy-contract.test.mjs`
- `tests/remote-wol-multipc-058-contract.test.mjs` and `tests/remote-wol-queue-recovery-057-contract.test.mjs` (version guard updated for v1.0.7)
- `tests/release-version-consistency-contract.test.mjs`

The DB064 smoke constructs a completed session with two billing events (8 + 9.75 Coin) and checks the output is a single 17.75-Coin summary. It also verifies that an ended session whose Agent STOP is still pending is excluded. PostgreSQL tests run only against disposable CI PostgreSQL, not the live Redmi database.

Latest Android CI: [run 52521903769](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52521903769) — status pending at this report revision.  
Latest PostgreSQL DB057–DB064 integration: [run 52521878638](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52521878638) — status pending at this report revision. Update this section with final results, artifact id, artifact ZIP checksum and APK SHA-256 after CI completes.

## Deployment state

- SAFE-TEST only. No migration DB064 has been applied to the production Android DB / Termux server.
- No production API activation or live history RPC check was performed.
- No physical Android installation, real customer session, or device START-to-confirmed-STOP acceptance test has been performed.
- The build uses debug signing and `.optimization` package suffix. Install side-by-side for testing; do not assume it can replace an existing differently signed production package.

## Risks, rollback and next action

- The final usage row intentionally waits for Agent-confirmed STOP. If STOP confirmation is delayed, the final summary appears later rather than displaying a misleading partial figure as final.
- Roll back the APK by using the preserved Remote v1.0.6 or v1.0.5 build. PR #62 can be reverted independently without changing the parent PR #61.
- DB rollback must use a verified pre-DB064 PostgreSQL backup. Do not manually rewrite Coin totals or ledger entries.
- Next: finish both CI gates, verify the APK artifact/checksum, run Termux `--audit` first, apply DB064 only after an idle/backup gate, then test one real session from PLAY/start through Agent-confirmed STOP and compare its DB total with the APK display before merge/deploy.
