# Agent Desktop 0.3.11 — Complete Rental Logout, Popup Reset and Idle Force Top

> **Superseded for concurrent session-termination behavior:** Agent Desktop 0.3.12 is the newer draft candidate. Keep this record only as the prior CI-passed 0.3.11 build; use the 0.3.12 release record for the latest STOP-path changes.


- **Status:** BUILT_CI_PASS — Windows x64 installer and portable ZIP generated; DB055+DB057 PostgreSQL 16 smoke PASS; Termux updater shell/contract CI and physical PC acceptance pending. Not production-approved.
- **Date:** 2026-12-19 (Asia/Jakarta)
- **Repository:** anigamesready/Billing_stardesk_custom
- **Working branch:** `fix/agent-desktop-0311-stop-session-cleanup-20261219`
- **Parent:** Agent 0.3.10 fullscreen-safety candidate; prior installed Agent 0.3.6 source remains the rollback baseline.
- **Required database repair:** `backend/android-db/migrations/057_agent_stop_session_reconciliation.sql`

## User-reported issues

1. Popup STOP disconnected the remote user, but the rental/session identifier could remain active.
2. SHUTDOWN needed to perform the exact same complete stop/logout first, then start a 10-second Windows shutdown countdown.
3. The floating panel could keep previous-renter data after a session ended.
4. Auto-Minimize must remain exactly once per newly authorized rental session.
5. StarDesk must remain topmost and visible while idle, without stealing game focus or interfering with fullscreen gameplay.

## Agent changes

- Service `db_clean` now requires an ENDED event, rental status `ended`, and `termination_status='confirmed'`; a stale/ignored event can no longer be treated as a completed logout.
- Popup STOP disconnects the target StarDesk session, emits ENDED through the existing Agent RPC, then requires both the Service result and a fresh session-context read to prove there is no active session pointer, no pending STOP and host state `idle`.
- SHUTDOWN uses the same complete STOP/DB-clean gate. Windows `shutdown.exe /s /t 10` is scheduled only after fresh DB context proves clean; the existing cancel path remains.
- A single clear-session helper resets active GUIDs, local UIA/session flags, panel session ID, cached Coin balance and previous renter label. New session GUIDs clear the previous panel before showing the next renter.
- Existing one-time-per-session auto-minimize logic is preserved; the persisted session GUID prevents repeated minimize after probes or Tray restart.
- Idle Force Top uses a non-activating HWND_TOPMOST operation (`SWP_NOACTIVATE`). It is gated by a fresh DB IDLE context and is disabled while a rental is ACTIVE/UNKNOWN, STOP is pending, Shutdown is scheduled, or a fullscreen app owns the foreground.
- Passive StarDesk window restoration is non-activating and yields to fullscreen games. Explicit STOP retains the targeted foreground restoration needed to reach the correct row-level Disconnect action.
- Coin panel fullscreen suppression from the 0.3.10 follow-up remains. UIA fallback remains 15 seconds, WinEvent probes remain event-driven/debounced, and DB pulse/near-zero safety timing is unchanged.

## DB057 repair

- Function-only migration; no table/schema changes and no change to the current install metadata marker `androiddb_v0_048_agent_pulse_request_batch | WOL_MULTI_PC_056`.
- Session context now reconciles a missing/stale Agent active-session pointer from the actual rental row in `connected` status belonging to the same Agent and PC. If no connected rental and no durable STOP command remain, it also clears a terminal stale pointer/host label to idle; pending STOP always blocks that cleanup.
- Existing compatibility ENDED/MONITOR_LOST RPC derives the target from that connected rental row, repairs the pointer and delegates to the existing v2 session event function. Coin settlement remains entirely in the existing DB billing routine.
- The public RPC signature, Coin arithmetic, FIFO lot ordering, tariff, wallet/ledger shape, 15-second pulse and 250ms near-zero protection are unchanged.

## Validation results and remaining acceptance

