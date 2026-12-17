# Agent Desktop 0.3.9 — 3-Minute StarDesk Credential Auto-Sync

- **Status:** BUILT_CI_PASS — Windows x64 installer generated and independently checked; physical GTX1050 Ti test pending. Not production-approved.
- **Date:** 2026-12-18 (Asia/Jakarta)
- **Repository:** anigamesready/Billing_stardesk_custom
- **Working branch:** feature/agent-desktop-039-sync-3min-20261218
- **Prior Agent candidate:** 0.3.8, feature/agent-desktop-038-floating-coin-20261217
- **Prior Agent final code/test SHA:** 07d754e568e80ee2ea5381a40486aec000302f12
- **0.3.9 code/test SHA after first CI correction:** d84a53572f18e40b03500aeed8eb4c47fc151fac
- **PR:** [#39 draft — Agent Desktop 0.3.9](https://github.com/anigamesready/Billing_stardesk_custom/pull/39)
- **CI:** [Run #50117358145 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50117358145), built from code/test SHA `d84a53572f18e40b03500aeed8eb4c47fc151fac`. Source-contract tests, Service/Tray publish, Inno Setup compilation, package-size check, ZIP, SHA-256 generation and both artifact uploads passed.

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

- **Installer EXE:** `Ani-Games-Ready-StarDesk-Agent-Setup-0.3.9-win-x64.exe`, 75,510,673 bytes; SHA-256 `cd606b87fb8ffa047233f6d7fca95ff56c25f524d4ce16edd490d1120617df26`. Extracted from GitHub artifact `17145443812`; the extracted EXE is byte-identical to the EXE inside the combined bundle.
- **Portable bundle ZIP:** `Ani-Games-Ready-Agent-Desktop-0.3.9-win-x64.zip`, 181,903,529 bytes; SHA-256 `913f4ee25c7cb9847b5ceb51d687885f04a58850754a3f694c5450770aff5320`.
- **GitHub artifacts:** standalone installer `17145443812`; combined installer + portable bundle `17145532013`; both expire 2027-01-16.
- **CI validation:** source-contract suite, Service/Tray win-x64 publish, Inno Setup EXE compilation, minimum-size check, portable ZIP creation, checksums and both uploads all PASS in run `50117358145`.

## Remaining physical validation

- Verify Service, Shared status default, Tray, installer, README, workflow and tests all report 0.3.9.
- Physical GTX1050 Ti (or dedicated test PC) test: first Agent startup with StarDesk already open; startup with StarDesk hidden/tray; periodic sync at 3 minutes; immediate sync after clean session end; immediate sync after durable STOP; no Copy & Share during ACTIVE/UNKNOWN; partial capture and API/pipe failure retry; unchanged fingerprint no duplicate DB write; confirm Admin sees StarDesk ID synchronized.
- Confirm floating Coin panel, STOP/Shutdown, one-time minimize, X guard, session guard, Coin meter, pairing recovery and WoL Relay still work.
- Verify Service, Shared status default, Tray, installer, README, workflow and tests all report 0.3.9.
- Physical GTX1050 Ti (or dedicated test PC) test: first Agent startup with StarDesk already open; startup with StarDesk hidden/tray; periodic sync at 3 minutes; immediate sync after clean session end; immediate sync after durable STOP; no Copy & Share during ACTIVE/UNKNOWN; partial capture and API/pipe failure retry; unchanged fingerprint no duplicate DB write; confirm Admin sees StarDesk ID synchronized.
- Confirm floating Coin panel, STOP/Shutdown, one-time minimize, X guard, session guard, Coin meter, pairing recovery and WoL Relay still work.

Do not label the candidate LIVE_VERIFIED or production-approved until CI and physical PC tests both pass. Do not install it on a PC currently being rented.
