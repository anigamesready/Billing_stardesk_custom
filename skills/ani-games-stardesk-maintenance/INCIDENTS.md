# StarDesk Maintenance Incident Log

Append new incidents; do not rewrite history. Every record distinguishes root-cause evidence, code correction, and the level of validation actually completed.

## INC-2026-12-14-001 — UIA UNKNOWN bypassed session authorization check

- **Date:** 2026-12-14
- **Subsystem:** Windows Agent Tray / StarDesk UI Automation / session guard
- **Symptom:** StarDesk showed an external controlling device and a row-level `Disconnect` button, but Session Guard did not reliably verify whether the remote session was registered in the Coin DB. The probe returned early whenever UI Automation marked the session state UNKNOWN.
- **Root cause:** The Tray's UNKNOWN branch did not call the authoritative `androiddb_v0_agent_session_context` flow. It therefore failed to reconcile the visible external controller with a DB-authorized connected Coin session.
- **Correction:** Added detection of an exact row-level Disconnect control as a signal to query DB authorization; added Service-side `session_guard_probe`; reconciled the result against the DB's active connected Coin session and durable STOP. DB session context now validates that the referenced rental row is actually `connected` and bound to the same Agent/PC.
- **Evidence:** Integration branch `fix/session-safety-056-integration-20261214`; Agent source-contract tests and PostgreSQL DB040/042/048/055 scenario passed in GitHub Actions run 49206477787.
- **Validation level:** Source contracts + disposable PostgreSQL PASS. **Physical PC/StarDesk UI test not yet performed.**
- **Prevention:** Every future change to UNKNOWN handling must test both UIA UNKNOWN with a valid DB session and UIA UNKNOWN with no valid DB session. UNKNOWN must never be accepted as IDLE or as authorization.

## INC-2026-12-14-002 — Coin STOP delivery lagged behind the DB meter

- **Date:** 2026-12-14
- **Subsystem:** DB Agent pulse / Windows Service / Tray local monitor pipe
- **Symptom:** Coin meter and STOP were separate polling paths, so a STOP created by the DB could take another polling interval to reach the visible StarDesk window.
- **Root cause:** The Service fetched pending STOP on a separate monitor-pipe request path instead of including the session context in the existing DB pulse; Tray polled that path at 15-second intervals.
- **Correction:** Extended the DB pulse to return session context and durable STOP; Service caches STOP from the regular DB pulse and serves it over the local pipe; Tray's local pipe poll is 1 second. Added DB `projected_end_at` and `server_time`; Service computes the remaining interval from the DB clock delta and schedules a targeted pulse near projected Coin exhaustion. Final debit/settlement still occurs in the DB meter tick.
- **Evidence:** Full PostgreSQL disposable run 49206451970 passed exact-zero, meter continuity across UNKNOWN/monitor loss, session context, projected Coin time, durable STOP, and confirm-stop scenarios. Windows source contracts and the Windows x64 Service/Tray publish and installer workflow 49206366436 succeeded.
- **Validation level:** Source contracts + disposable PostgreSQL PASS + Windows x64 build/package PASS. **Physical time-to-disconnect and exact UI response not yet tested on the user's PC.**
- **Prevention:** Keep normal DB pulse cadence bounded; use DB-projected time for a targeted pulse and local IPC for fast Tray delivery. Never add one Worker/Cloudflare request per local polling tick.

## INC-2026-12-14-003 — Session ID pointer could be mistaken for an authorized session

- **Date:** 2026-12-14
- **Subsystem:** DB `agent_session_context` / session guard
- **Symptom:** A non-null `active_coin_session_id` could be stale even when its referenced rental row was no longer connected.
- **Root cause:** Treating the Agent device's active-session pointer as sufficient authorization does not prove the underlying rental session is still connected, or still belongs to the same Agent and PC.
- **Correction:** DB session context now looks up the rental row by session ID and validates Agent device ID, rental PC ID, and `status='connected'`; only then returns `active_coin_session_id` as authorized. PostgreSQL smoke test now leaves a stale pointer to an ended session and asserts it is not authorized.
- **Evidence:** PostgreSQL full scenario run 49206451970 and 49206477787 passed.
- **Validation level:** Disposable PostgreSQL PASS. **Live DB check and physical PC session test remain outstanding.**
- **Prevention:** Whenever authorizing session state, join/validate the underlying connected rental row, not just an Agent/session flag or cached pointer.

## INC-2026-12-14-004 — Global Disconnect action must not be used for a single rental PC

- **Date:** 2026-12-14
- **Subsystem:** Windows Agent Tray / StarDesk UIA
- **Symptom:** StarDesk exposed both a global `Disconnect All Sessions` control and an individual row-level `Disconnect` button. A global action would interrupt unrelated controllers on the same StarDesk/network instance.
- **Root cause:** Broad button matching and treating multiple disconnect controls as interchangeable can target more than the current rental session.
- **Correction:** The Agent's allowed labels are row-level Disconnect variants only; global Disconnect All Sessions is excluded. Candidate ambiguity fails closed; no click is made unless there is exactly one candidate.
- **Evidence:** Agent contract tests passed in the current integration workflow.
- **Validation level:** Source contract PASS. **Target-row selection and other-user isolation still require physical PC test with more than one external session/device.**
- **Prevention:** Test with multiple visible sessions and prove only the target row is disconnected. Never add global Disconnect All Sessions to an automation allowlist.

## INC-2026-12-14-005 — DB056 metadata must be preserved by DB055 repair

- **Date:** 2026-12-14
- **Subsystem:** Termux updater / PostgreSQL migration preflight and postflight
- **Symptom:** The original DB055 updater expected the older DB048 source marker and would reject or mishandle a live installation already advanced to WOL Multi-PC DB056.
- **Root cause:** The updater's accepted baseline did not include the current DB056 source marker, even though the schema marker remains the DB048 Agent pulse schema.
- **Correction:** DB055 preflight accepts the DB048 schema marker with source `WOL_MULTI_PC_056` as well as the explicitly supported DB048 baseline; migration preserves the existing source marker; postflight checks marker retention. Updater is pinned to the exact migration blob and starts with audit mode.
- **Evidence:** PostgreSQL full scenario passed while preserving `androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056`; Termux shell syntax and source contracts passed.
- **Validation level:** Disposable PostgreSQL + script syntax PASS. **Live Redmi audit and backup not yet performed.**
- **Prevention:** Before changing a migration, inspect the exact installed `schema_version` and `source_ref`; never infer them from branch names or hard-code an older marker as the only acceptable baseline.

## INC-2026-12-14-006 — CI source tests did not catch compile and SQL block-placement errors