- Source-contract coverage: pending CI.
- **Windows x64 Service/Tray compile, Inno Setup installer, package integrity and SHA-256:** PASS in [final run #50435222661](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50435222661).
- **PostgreSQL 16 DB055 + DB057 smoke:** PASS in [run #50435139869](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50435139869). The smoke covers null-pointer recovery, stale-terminal-pointer recovery, terminal-pointer cleanup after confirmed logout, ENDED settlement and zero-connected-row assertions.
- **Physical PC test:** pending. Must test idle Force Top without focus steal, an exclusive/borderless fullscreen game, one-time Auto-Minimize on two different session GUIDs, manual STOP, durable DB STOP, SHUTDOWN/cancel, and the next renter's panel.
- CPU/RAM comparison remains measurement-gated; no performance percentage is claimed.

## No-touch scope

No live migration was applied, no live Agent was installed, and no Admin APK, Remote APK, Partner APK, Termux process, Cloudflare Worker or Relay was changed. Do not install this candidate on a PC currently being rented. Do not delete ProgramData/LocalAppData Agent identity or DPAPI pairing during upgrade/rollback.

## Rollback

Preserve the installed Agent Desktop 0.3.6 baseline source SHA `47e4f2268daa7c7d7afcc799731e2ba1bb54d888` and existing 0.3.10 candidate artifacts. Revert Agent binaries without deleting ProgramData/DPAPI identity. DB057 is function-only and should only be reverted through an explicitly reviewed DB rollback if it is ever applied; do not reset rental rows or Coin data to accommodate an Agent rollback.


## Verified 0.3.11 artifacts

- Installer EXE: `Ani-Games-Ready-StarDesk-Agent-Setup-0.3.11-win-x64.exe`; size 75,516,945 bytes; SHA-256 `6d49d040ca19c32e72788b30e65241a871a8e128a86bbb2dfcca2ab9e7315f57`; artifact ID `17286848510` (expires 2027-01-18).
- Portable ZIP: `Ani-Games-Ready-Agent-Desktop-0.3.11-win-x64.zip`; size 181,913,161 bytes; SHA-256 `fa60105d2b424b12b1e7a2329372d6f432a13d9c99d305c22010fbe77dff29fa`; artifact ID `17287331938` (expires 2027-01-18).
- Exact build workflow: [#50433418967](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50433418967); exact DB workflow: [#50433418980](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50433418980).
- Dependent draft PR: [#46](https://github.com/anigamesready/Billing_stardesk_custom/pull/46). No PR merge, production rollout or physical test has occurred.
- Apply DB057 with the audit-first Termux updater before installing Agent 0.3.11. The script's bash syntax/source-contract and PostgreSQL CI passed in run #50435139869; it has not been run on the live phone.


## CI-passed artifacts and checksums

- Windows x64 build and installer: [run #50433418967](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50433418967) — SUCCESS.
- PostgreSQL 16 DB055+DB057 regression: [run #50433418980](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50433418980) — SUCCESS.
- Termux updater shell syntax + DB057 contract + PostgreSQL regression: [run #50434819631](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50434819631) — SUCCESS.
- Installer EXE: 75,516,945 bytes; SHA-256 `6d49d040ca19c32e72788b30e65241a871a8e128a86bbb2dfcca2ab9e7315f57`; artifact ID `17286848510`, expires 2027-01-18.
- Portable ZIP: 181,913,161 bytes; SHA-256 `fa60105d2b424b12b1e7a2329372d6f432a13d9c99d305c22010fbe77dff29fa`; artifact ID `17287331938`, expires 2027-01-18.
- PR [#46](https://github.com/anigamesready/Billing_stardesk_custom/pull/46) remains a draft dependent on fullscreen-safety PR #45; no merge/deployment has occurred.


## Final post-guard build

After tightening Force Top so it also requires explicit UIA IDLE (in addition to fresh DB-clean/IDLE, no active session and no fullscreen foreground), final workflow [#50435222661](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50435222661) passed source contracts, x64 Service/Tray publish, Inno Setup, package integrity and both artifact uploads. Use the final artifact IDs and checksums above, not the earlier 0.3.11 preview artifacts.
