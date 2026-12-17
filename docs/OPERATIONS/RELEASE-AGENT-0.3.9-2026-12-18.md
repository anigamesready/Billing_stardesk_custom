# Agent Desktop 0.3.9 — 3-Minute StarDesk Credential Auto-Sync

- **Status:** BUILT_CI_PASS — Windows x64 installer generated and independently checked; physical GTX1050 Ti test pending. Not production-approved.
- **Date:** 2026-12-18 (Asia/Jakarta)
- **Repository:** anigamesready/Billing_stardesk_custom
- **Working branch:** feature/agent-desktop-039-sync-3min-20261218
- **Prior Agent candidate:** 0.3.8, feature/agent-desktop-038-floating-coin-20261217
- **Prior Agent final code/test SHA:** 07d754e568e80ee2ea5381a40486aec000302f12
- **Final code/test SHA:** c361c9f758a830d3e74cc282ff5caa6e157d2c27
- **PR:** [#39 draft — Agent Desktop 0.3.9](https://github.com/anigamesready/Billing_stardesk_custom/pull/39)
- **CI:** [Run #50119691705 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50119691705), built from final code/test SHA `c361c9f758a830d3e74cc282ff5caa6e157d2c27`. Source-contract tests (including shutdown-cancel sync and stale-5-minute-label guards), Windows Service/Tray x64 publish, Inno Setup compile, package-size check, portable ZIP, SHA-256 and both artifact uploads all passed.

## User report and verified cause

The client PC inventory shows the GTX1050 Ti Windows Agent ONLINE and UI Monitor ONLINE, but StarDesk ID is missing / not synchronized. The 0.3.8 source audit found:
- Automatic StarDesk credential refresh was still scheduled every 5 minutes, not 3 minutes.
- Agent startup restored/probed StarDesk but did not force an immediate Copy & Share pass after a verified IDLE Start Session page.
- A clean session end set pendingSyncAfterIdle, but the normal 5-minute last-sync guard still blocked an immediate post-session sync.
- The auto-sync path checked IDLE and Remote Support visibility but did not require positive UIA proof of the exact Remote Support > Start Session page before Copy & Share.

No runtime log from the GTX1050 Ti was collected, so the precise reason that one PC's capture did not complete has not yet been established. The source gaps above are concrete and have been addressed in the candidate; the physical PC must still provide confirmation.

## 0.3.9 implementation

1. **Periodic interval:** successful credential refresh is scheduled every 3 minutes.
2. **Startup trigger:** after a paired Agent starts, it opens/activates StarDesk as needed, reads the session passively, checks the existing DB/session guard, and requests an immediate sync once a valid IDLE state and the exact Start Session page are verified.
3. **Session-ended trigger:** when Agent observes repeated positive UIA IDLE and the existing session-event RPC returns `db_clean=true`, an immediate credential refresh is queued. A durable STOP must also finish its existing targeted Disconnect and DB confirmation before queuing the refresh.
4. **Floating-panel STOP:** the existing clean-stop path restores StarDesk to Start Session and queues the same immediate refresh. If Shutdown is scheduled, the auto-sync UIA/clipboard path remains suppressed while the shutdown is pending. If Windows confirms cancellation, the queued post-session refresh is started.
5. **Safety gate:** Copy & Share only runs if the session is known IDLE, the source of status is UIA, the window is visible, and Remote Support > Start Session is verified. ACTIVE and UNKNOWN never copy, navigate, or write credentials.
6. **Three-field validation:** Device ID, Verification Code, and Invite URL must all be present and the Copy & Share pair must parse before calling the existing pairing RPC. No partial snapshot is sent.
7. **Retry:** failed capture, pipe, or API operation schedules a retry after 1 minute. A separate retry deadline does not rewrite the last successful sync timestamp.
8. **Duplicate suppression:** a stable fingerprint of the three fields prevents another DB write when values have not changed. Copy & Share still runs at the next due cycle, so refreshed StarDesk UI is checked.
9. **Local scheduler:** the Tray timer checks every second. This is a local WinForms scheduler only; it does not poll API or DB each second. Existing Service heartbeat/pulse interval and local named-pipe cache remain unchanged.
10. **Existing credential handling:** the same named-pipe `pairing_refresh` request and existing `androiddb_v0_agent_sync_stardesk_pairing` API/RPC are reused. Verification Code and Invite URL remain AES-256-GCM encrypted by the API before DB storage.

## Preserved 0.3.8 functionality

This patch is additive on the 0.3.8 candidate source. Keep all existing behavior: draggable floating Coin panel, compact/restore, per-monitor layout, work-area fit, up-to-eight-decimal Coin display, STOP, 10-second Shutdown/cancel, one-time-per-session StarDesk minimize, manual StarDesk restore, close-X guard, targeted row-level Disconnect, durable STOP, DB-clean confirmation, pairing recovery, WoL Relay, heartbeat, sleep guard and current API/pairing identity.

## No-touch scope

- No SQL migration, table, database row, API route, RPC signature, Worker, Cloudflare secret, Relay, Termux service, Admin APK, Partner APK or Remote APK change.
- No live DB query, live Agent update, pairing reset, or installation was performed.
- The only server/API call during credential refresh is the existing pairing RPC over the existing local-pipe-to-Service route.

## Build artifacts and validation

- **Installer EXE:** `Ani-Games-Ready-StarDesk-Agent-Setup-0.3.9-win-x64.exe`, 75,518,658 bytes; SHA-256 `5de0a9431ad23eea5ebbe835c7dcbec99e8339236c4fa215403d3e485b70d347`. Extracted from final artifact `17147831722`; it is byte-identical to the EXE inside the combined bundle.
- **Portable bundle ZIP:** `Ani-Games-Ready-Agent-Desktop-0.3.9-win-x64.zip`, 181,911,606 bytes; SHA-256 `413c8f465821fe0e79c9840b12b67dc8a899db66cce08c13aef1b95eed180b92`.
- **GitHub artifacts:** standalone installer `17147831722`; combined installer + portable bundle `17147836737`; both expire 2027-01-16.
- **CI validation:** source-contract suite, Service/Tray win-x64 publish, Inno Setup EXE compilation, minimum-size check, portable ZIP creation, checksums and both uploads all PASS in run `50119691705`.

## Remaining physical validation

- Install only on one dedicated/test GTX1050 Ti or PC, never a PC currently rented by a customer. Verify upgrade preserves DPAPI identity and pairing without Owner re-pairing.
- Verify first startup sync, one periodic refresh after 3 minutes, immediate sync after clean session end and durable STOP, and retry after a deliberately failed capture/API/pipe.
- Confirm Admin inventory changes from StarDesk ID absent to synchronized and that Device ID, Verification Code and Invite URL are all present.
- Verify no Copy & Share/clipboard interaction during ACTIVE/UNKNOWN, and no partial snapshot write when Start Session page/UIA evidence or any required field is missing.
- Re-run the inherited 0.3.8 physical checks: floating Coin panel fit/drag/compact, STOP and Shutdown/cancel, one-time minimize/manual restore, close-X guard, pairing recovery, Coin meter and WoL Relay.

Do not label the candidate LIVE_VERIFIED or production-approved until CI and physical PC tests both pass. Do not install it on a PC currently being rented.