- **Date:** 2026-12-14
- **Subsystem:** Build pipeline / migration postflight
- **Symptom:** An Agent UIA helper was called before its method existed, and a DB postflight variable assignment was placed in the preflight block where the variable was not declared. Earlier contract-only checks did not catch these implementation errors.
- **Root cause:** Source-string assertions were treated as sufficient without running the actual Windows compiler and full PostgreSQL migration path early enough.
- **Correction:** Added the missing UIA helper after compiler diagnostics; moved the session-context function-definition check to postflight; expanded validation to include actual win-x64 Service/Tray publish and full PostgreSQL scenario.
- **Evidence:** The compile/publish and installer workflow 49206366436 succeeded; PostgreSQL full scenario runs 49206451970 and 49206477787 succeeded.
- **Validation level:** Windows build/package + disposable PostgreSQL PASS.
- **Prevention:** Never accept source-contract PASS alone. Require Windows publish and real PostgreSQL smoke with preflight, apply, postflight, and functional assertions before declaring a patch build-ready.

## OPEN-2026-12-14-007 — Final 0.3.6 source parity and live deployment not yet established

- **Date:** 2026-12-14
- **Subsystem:** Release provenance / live Redmi / physical Agent
- **Open item:** The repository branch used for this integration contained Agent 0.3.4 source before it was versioned as the 0.3.5 repair build. A separately installed/user-held final 0.3.6 build has not yet been compared file-for-file/feature-for-feature with this source. The generated 0.3.5 artifact must not be assumed to be a drop-in replacement for 0.3.6 until that baseline is verified.
- **Next validation:** Compare the user's actual final 0.3.6 installer/source with this branch; audit live Redmi DB metadata and backup; then test on one PC with a valid registered session, an unauthorized session, exact-zero Coin, and two simultaneous StarDesk controllers to prove target-only disconnect.
- **Prevention:** Version labels are not provenance. Verify actual release artifact/source and feature parity before building or installing a replacement.


## INC-2026-12-17-008 — Agent 0.3.8 release metadata and floating-panel safety checks were incomplete

- **Date:** 2026-12-17
- **Subsystem:** Windows Agent Tray / release packaging / CI
- **Symptom:** The 0.3.8 candidate Service source identified itself as 0.3.8, but Service and Tray project metadata, installer filename/version, workflow publish flags and artifact names still identified as 0.3.6. The new floating-panel contract test was not included in the workflow test command or path filters. The work-area clamp could leave the nominal panel controls larger than a small work area. The close-button guard could also fail to swallow the paired mouse-up after minimizing StarDesk, and shutdown scheduling treated successful process start as success without checking the exit code.
- **Root cause:** The feature was added across code, packaging and workflow in separate commits without one final release-metadata alignment check. UI sizing used a minimum floor instead of adapting the compact controls to the actual working area. The low-level mouse guard assumed StarDesk stayed foreground after it minimized itself. Shutdown code did not distinguish process launch from a successful Windows command.
- **Correction:** Aligned Service/Tray project versions, installer version/output name, README and build workflow to 0.3.8; added the floating panel contract test to workflow path filters and test invocation; changed the panel to auto-compact and size its meter/restore/cancel controls within the actual working area; matched the paired X mouse-up against the captured close-button rectangle; and required shutdown.exe and /a process exit code 0 before changing countdown state. The first PR CI run correctly caught that the new panel branch had removed the approved 0.3.6 one-time StarDesk minimize behavior. That behavior was restored with its persisted per-session GUID guard; the separate topmost Coin panel remains visible, and an operator's manual StarDesk restore is not repeatedly overridden. The next CI run exposed four source-contract assertion mismatches (not compile errors): Coin GUID equality direction, extraction boundary for the confirm_stop local-pipe action, the expected release version, and the expanded idempotent minimize guard. Those assertions were corrected to match the actual code contracts.
- **Evidence:** Dedicated branch feature/agent-desktop-038-floating-coin-20261217; implementation commits include c72fa4e624843ced1881ae3855b306346cfad381, 5f1975680dcbd9b9bb18de09abada25e90447dde, e4a19adc870ab93e8bc6a5580b98a58c346e1dad, 9e262bd2e6211501f33b803f7f0433e6d991c854, and 7226cefa9a44e35f38a56796cc3e0544b95a3ada.
- **Validation level:** Final source-contract + Windows x64 Service/Tray publish + Inno Setup EXE compile + package verification + artifact upload passed in workflow run 49962083154 on SHA 07d754e568e80ee2ea5381a40486aec000302f12. The installer is 75,522,070 bytes; independently computed SHA-256 is 6fb1f4057edb8cf23e2615a07dd87256f3fb1658b7dc8c41efde5d27ebdd5791. Physical PC test remains pending. No DB or live Agent mutation was performed.
- **Prevention:** For every release, compare code constant, project metadata, installer metadata, workflow package names, README and tests as one version chain; require every new test to run in CI. Test compact panel and shutdown behavior against actual Screen.WorkingArea sizes, and validate command exit status rather than process creation.

## OPEN-2026-12-17-009 — Rental User ID is absent from the Agent session-context contract

- **Date:** 2026-12-17
- **Subsystem:** Windows Agent / read-only DB session context
- **Open item:** The current androiddb_v0_agent_session_context response provides the authorized rental session UUID, projected end time, host state and durable STOP context, but no renter-facing User ID/account code. The Agent local pipe therefore returns user_id=null; showing the session UUID as User ID would be misleading.
- **Current handling:** Floating panel displays an explicit "User ID belum tersedia dari data sesi Agent" placeholder. No DB migration, API/RPC change, extra network read, or local inference is added in this Agent-only change.
- **Next validation:** A future separately approved read-only contract may expose the display-safe renter code. Until then, treat the User ID field as unavailable.
- **Validation level:** Existing DB migration/source contract inspected; no live database call performed.


## INC-2026-12-18-010 — GTX1050 Ti Agent reported ONLINE but StarDesk credentials remained unsynchronized

