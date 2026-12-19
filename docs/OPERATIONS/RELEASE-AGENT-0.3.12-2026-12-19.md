# Agent Desktop 0.3.12 — Unified Rental Session Termination

- **Status:** CI_BUILD_PASS — all source-contract tests, Windows x64 Service/Tray publish, Inno Setup installer, package integrity and artifact uploads PASS. Physical acceptance and live DB057 apply remain pending; not production-approved.
- **Date:** 2026-12-19 (Asia/Jakarta)
- **Repository:** anigamesready/Billing_stardesk_custom
- **Working branch:** `fix/agent-desktop-0311-stop-session-cleanup-20261219`
- **Source commit at validation:** `9b7e0bee7a92b5091c182f5f11156d123118fa50`
- **Parent:** Agent Desktop 0.3.11 candidate, including the 0.3.10 fullscreen-safety follow-up.
- **Required database repair:** `backend/android-db/migrations/057_agent_stop_session_reconciliation.sql`

## User requirement

A rental session must end cleanly when any one of these independent conditions completes:
1. The renter disconnects/exits the StarDesk remote session (positive UIA IDLE confirmation), or the StarDesk process actually exits.
2. The DB-owned Coin meter reaches exhaustion and creates a durable STOP command.
3. The operator presses STOP (or SHUTDOWN, which must use the same complete STOP path).

A later or simultaneous trigger must not cancel, block, duplicate-settle, or accidentally stop the next renter's session.

## 0.3.12 changes

- App-exit/UIA-IDLE ENDED, manual popup STOP/SHUTDOWN, and durable DB STOP now converge through one asynchronous session-termination gate. Concurrent triggers queue instead of being silently dropped by a busy flag.
- The manual STOP path is idempotent after waiting: when a previous trigger already ended the rental and a fresh DB context shows no active rental, no pending STOP and host `idle`, it treats that as success. SHUTDOWN may continue only after the same clean-state proof.
- Service ENDED acknowledgement now uses the authoritative post-event DB context. A duplicate/ignored ENDED event can converge to success only when there is no active session pointer, no durable STOP pending and host is `idle`.
- Durable STOP confirmation always re-reads the current DB session context. It reports `db_clean` only when there is no active session, no pending STOP and host `idle`; if another STOP trigger already completed the command, that current clean state is idempotent success.
- Before acting on a cached durable STOP command, Tray requires a fresh DB context and verifies that the same command is still pending. An obsolete command or stale context cannot disconnect a new renter.
- The local Service named-pipe monitor heartbeat is now 1 second so a DB-created Coin-exhaustion STOP is delivered promptly to Tray. This adds no database/HTTP polling, OCR or UIA pass; the existing DB pulse remains authoritative.
- Existing server retry-after backoff is preserved for session events. Existing full-screen safeguards, DB Coin settlement, UIA repeated-IDLE proof, one-time Auto-Minimize and panel-clearing behavior remain in place.

## Trigger semantics and safety

- Exiting the StarDesk remote session is considered OFF only after repeated positive UIA IDLE evidence. A real StarDesk process exit is confirmed after a short grace period and a second process check. A hidden/minimized window or UNKNOWN UIA state is not falsely treated as logout.
- Coin exhaustion remains DB-owned. The Service receives the durable command via its existing DB pulse/cache; Tray attempts the targeted Disconnect and confirms against live DB state.
- Manual STOP and SHUTDOWN use the same disconnect/DB-clean path. Windows shutdown is scheduled only after DB confirms there is no active rental or pending STOP and host state is `idle`.
- Competing triggers are serialized; when one succeeds, queued triggers re-read DB state and become idempotent no-ops. An old command is rejected if it is no longer the currently pending command.
- If the DB/network is unreachable or host disconnect cannot be positively proven, the Agent fails closed and keeps STOP pending rather than falsely marking a renter logged out. The DB-owned meter and later retry remain authoritative.

## DB057 prerequisite

- DB057 is function-only and preserves the DB056 metadata marker. It repairs a NULL/stale Agent session pointer from the actual connected rental row for the same Agent+PC and clears a terminal stale pointer only when no connected rental or pending STOP remains.
- Existing ENDED/MONITOR_LOST compatibility RPC derives the actual connected rental row and delegates to the existing v2 settlement logic.
- DB057 has passed the previous PostgreSQL 16 smoke test, but **has not been applied to the live Android/Termux database**. Run the pinned audit-first Termux updater, inspect baseline output and backup validation, then explicitly apply only when it matches the live DB056 baseline. Do not run a raw SQL migration on production by hand.

## Validation

- Latest Windows workflow: [run #50464800318](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50464800318) — SUCCESS. Source-contract tests, Windows x64 Service/Tray publish, Inno Setup, package integrity and both artifact uploads PASS.
- Physical PC acceptance remains required: StarDesk remote-session exit, actual process exit, Coin exhaustion, manual STOP, concurrent triggers, SHUTDOWN/cancel, next renter, and exclusive/borderless fullscreen game.
- No physical test or CPU/RAM comparison is claimed until measured.

## No-touch scope and rollback

- No live DB migration applied and no Agent installed on a production rental PC by this change.
- Admin APK, Remote APK, Partner APK, Termux services, Cloudflare Worker and WoL Relay are untouched.
- Preserve installed Agent Desktop 0.3.6 baseline source SHA `47e4f2268daa7c7d7afcc799731e2ba1bb54d888`. Do not delete ProgramData/LocalAppData Agent identity or DPAPI pairing during upgrade/rollback.
- Dependent draft PR: [#46](https://github.com/anigamesready/Billing_stardesk_custom/pull/46). Do not merge or deploy until CI and physical acceptance are complete.


## Verified 0.3.12 artifacts

- Installer EXE: `Ani-Games-Ready-StarDesk-Agent-Setup-0.3.12-win-x64.exe`; 75,514,534 bytes; SHA-256 `EF4F91C0D6F372D0800A1F29D712B4DE80B277A79B436798CDCB67D3B00A410C`; artifact ID `17300805628` (expires 2027-01-18).
- Portable ZIP: `Ani-Games-Ready-Agent-Desktop-0.3.12-win-x64.zip`; 181,908,999 bytes; SHA-256 `197DC8304559D66452B7BB3C513E3AF1E1D424A69E0E0222F82BB4FDEC31C469`; artifact ID `17299589770` (expires 2027-01-18).
- SHA-256 values were recalculated from the downloaded artifact contents and match the CI-generated manifest.
- DB057 PostgreSQL 16 smoke and Termux updater source-contract validation previously passed in [run #50435139869](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50435139869); the live Android/Termux DB remains unapplied.
