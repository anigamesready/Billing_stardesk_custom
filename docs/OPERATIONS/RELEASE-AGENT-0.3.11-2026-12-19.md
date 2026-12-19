# Agent Desktop 0.3.11 — Complete Rental Logout, Popup Reset and Idle Force Top

- **Status:** CANDIDATE — source changes committed; Windows build/installer and PostgreSQL DB057 smoke pending; physical PC acceptance pending. Not production-approved.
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
- Session context now reconciles a missing/stale Agent active-session pointer from the actual rental row in `connected` status belonging to the same Agent and PC.
- Existing compatibility ENDED/MONITOR_LOST RPC derives the target from that connected rental row, repairs the pointer and delegates to the existing v2 session event function. Coin settlement remains entirely in the existing DB billing routine.
- The public RPC signature, Coin arithmetic, FIFO lot ordering, tariff, wallet/ledger shape, 15-second pulse and 250ms near-zero protection are unchanged.

## Validation plan and current status

- Source-contract coverage: pending CI.
- Windows x64 Service/Tray compile, Inno Setup installer, package integrity and SHA-256: pending CI.
- PostgreSQL 16 DB055 + DB057 smoke: pending CI. The smoke adds null-pointer recovery, stale-terminal-pointer recovery, ENDED settlement and zero-connected-row assertions.
- Physical PC test: pending. Must test idle Force Top without focus steal, an exclusive/borderless fullscreen game, one-time Auto-Minimize on two different session GUIDs, manual STOP, durable DB STOP, SHUTDOWN/cancel, and the next renter's panel.
- CPU/RAM comparison remains measurement-gated; no performance percentage is claimed.

## No-touch scope

No live migration was applied, no live Agent was installed, and no Admin APK, Remote APK, Partner APK, Termux process, Cloudflare Worker or Relay was changed. Do not install this candidate on a PC currently being rented. Do not delete ProgramData/LocalAppData Agent identity or DPAPI pairing during upgrade/rollback.

## Rollback

Preserve the installed Agent Desktop 0.3.6 baseline source SHA `47e4f2268daa7c7d7afcc799731e2ba1bb54d888` and existing 0.3.10 candidate artifacts. Revert Agent binaries without deleting ProgramData/DPAPI identity. DB057 is function-only and should only be reverted through an explicitly reviewed DB rollback if it is ever applied; do not reset rental rows or Coin data to accommodate an Agent rollback.