- **Date:** 2026-12-18
- **Subsystem:** Windows Agent Tray / StarDesk Copy & Share auto-sync
- **Observed symptom:** The client PC inventory showed the GTX1050 Ti Windows Agent ONLINE and UI Monitor ONLINE, while StarDesk ID remained absent and the client displayed "DATA STAR DESK BELUM TERSINKRON". No GTX1050 Ti Agent runtime log or physical trace was collected, so the exact runtime capture failure is still OPEN.
- **Verified source causes in Agent 0.3.8:** Credential auto-sync was still configured at five minutes. `EnsureStarDeskReadyAtStartupAsync` launched/activated StarDesk and called a passive probe but did not explicitly request an immediate Copy & Share sync. A clean session end set `pendingSyncAfterIdle`, but `RefreshInviteIfDueAsync` still enforced the normal five-minute last-sync interval and ignored that pending flag. The auto-sync path also did not require positive UIA proof of the exact Start Session page before Copy & Share.
- **Correction in 0.3.9 candidate:** Set the periodic interval to three minutes; use a one-second local scheduler without adding one-second API/DB polling; request immediate sync after verified startup IDLE and Start Session; make clean DB session end and confirmed durable/panel STOP bypass the ordinary cadence; retain the separate one-minute retry deadline; require UIA IDLE, visible window, Start Session page proof, parsed Copy & Share pair, and all three fields before writing; preserve fingerprint suppression and the existing AES-256-GCM pairing RPC.
- **Scope:** Agent Service/Tray version metadata, Tray auto-sync logic, tests, README, Windows build workflow and release documentation only. No migration, database data, RPC schema, API route, Cloudflare Worker/secret, Relay, Termux service, Admin APK, Remote APK or Partner APK was changed.
- **Evidence:** Branch `feature/agent-desktop-039-sync-3min-20261218`; initial source-contract CI run 50117061605 caught one test signature mismatch (the implementation passes the cancellation token); assertion was corrected. Final workflow run 50117358145 succeeded on code/test SHA `d84a53572f18e40b03500aeed8eb4c47fc151fac`, including source contracts, Windows x64 Service/Tray publish, Inno Setup EXE compilation, package verification and both artifact uploads. Installer size: 75,510,673 bytes; independently verified EXE SHA-256: `cd606b87fb8ffa047233f6d7fca95ff56c25f524d4ce16edd490d1120617df26`.
- **Validation level:** Source-contract PASS; Windows x64 Service/Tray, installer EXE, portable ZIP, SHA-256 and artifact upload PASS. Physical GTX1050 Ti test pending. No live DB or live Agent mutation was performed.
- **Prevention:** Test every distinct auto-sync trigger (startup, periodic cadence, clean ENDED, durable STOP), the one-minute retry, and strict ACTIVE/UNKNOWN blocking. Require exact UIA Start Session evidence and all three credential fields before calling the existing encrypted pairing RPC. A source test must not be confused with a physical PC capture test.
- **Open item:** After 0.3.9 is installed on a dedicated/test GTX1050 Ti, capture the Agent status label for success/failure and verify the Admin inventory changes from StarDesk ID absent to synchronized. Do not infer this from CI alone.


## INC-2026-12-18-011 — Agent Desktop 0.3.9 makes Windows gaming workload feel severely heavy; floating actions overlap

- **Date:** 2026-12-18
- **Subsystem:** Windows Agent Tray / StarDesk UI watcher / Coin panel
- **Observed symptom:** User reports that Windows becomes very heavy/uncomfortable for gaming after starting the Agent. Screenshot shows the Agent floating Coin panel with a narrow control strip overlapping between STOP SESI and SHUTDOWN. The screenshot does not include Task Manager, CPU, RAM, disk I/O or process timing measurements; exact runtime contribution and percentage impact remain unmeasured.
- **High-confidence source causes found in 0.3.9:**
  1. StarDeskWindowEventWatcher installed global WinEvent hooks (PID 0/thread 0), observing window events from all games, launchers and overlays, then opening Process objects to reject unrelated events.
  2. StarDeskUiCapture.FindStarDeskWindows enumerated all Windows processes on every passive probe.
  3. Each regular UIA probe traversed up to 6,000 descendants to build a snapshot, then made a second independent descendant scan for the external Disconnect button.
  4. The passive watchdog enabled OCR/Tesseract fallback, which captures windows and performs image processing during routine monitoring.
  5. Several local Tray timers ran every 1–2 seconds for tasks which rely on a 15-second Service DB cache or do not need that cadence.
  6. The remembered StarDesk executable path was inspected and rewritten repeatedly even when unchanged.
  7. Coin label text was reapplied every refresh and compact countdown layout could allocate Font objects; the STOP/SHUTDOWN/BATALKAN controls used overlapping fixed coordinates.
- **Correction in 0.3.10 candidate:** WinEvent hooks are scoped to StarDesk PIDs; process discovery is exact-name only; UIA external-control detection reuses the first snapshot; passive OCR is disabled while UNKNOWN remains fail-closed; local UI timers are reduced to 5–15 seconds as appropriate; non-destruction StarDesk events are coalesced; executable-path inspection is throttled to one minute and file writes occur only on path change; Coin panel redraw skips unchanged text and reuses compact fonts; action rows are mutually exclusive with a dedicated compact BATAL button; Coin display is shortened to two decimals without local billing arithmetic.
- **Database/billing safety preserved:** Existing Service DB pulse remains 15 seconds with the existing 250ms near-zero safety path; no Coin calculation/settlement is moved to Windows. Positive UIA evidence, UNKNOWN handling, targeted Disconnect, db_clean confirmation and Shutdown abort remain unchanged.
- **Scope:** Windows Service/Tray, floating panel, installer metadata, tests, README, workflow and release documentation only. No database migration/data, API route/RPC contract, Worker, Cloudflare secret, Relay, Termux, Admin APK, Remote APK or Partner APK was changed.
- **Evidence:** Dedicated branch `fix/agent-desktop-0310-lightweight-ui-20261218`; final code/test snapshot `b55bd30fcfaa60647a31d72f50508f0a1b6ac442`. Initial CI failures were test-contract mismatches (layout test still expected the old overlapping cancel button, escaped RegExp syntax and stale 1-second timer expectations); assertions were corrected without relaxing runtime safety. Final workflow #50155930996 succeeded: source contracts, Windows x64 Service/Tray publish, Inno Setup, package verification, ZIP, SHA-256 and both artifact uploads all PASS. Installer size: 75,513,489 bytes; verified EXE SHA-256: `d87222563ce85b67b7ad674825eeb5dfaf4f1985ebeae90852cae35ad438c1fb`; portable ZIP SHA-256: `77c66a3cf2ab40bf6305f2b53bafd5ea8e83483ab7ce3bcf22a3b6df966fa16e`.
- **Validation level:** Source contracts, Service/Tray x64 compile, installer, ZIP, SHA-256 and artifact upload PASS. Physical PC CPU/RAM/gameplay comparison remains pending; no percentage performance saving is claimed. No live Agent or DB was modified.
- **Prevention:** Measure baseline vs Agent idle vs game-running CPU/RAM on the same PC with Task Manager/Performance Monitor. Keep expensive UIA/OCR off routine polling; scope events to StarDesk only; preserve DB's 15-second and near-zero safety cadence. Require a physical gameplay test and floating-panel click/overlap test before production approval.


## INC-2026-12-19-012 — Coin panel z-order interferes with fullscreen gameplay; passive UIA fallback remains costly

- **Date:** 2026-12-19
- **Subsystem:** Windows Agent Tray / Floating Coin Panel / StarDesk UI Automation
- **User-reported symptom:** When a game enters fullscreen and obscures the Coin meter, the game may be force-minimized. User also requests lower Agent overhead and reliable STOP/SHUTDOWN so no rental remains stuck.
- **Verified source-level trigger:** The 0.3.10 candidate kept the panel topmost (including `WS_EX_TOPMOST`) and called `ShowForSession()` from every 5-second panel-cache refresh. `ShowForSession()` called `BringToFront()` on each refresh. This is a credible z-order interference path even though the panel uses `WS_EX_NOACTIVATE`; the exact runtime Windows/game interaction still requires physical reproduction.
- **Candidate correction:** Add foreground-monitor fullscreen detection using lightweight Win32 calls; dynamically avoid `WS_EX_TOPMOST`, hide the panel and clear topmost while a fullscreen foreground window covers its monitor, and stop raising the panel on every cache refresh. A 500ms Win32-only guard handles transitions; it does not invoke UIA/OCR or network/DB calls.
- **Additional performance correction:** Increase the passive UIA watchdog fallback from 5s to 15s and align the local probe throttle. StarDesk WinEvents remain event-driven/debounced, and the existing DB pulse/near-zero meter safety cadence is unchanged.
- **STOP/SHUTDOWN audit:** Existing STOP remains fail-closed: two stable process-absence checks or two positive UIA IDLE samples are required; targeted Disconnect is used (never Disconnect All); Service must confirm the durable command; panel STOP additionally verifies fresh cache and clean post-stop DB context. SHUTDOWN follows confirmed DB-clean and retains Windows shutdown/cancel exit-code checks. No billing arithmetic or settlement is moved into Windows.
- **Branch / evidence:** `fix/agent-0311-fullscreen-stop-safety-20261219-docsbase`; implementation commits include `d2342f0f245c99659e7728fd9a95dd50ae7d1485`, `b290b4d63be59a9b70c115177426760b0d9e7b6f`, `f4fdcd55b24086031539f2645dfd0cfd2f83e162`, and contract-test commit `31066586a52f0f74362d0f518ea6647c86e30a7a`.
- **Validation level:** Initial CI run #50403832812 failed only because two existing tests still expected the previous 5-second watchdog; those stale assertions were corrected. Follow-up run #50403946684 passed all source-contract tests and Windows x64 Service/Tray publish plus Inno Setup installation; installer/package verification is still in progress. Physical fullscreen/gameplay/STOP/SHUTDOWN validation is pending. Do not label fixed in production.
- **Prevention:** Include exclusive fullscreen and borderless fullscreen in physical acceptance; assert no foreground activation, no game minimize, and panel hide/reappear behavior. Capture CPU/RAM and UIA probe duration. Keep STOP pending on UNKNOWN or failed DB confirmation; never auto-clear session state based only on panel disappearance.


## INC-2026-12-19-013 — Popup STOP disconnected the stream but stale rental pointer/user display could remain

- **Date:** 2026-12-19
- **Subsystem:** Windows Agent Tray / Service named pipe / Android DB rental session context
- **Observed symptom:** User reports that popup STOP disconnects the remote renter but an ID/session/rental indicator remains active; SHUTDOWN did not prove the entire DB rental was closed first; next popup could still show the previous renter.
- **Verified source gap:** Agent Service previously accepted an ENDED event as db_clean when it was merely ignored. That could hide a stale-event or session-pointer mismatch. The UI also kept cached panel session/balance fields unless a later pulse refreshed to IDLE.
- **Correction in Agent 0.3.11 candidate:** Service now accepts ENDED only when the row status is ended, `termination_status='confirmed'`, there is no active session pointer or pending STOP, and host state is idle. Popup STOP/SHUTDOWN re-read a fresh session context after DB cleanup; SHUTDOWN is scheduled only after the same DB-clean gate. Confirmed logout clears panel/session/balance display before next renter; changing session GUID clears old UI immediately.
- **DB repair:** New function-only migration DB057 reconciles a NULL/stale Agent pointer from the actual connected `coin_rental_sessions` row for the same Agent+PC, then delegates to existing v2 event logic so the existing DB settlement path closes the correct row. After no connected rental and no durable STOP remain, it clears a terminal stale pointer/host state to idle. It never clears the pointer while a STOP command is pending. Existing RPC signatures and WOL_MULTI_PC_056 metadata are preserved.
- **Standby behavior:** StarDesk idle Force Top uses HWND_TOPMOST with SWP_NOACTIVATE. Passive restore is non-activating and does not run while a fullscreen game is foreground. Explicit user-requested STOP retains the ability to foreground the StarDesk instance for target-row Disconnect. Auto-Minimize remains one time per new session GUID.
- **Evidence:** Branch `fix/agent-desktop-0311-stop-session-cleanup-20261219`; added `tests/agent-stop-popup-0311-contract.test.mjs` and extended PostgreSQL smoke `tests/stardesk-session-safety-055-postgres-smoke.sql`. Implementation includes migration `057_agent_stop_session_reconciliation.sql`, stricter Service db_clean, popup clear-state and idle topmost guard.
- **Validation level:** Windows x64 source-contract/build/package CI PASS in run #50433418967; PostgreSQL 16 DB055+DB057 recovery/ENDED smoke PASS in run #50433418980; audit-first Termux updater bash syntax/source contracts/PostgreSQL regression PASS in run #50434819631. Physical fullscreen/STOP/SHUTDOWN/new-renter acceptance remains pending. No DB migration applied to the live phone and no Agent installed on a customer PC. Do not mark production fixed until physical acceptance completes.
- **Prevention:** A Disconnect is not logout. Never clear UI state or schedule PC shutdown unless the rental row itself is terminal-confirmed and the refreshed Agent context contains no connected rental or pending STOP. A successful/ignored RPC response alone is not evidence of a clean rental.


## INC-2026-12-21-016 — Agent 0.3.12 missing DB-gated Start Session bootstrap and nested-menu discovery

- **Subsystem:** Windows Agent Desktop / StarDesk 2.0 UI discovery / credential capture.
- **Symptom:** Agent 0.3.12 could restore the StarDesk process and verify the parent Remote Support surface, but it did not always expand the Remote Support group and select the Start Session child. When the visible StarDesk screen returned UIA UNKNOWN, the current probe had no fresh-DB-gated navigation-only bootstrap, so the required page could remain undiscovered and pairing capture could be delayed.
- **Root cause:** The 0.3.12 source's ReadPartial path permitted navigation only when the first UIA sample was already known IDLE. Its Remote Support selector handled SelectionItem/Invoke patterns but not the StarDesk 2.0 ExpandCollapse parent. The earlier navigation-only UNKNOWN bootstrap was present in a historical branch but was not retained in the 0.3.12 candidate.
- **Correction in 0.3.13 candidate:** Add bounded expansion/selection for Remote Support > Start Session; add a separate Start Session page proof; allow navigation-only UNKNOWN bootstrap only after a fresh local Service pulse cache proves host_state=idle, no active Coin session and no durable STOP. Recheck ACTIVE markers after navigation. Copy & Share remains gated by a visible, verified Start Session page and positive UIA IDLE; no clipboard capture or DB write is allowed in UNKNOWN/ACTIVE.
- **Scope:** Agent UI discovery/capture only. No PostgreSQL, API/RPC, DB session/Coin logic, Admin APK, Remote APK, Partner APK, WoL Relay, pairing identity or DPAPI storage change.
- **Validation:** Windows CI run #50665984388 passed all 101 source-contract tests (0 failed), Windows x64 Service/Tray publish, Inno Setup compile, package integrity and artifact uploads. Built source SHA `df9c109d288e1104fbc56774ea464ef6fb0d8a3b`. Physical StarDesk 2.0 PC acceptance remains pending; this is not LIVE_VERIFIED.
- **Prevention:** Keep the navigation bootstrap separate from billing state. A visible route is never by itself proof of IDLE; the active controller markers and a fresh DB session context must continue to dominate capture authorization.

## INC-2026-12-21-017 — Admin Auto Sleep/Hibernate timer was configured while Windows remained held awake

- **Date:** 2026-12-21
- **Subsystem:** Admin Agent command / DB050–051 / Windows Agent power guard
- **Observed symptom:** Admin exposes Auto Sleep/Hibernate settings and accepts timer values, but a PC can remain awake indefinitely after configuration.
- **Verified source-level cause:** The Admin command sets Windows power-plan timeout values, while a separate Agent power-guard thread calls SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED) whenever preventSleep=true. That execution-state request suppresses idle sleep independently of the configured power-plan timer. Agent treats a missing/unknown server power_guard as fail-closed (keep awake). DB051 sets the guard when a Coin session is requested/connected, or when any Remote Play session is starting/active and unsettled.
- **Additional deployment-path defect:** Migration 050's baseline preflight accepted the older DB044/045/048 source labels but rejected the current DB056 source marker WOL_MULTI_PC_056. There was no current-branch Termux updater that safely applied migrations 050 and 051 to the DB056/057 baseline; the older power updater targeted the old DB044/045 baseline. The live phone's actual migration state was not queried in this task, so whether 050/051 are currently installed on the live database remains **OPEN**.
- **Guard scope limitation:** DB051's Remote Play condition is organization-wide because a proven Remote Play device ↔ Agent rental-PC relationship was not found. Consequently, one active/unsettled Remote Play session can hold every Agent PC awake. This is intentionally retained as the safe behavior; do not weaken it until a verified per-PC mapping and isolation tests exist.
- **Correction:** Agent Desktop 0.3.14 now reads back the active Windows power scheme, AC/DC Sleep and Hibernate values, and powercfg /requests after applying policy. The Admin-visible command ACK distinguishes guard RELEASED, guard ACTIVE, and missing/unknown guard; missing/active still blocks sleeping. Migration 050 now accepts WOL_MULTI_PC_056. Added backend/android-db/termux/upgrade-stardesk-agent-auto-power-051.sh, which verifies the DB056/057 marker, pins/checksums migrations 050 and 051, creates and validates a PostgreSQL custom-format backup, requires typed confirmation, applies both migrations under the DB owner role, and checks RPC grants/pulse wiring without restarting PostgreSQL/API.
- **Scope preserved:** No Admin APK, Remote APK, Partner APK, Coin arithmetic, wallet/lot/ledger, rental rows, API routes, Cloudflare Worker/secrets, Relay/WOL, pairing identity or DPAPI data was changed. The Admin menu continues to call the existing power_policy RPC.
- **Evidence:** PR #50 (https://github.com/anigamesready/Billing_stardesk_custom/pull/50), merged into fix/agent-start-session-discovery-0313-20261221 at 46c95ea66f543e47cb15a9cd3b93b4a4efa9d462. Windows CI run #50687296645 — SUCCESS (https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50687296645): 106 source-contract tests passed; Windows x64 Service and Tray publish passed; Inno Setup installer compile/package verification and artifact uploads passed.
- **Artifact:** Agent Desktop installer 0.3.14, Ani-Games-Ready-StarDesk-Agent-Setup-0.3.14-win-x64.exe, 75,525,577 bytes; SHA-256 ac1d198f580cb27622a4091e1ebe9801a4107a5d918021d4098968d5bf9d7f71. Installer ZIP artifact ID 17390442762, outer ZIP SHA-256 034b1ca56dc987ea34e90964424669fb8ae07cfc20d6ee55b4a4b9f40a315382; expires 2027-01-19. Combined artifact ID 17390951352; expires 2027-01-19.
- **Validation level:** Source contracts + Windows x64 Service/Tray build + installer/package + artifact upload PASS. The downloaded EXE's SHA-256 was independently checked against the extracted file. **Live Termux audit/migration, Agent installation, powercfg runtime ACK, and physical Sleep → Wake → Hibernate acceptance remain pending.** CI PASS does not mean LIVE_VERIFIED.
- **Prevention:** Treat "timer saved" and "PC is eligible to sleep" as separate states. Every power-policy ACK must report the active server guard and Windows readback/blockers. Before applying power migrations, inspect the exact live DB056/057 marker and active sessions, audit and verify a backup, then run the pinned 050→051 updater. Never disable a rental safety guard simply to force Sleep.


## INC-2026-12-21-018 — Windows automatic sleep was blocked and StarDesk disconnect could leave Coin session unresolved

- **Date:** 2026-12-21
- **Subsystem:** Windows Agent Service / Tray / StarDesk UI Automation / DB power policy
- **Symptoms:** Admin Auto Sleep/Hibernate values were configured but StarDesk/StarDeskServer still held Windows awake with SYSTEM/AWAYMODE/DISPLAY requests. Separately, a renter could disconnect directly in StarDesk while the Agent Tray kept sending its one-second monitor heartbeat; if the changed screen was not recognized by UIA, the Agent stayed ACTIVE/UNKNOWN and the DB Coin session could remain connected.
- **Verified causes:** Agent 0.3.14 only changed Windows AC/DC automatic standby timeouts; it had no Agent-owned idle countdown. Its separate SetThreadExecutionState hold-awake thread correctly protected an active/unknown rental but made Windows automatic idle timeout an unsuitable scheduler. Tray liveness did not prove remote renter liveness. The old UNKNOWN path had no bounded escalation probe.
- **Correction candidate — Agent 0.3.15:** DB058 adds persistent per-Agent `agent_power_policies`, preserving old Admin `power_policy` settings via backfill. Heartbeat returns the DB-owned policy after Service restart. The interactive Tray reads `GetLastInputInfo`; the Service owns the countdown. It disables Windows automatic standby AC/DC only after reading a valid DB policy, and requests Sleep via existing `SetSuspendState` with `forceCritical=false` after a final authenticated DB power-context check. Coin session, pending STOP, non-idle host, stale policy/DB/Tray, UIA ACTIVE/UNKNOWN, fullscreen, missing input observation, and any unsettled Remote Play session all block Sleep. Hibernate remains the Windows HIBERNATEIDLE AC/DC transition after Sleep; a 60-second quiet grace follows resume.
- **Disconnect recovery candidate:** Previously authorized sessions that transition to UIA UNKNOWN get a bounded 2-second targeted probe. After at least 5 seconds of UNKNOWN, local OCR may run with `allowCopy=false`; IDLE still needs two spaced UIA samples or three OCR samples. Only the existing `ended` flow can settle, and only after fresh DB context returns `db_clean=true`. Local input idle, missing HWND/button, and UNKNOWN never mean rental ended.
- **DB/API scope:** DB058 adds only persistent power policy and a read-only final power-context RPC; server.mjs adds that authenticated RPC to the existing allowlist/rate limiter. DB056 metadata `androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056` is preserved. Coin ledger/lots/wallet, rental rows, tariff, settlement arithmetic, Android APKs, Relay/WoL, Agent identity and DPAPI pairing are untouched.
- **Risk retained intentionally:** DB051 Remote Play guard remains organization-wide because no proven Remote Play device ↔ Agent rental-PC mapping exists. One unsettled Remote Play session may keep every PC awake. Do not narrow this without mapping proof and multi-PC isolation tests.
- **Branch / baseline:** `fix/agent-idle-power-disconnect-0315-20261221`, parent `fix/agent-start-session-discovery-0313-20261221` at exact 0.3.14 base SHA `3fbdd747cc97803725cc5a9fb7ff022c68ee71b3`. The original 0.3.14 branch/build remains untouched for rollback.
- **Implementation files:** Agent Service, Tray, local pipe client, DB058 migration, API RPC allowlist, and the audit-first DB058 Termux updater.
- **Validation state at incident entry:** Source patch and contract suite exist; Windows compile/CI, disposable PostgreSQL apply/postflight, Termux shell check, API restart/health, artifact checksum and physical Sleep → Wake → Hibernate/disconnect acceptance are not yet verified. No live Termux DB, API or rental PC has been modified. State is **CODE_CANDIDATE / NOT LIVE_VERIFIED**.
- **Required acceptance:** Verify all inherited 0.3.14 feature contracts/build chain; run a fresh read-only DB audit and create a verified backup before DB058 apply on DB056/057; then test on one dedicated idle PC: disconnect and UIA UNKNOWN/OCR recovery, next renter, STOP/SHUTDOWN, no cross-PC impact, Agent-owned Sleep, wake, Hibernate transition, input reset, fullscreen block, DB/Tray offline block, and Remote Play guard.
- **Prevention:** Never equate a saved timeout with Sleep eligibility or Agent monitor liveness with renter session liveness. Sleep needs independent input/UI evidence plus authoritative clean DB context. Rental settlement needs positive disconnect evidence and DB confirmation.



## 2026-12-22 — Agent 0.3.16: Start Session navigation, Auto Sleep and DB058 updater

- **Baseline:** `fix/agent-idle-power-disconnect-0315-20261221` @ `8d5c4d0d`. Found by source audit; not reproduced on a physical PC.
- **Start Session never clicked:** the click was gated behind `IsRemoteSupportPage`. Expanding Remote Support does not change the page. Fix: navigate from any page, verify the page body.
- **Auto Sleep could never fire:** the `finally` block of `TryExecuteIdlePowerCountdown` set a 60 s cooldown and reset eligibility on every 1 s tick. Also a clean boot (`previousSessionActive == null`) and every verified-IDLE probe reported UNKNOWN.
- **Repeat suspend:** added one-suspend-per-idle-cycle latch (re-armed by new input, rental, or Admin policy save). Admin Sleep/Hibernate command expiry 7 days -> 3 minutes.
- **DB058 updater always stopped:** it searched `pg_get_functiondef` for a marker that lives in a comment outside the function. Rule: verify markers against a real applied database.
- **Evidence:** CI contract set 122/122 locally; DB058 applied twice and pulse/power-context called on a PostgreSQL 16 test fixture (not the live DB). **Not compiled (no .NET SDK), not tested on Windows or Termux.**


## INC-2026-12-22-019 — DB058 updater rejected a live API because it probed the wrong health route

- **Date:** 2026-12-22
- **Subsystem:** Termux DB058 updater / StarDesk Android DB API
- **Observed evidence:** The Termux service manager reported `stardesk-custom-v0-api` running, the Node API process was present, and connections to `127.0.0.1:8789` succeeded. `GET /healthz` returned HTTP 404 and the API access log recorded that exact 404. Other authenticated RPC and WoL requests in the same log window returned HTTP 200.
- **Verified source-level cause:** The deployed API source defines `GET /health`, not `GET /healthz`. The `/health` handler runs `SELECT 1` against PostgreSQL and returns the API/database status. The updater's `health_ok()` incorrectly requested `/healthz` for both the initial preflight and post-restart check, so it stopped before DB role/schema preflight. This was a health-route mismatch, not evidence that the Node API process was down.
- **Correction:** DB058 updater now first inspects the installed `server.mjs` for the implemented `GET /health` handler and its `SELECT 1` query, then probes `http://127.0.0.1:8789/health` before proceeding and again after restart. If the local source lacks that route, the updater fails closed without applying DB/API changes. Added a source-contract test and CI path/command wiring.
- **Scope preserved:** The audit attempt made no DB/schema/rental/Coin/API-file changes. The correction only changes the updater preflight/readiness check and tests/docs; it does not alter API routes, DB migration SQL, Agent RPC signatures, pairing identity, Relay/WoL, APKs or Agent behavior.
- **Validation state:** Source endpoint was verified in the repository. Windows Agent CI run #51104991640 completed SUCCESS: full Agent source-contract suite (including the new `/health` route contract), DB058 updater `bash -n`, Windows x64 Service/Tray publish, Inno Setup packaging and artifact uploads all passed. Combined artifact `17567061206`, expires 2027-01-21; standalone installer artifact `17566502278`, expires 2027-01-21. Termux CI run #51104991400 failed before the new DB058 test step because the pre-existing `stardesk-isolated-install.test.mjs` Admin read-timeout assertion did not match current Admin HTML; unrelated and not changed. Corrected live Termux `--audit` has passed DB056/057 metadata/role checks, `/health`, and service checks; reports DB058 and API power-context route absent, with active Coin `0` and unsettled Remote Play `0`. The apply phase, physical Agent installation and Sleep/Wake/Hibernate acceptance remain OPEN. Do not mark Auto Sleep LIVE_VERIFIED.
- **Prevention:** Never assume a conventional `/healthz` path exists. Inspect the exact deployed service source and use its DB-backed health route for both preflight and post-restart tests. Treat a 404 as route mismatch; confirm service health separately through the runit status, listening port, and actual implemented endpoint.


### Resolution / live apply result (2026-12-23, Asia/Jakarta)

- **DB/API apply:** The corrected updater was run with `--apply`; the required typed confirmation was entered. The DB058 migration completed through `COMMIT`. The API RPC allowlist and rate-limiter entry were added, then `stardesk-custom-v0-api` was restarted on port 8789. PostgreSQL was not restarted.
- **Pre-mutation backups:** DB dump `/data/data/com.termux/files/home/ani-games-stardesk-custom-v0/backups/agent-idle-power-058/stardesk_custom_v0-before-agent-idle-power-058-20261223-055811.dump`; API source `/data/data/com.termux/files/home/ani-games-stardesk-custom-v0/backups/agent-idle-power-058/server.mjs-before-agent-idle-power-058-20261223-055811`.
- **Post-apply audit:** DB058 state `true|true|true|true`; API power-context route/rate limiter `1|1`; Coin requested/connected `0`; unsettled Remote Play `0`; API DB-backed `/health` on port 8789 `OK`. The audit made no changes.
- **Preserved state:** DB056/057 metadata unchanged; rental, Coin lot/wallet/ledger, tariff and pairing reported untouched. No PostgreSQL restart.
- **Validation boundary:** Mark DB058 + API as **LIVE_APPLIED / AUDIT_VERIFIED**. Agent 0.3.16 remains a CI-built SAFE-TEST candidate; Admin save/readback and all physical Windows Sleep/Wake/Hibernate, disconnect and rental guard tests remain OPEN.
- **Next step:** Install only on one dedicated idle Windows PC; retain the previous Agent build and preserve ProgramData/DPAPI/pairing identity. Do not claim the full Auto Sleep problem fixed until physical acceptance is recorded.


## INC-2026-12-23-020 — Admin reported ANDROIDDB_V0_AGENT_ACK_INVALID after power-policy command

- **Date:** 2026-12-23 (Asia/Jakarta)
- **Subsystem:** Windows Agent Service / Agent command ACK / Admin Agent PC status / Auto Sleep-Hibernate.
- **Observed symptom:** Admin Agent PC tab displayed `Perintah Agent gagal: ANDROIDDB_V0_AGENT_ACK_INVALID`.
- **Verified source-level cause:** DB function `api.androiddb_v0_agent_ack` (migration 027) rejects any ACK `p_result` whose length exceeds 1,000 characters. Agent 0.3.16's `ApplyPowerPolicyAsync` concatenates active power plan, Sleep/Hibernate readback, server guard and up to 12 Windows power request lines. `ExecuteCommandAsync` passed that output directly as the `completed` ACK result. When too long, DB rejected that ACK; the catch path then wrote a `failed` ACK with the short exception name, producing the exact string shown in Admin. This is not the pairing RPC and is not evidence that DB058 failed.
- **Relevant paths:** `backend/android-db/migrations/027_windows_agent_domain.sql` ACK validation; `win-agent/Agent.Service/AgentWorker.cs` `ApplyPowerPolicyAsync` output and `ExecuteCommandAsync` success/failure ACK; `admin-androiddb-v0/app/src/main/assets/index.html` displays `state.result` for failed/expired commands.
- **Correction in Agent 0.3.17 candidate:** Add `LimitAckResult`, normalize line breaks and cap success/failure result text to 900 characters before ACK RPC. It only shortens ACK diagnostics; Windows power policy application and other commands are not changed.
- **Auto Sleep clarification:** `RunPowerGuard` is a local one-second Agent Service loop that calls `TryExecuteIdlePowerCountdown`; this countdown contains no Agent ACK call. Once eligible time expires, Agent uses authenticated `androiddb_v0_agent_power_context` and a final local recheck before calling Windows Sleep. ACK is status telemetry, not the Sleep trigger. DB final guard is intentionally retained so active/unknown rental or Remote Play state blocks sleep.
- **Preserved safety:** Coin requested/connected, durable STOP, non-idle/unknown host, unsettled Remote Play, stale policy/DB/Tray, StarDesk UIA ACTIVE/UNKNOWN, missing LastInputInfo and fullscreen foreground continue to hold the PC awake. Hibernate-after-Sleep remains HIBERNATEIDLE.
- **Scope:** Agent Service/Shared version, installer, README, workflow and contract tests only. No DB/API migration, Admin APK, Remote APK, Partner APK, billing arithmetic, rental state, Coin ledger, pairing or DPAPI modification.
- **Validation:** Agent 0.3.17 candidate branch `fix/agent-ack-bounds-idle-power-0317-20261223`; contract test added for ACK bounds + absence of ACK in countdown + one-second local loop. Windows CI run #51194749111 was in progress at incident entry; update this incident after the workflow reaches a final conclusion. Physical PC acceptance is OPEN.
- **Prevention:** Bound every Agent ACK payload below the DB contract. Treat ACK failure separately from the underlying Windows action. Never make local Sleep countdown depend on an ACK round-trip; retain the authoritative DB safety check immediately before Sleep.


### Agent 0.3.17 validation follow-up (2026-12-23)

- Initial CI attempts failed only on inherited tests that expected the previous version literal `0.3.16`. Updated five version-chain contract files to expect `0.3.17`; all their behavioral assertions remain enabled.
- Latest Windows CI run [#51194979422](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51194979422): source-contract tests PASS; Termux updater Bash syntax PASS; Service publish is still running at this checkpoint. No installer artifact has been accepted yet.
- Physical Windows installation and Sleep/Wake/Hibernate remain OPEN.


### Resolution / CI verification (2026-12-23)

- **Agent 0.3.17 CI:** [run #51194979422 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51194979422), source/test SHA `e2b637a902d366d4f0a7f3b6446e7786143f48a0`.
- **Passing gates:** new ACK bound + local countdown contract tests; inherited Agent source-contract suite; DB050/051 and DB058 updater `bash -n`; Windows x64 Service/Tray publish; Inno Setup installer/package validation; combined and standalone artifacts uploaded.
- **Combined artifact:** ID `17606220580`, SHA-256 `96eac91a7c9bb6e95625a799732faf432de5051451ed83f1358ed4c07ba6f58e`, expires 2027-01-21.
- **Standalone installer artifact:** ID `17604578010`, SHA-256 `d51d1448ec5c48566138f1d7cc51c7edb3a1a60b0d9661e0a835d537d6cd76fb`, expires 2027-01-21.
- **Status:** ACK payload fix is built and CI-verified; local countdown remains ACK-independent in source. Physical Agent install and Sleep → Wake → Hibernate + rental/Remote Play guard tests are still OPEN; do not mark LIVE_VERIFIED.


## INC-2026-12-23-021 — Popup refresh/fullscreen flicker, incomplete next-session reset, and idle Sleep final guard gap

- **Date:** 2026-12-23 (Asia/Jakarta)
- **Subsystems:** Windows Agent Tray popup, Agent Service power countdown, session STOP/END, Admin Auto Sleep, Android PostgreSQL DB.
- **User requirements:** rental popup must remain stable and preserve STOP; all confirmed session END paths must clean the local Agent and DB state and ready StarDesk Start Session for the next renter; a fully idle PC must show a 10-minute countdown then Sleep and Hibernate, without depending on ACK.
- **Source audit findings:**
  - Floating panel was repeatedly offered \`ShowForSession()\` from the 5-second panel refresh while fullscreen guard hid the panel on a 500-ms cadence. The previous guard also did not restore a popup after it became hidden. This could make renter controls appear to flicker or disappear.
  - Session END paths cleared some local state but could leave old retry/probe cooldowns and display cache. Restoration of Start Session could also throw after the DB END was committed, incorrectly making a committed END appear failed to higher-level code.
  - The DB058 final \`power_context\` gate included connected Coin, durable STOP, Remote Play and host state but did not explicitly surface an unexpired \`requested\` Coin reservation to the final Agent Sleep recheck.
  - STOP paths had redundant second session-context probes after an authoritative \`db_clean=true\` / \`confirmed=true\` response. Those extra requests could fail stale even though the DB action had already committed.
- **Changes in the Agent 0.3.18 SAFE-TEST branch:** explicit popup desired state (renter/standby/shutdown/hidden); idempotent show/refresh; fullscreen hide preserves state and restores only after two clear samples; neutral standby view with no renter buttons; Service-owned 10-minute countdown through the existing local named pipe; shared DB-clean local finalizer resets session GUID, Coin/user cache, STOP/recovery and retry cooldowns, marks host idle, restores Start Session and queues sync. UI restoration failure is isolated from DB settlement.
- **STOP correctness retained:** process exit must be confirmed twice or UIA must produce repeated positive IDLE evidence; durable STOP still requires \`confirmed=true\` and \`db_clean=true\`; UNKNOWN does not become END. Core STOP now returns explicit success/failure to manual path and removes redundant second DB context reads only after an authoritative clean result.
- **DB059 prepared:** \`backend/android-db/migrations/059_agent_power_context_pending_request_guard.sql\` (pinned blob \`fe9b701263aa23c272a672fa0f2e542b678a07c6\`) adds \`coin_session_pending\` to the existing final power-context, checking exact Agent+PC and unexpired \`requested\` reservations. The audit-first updater backs up the database and previous function definition and does not restart API/PostgreSQL. **Live DB059 remains unapplied** pending operator-run audit and typed confirmation.
- **Admin 0.5.7 validation:** [run #51363277130 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51363277130), artifact #17676220449.
- **Agent validation:** latest run [#51364982616](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51364982616) has source-contract suite and DB059 updater Bash syntax PASS; Windows Service publish is still in progress at incident update. No final Agent 0.3.18 installer artifact is accepted yet.
- **Safety boundary:** DB058 remains LIVE verified; DB059 is PREPARED only; Agent 0.3.18/Admin 0.5.7 are SAFE-TEST candidates. No customer PC, DB data, Coin ledger, rental rows, pricing, pairing or DPAPI was changed by this patch.
- **Next validation:** complete Agent build/installer CI; execute DB059 \`--audit\`, apply only if no active Coin requested/connected or unsettled Remote Play remains and operator enters typed confirmation; re-audit DB059; then test on one dedicated idle PC. Required tests include popup STOP/fullscreen, manual STOP, Coin exhaustion, app exit/monitor loss, next-session readiness, 10-minute countdown cancellation on input/request, Sleep → Wake → Hibernate and Remote Play block.
- **Preventive rule:** the Agent countdown must not depend on command ACK, but must retain one authenticated final DB safety check. A confirmed DB END/STOP must be idempotent and must not be invalidated by a second stale context read or a transient local UI restore failure.


### Final CI resolution (2026-12-23)

- Agent Desktop 0.3.18 CI [run #51364982616 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51364982616), source SHA b7f2e6f02131e8058b84bd3826e3e5d16b05c12e.
- Source contracts (including popup state, fullscreen debounce, unified DB-clean cleanup, pending STOP proof, 10-minute Service countdown, DB059 pending Coin request and preserved feature contracts), updater Bash syntax, Windows Service/Tray compile, Inno Setup, package validation and both artifact uploads all passed.
- Combined Agent artifact #17676955918, SHA-256 digest 3de550a58a7280805c7cfb77779a3ce96f35ae49406c6a13808ce510a7ce72f8; standalone installer #17675647878, SHA-256 digest 441df0431fb6fec64f3a7d6d0fca8145813d691e614f1635326e88b1a9144d8d. Both expire 2027-01-22.
- Admin Android DB v0 0.5.7 SAFE-TEST [run #51363277130 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51363277130), artifact #17676220449.
- Final validation boundary: code/build CI PASS; no physical Windows acceptance yet. DB058 remains LIVE verified; DB059 is PREPARED, not applied; Agent 0.3.18/Admin 0.5.7 remain SAFE-TEST. Do not call Auto Sleep/STOP fully accepted until DB059 audit + physical tests complete.
- Previous 0.3.17 build remains rollback. Preserve ProgramData/DPAPI/pairing.
