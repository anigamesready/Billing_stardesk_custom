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
- **DB repair:** New function-only migration DB057 reconciles a NULL/stale Agent pointer from the actual connected `coin_rental_sessions` row for the same Agent+PC, then delegates to existing v2 event logic so the existing DB settlement path closes the correct row. Existing RPC signatures and WOL_MULTI_PC_056 metadata are preserved.
- **Standby behavior:** StarDesk idle Force Top uses HWND_TOPMOST with SWP_NOACTIVATE. Passive restore is non-activating and does not run while a fullscreen game is foreground. Explicit user-requested STOP retains the ability to foreground the StarDesk instance for target-row Disconnect. Auto-Minimize remains one time per new session GUID.
- **Evidence:** Branch `fix/agent-desktop-0311-stop-session-cleanup-20261219`; added `tests/agent-stop-popup-0311-contract.test.mjs` and extended PostgreSQL smoke `tests/stardesk-session-safety-055-postgres-smoke.sql`. Implementation includes migration `057_agent_stop_session_reconciliation.sql`, stricter Service db_clean, popup clear-state and idle topmost guard.
- **Validation level:** Windows x64 source-contract/build/package CI PASS in run #50433418967; PostgreSQL 16 DB055+DB057 recovery/ENDED smoke PASS in run #50433418980; audit-first Termux updater bash syntax/source contracts/PostgreSQL regression PASS in run #50434819631. Physical fullscreen/STOP/SHUTDOWN/new-renter acceptance remains pending. No DB migration applied to the live phone and no Agent installed on a customer PC. Do not mark production fixed until physical acceptance completes.
- **Prevention:** A Disconnect is not logout. Never clear UI state or schedule PC shutdown unless the rental row itself is terminal-confirmed and the refreshed Agent context contains no connected rental or pending STOP. A successful/ignored RPC response alone is not evidence of a clean rental.

## INC-2026-12-20-001 — Admin rental archive RPC rejected by live API allowlist

- **Date:** 2026-12-20
- **Subsystem:** Admin AndroidDB / API 8789 RPC allowlist / PostgreSQL rental archive
- **Symptom:** Admin screen displayed a Hapus action for MUSTANG, but tapping it returned `RPC_NOT_ALLOWED`. The screenshot also showed a stale hard-coded `v0.5.6` UI label.
- **Root-cause evidence:** The AndroidDB Admin UI calls `androiddb_v0_admin_delete_rental`. The API handler returns `RPC_NOT_ALLOWED` when the RPC name is absent from its in-memory `RPC` allowlist. The DB058 branch adds that authenticated route and a matching SQL function. The exact source currently running on the Redmi still needs confirmation from the Termux audit; do not equate this inference with a live host inspection.
- **Correction:** Added DB058 soft-archive function and ordinary status-RPC guard; added authenticated API allowlist route; the Admin UI now displays the matching SAFE-TEST version label. Archive blocks any account with `requested`/`connected` sessions or pending Agent STOP, revokes Remote credentials only after the guard passes, retains wallet/lots/ledger/top-ups/session history/reports, and prevents reactivation through the ordinary status action.
- **Evidence:** Branch `feature/admin-rental-archive-058-20261220`, tested code/test SHA `c5e04ee9da068a3f999ea39fec73cb7b83e71b09`; [CI run #50602640524 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50602640524). Source contracts, ShellCheck, PostgreSQL DB055/057 + DB058 regression, APK build, package identity, signature and ZIP integrity passed. Admin APK SHA-256: `23f16b4122f74174dbd74b69d93ae0d81083d6e41a8ce3481887e6c7e2d01cb9`, artifact `17355773994`.
- **Validation level:** CI/source/database/build PASS. **No live Termux audit, DB058 apply, API route activation, APK device installation, click-through, or actual MUSTANG archive has been completed.** Current production state remains unchanged.
- **Prevention:** On `RPC_NOT_ALLOWED`, distinguish the APK/UI from the running API process. Confirm the live API file/checksum before retrying. Apply DB function changes separately from API route activation. Never restart API 8789 while any rental is CONNECTED or unexpired REQUESTED; the pinned updater enforces this guard. PostgreSQL and Agent services must not be restarted for this patch.

### INC-2026-12-20-001 follow-up — pending STOP restart guard

- **Additional hardening:** Updater commit `5941c2246792bb1cd6d1980c8cfa4848b1034c89` (blob `1e9080776271959c01775f9b7d5cd713b8c56b90`) now refuses `--activate-api` when any Agent STOP command remains pending. The check runs twice: before the confirmation prompt and again immediately before the API restart.
- **Validation:** Follow-up run #50602640524 — SUCCESS: source contracts, ShellCheck, PostgreSQL regression, APK build, package/version identity, v2 signature and artifact upload all passed. Latest APK artifact #17355773994; APK SHA-256 `23f16b4122f74174dbd74b69d93ae0d81083d6e41a8ce3481887e6c7e2d01cb9`.
- **Live status:** No Termux audit/apply/activation, API restart, APK device install or rental archive has been executed on the Redmi.

### INC-2026-12-20-001 follow-up — DB058 preflight matched deprecated credential table (2026-12-20)

- **Live symptom:** The first Termux `--apply` reached DB058 preflight and stopped with `ADMIN_RENTAL_ARCHIVE_058_REQUIRED_OBJECT_MISSING`. The follow-up read-only inventory showed `client_credentials=false`, while `rental_accounts`, `client_sessions`, `coin_rental_sessions`, `agent_stop_commands`, `audit_events`, and `private.androiddb_v0_require_admin(text)` were present; the DB058 delete function remained absent.
- **Root cause:** This was not live database corruption. Migration 025 originally created `androiddb_v0.client_credentials`, but migration 029 explicitly dropped it when Remote login changed to User ID-only. The original DB058 migration incorrectly assumed the deprecated activation table still existed.
- **Correction:** DB058 now has no `client_credentials` reference. Both archive and rental-status functions rely on the supported `client_sessions` table; the function-only migration does not create/drop tables or touch Coin history. The disposable PostgreSQL fixture was also corrected to omit the deprecated table.
- **Evidence:** Corrected migration commit `e71aef8165fdad1376a62231eb68392cee7e9b5b`, blob `5bb484fae448ddfac19c38693e82dfb80ed2e3e2`; corrected updater blob `270fd7417b37a9c078027aeeb7c99cb91ba4bdc9`. [CI run #50607603025 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50607603025): source contracts, ShellCheck, full disposable PostgreSQL DB055/057 + DB058 tests, Admin APK build, package/version verification, v2 signing, and ZIP integrity all passed. APK artifact #17358119023; SHA-256 `151dfaee412d08a4b690aaabd2101a433ad7d6c839d674537b219937b393f290`.
- **Effect of failed live attempt:** The backup was created and verified before migration. The SQL stopped in the preflight DO block before either DB058 function definition; the failed transaction rolled back. No rental/wallet/Coin/session rows, API source, Agent or service were changed. Do not restore the backup.
- **Current live status:** The corrected updater must be downloaded and `--audit`/ `--apply` rerun. The last known audit showed `CONNECTED=0`, `UNEXPIRED_REQUESTED=0`, `PENDING_STOP=4`, API source `BASELINE_057`. DB058 function installation is safe while pending STOP exists; API activation/restart remains blocked until connected/requested/pending-STOP counts all reach zero.


### INC-2026-12-20-001 follow-up — DB054 dependency installed safely; DB058 live functions installed (2026-12-20)

- **Discovery:** Live audit showed the DB054 authorization-revocation STOP function and both rental/client-session triggers were absent, although DB058 preflight required them. The live DB already had the enqueue/pending/confirm STOP functions. The request_authorization_stop function was missing.
- **Live state before apply:** One valid connected session remained (BUYER10, session fb6feab2-dc11-4e80-9ed9-ee2e19e79b34; rental active and client session not revoked). One ended session for YEN8926 had termination_status=pending; four pending Agent STOP commands existed. No connected session had revoked authorization, so DB054 backfill target count was zero.
- **Correction applied:** User executed the pinned DB054 migration (a4374fcdf19d4987874a3660960c8e846019743c) after a verified pg_dump. Migration committed and postflight verified the authorization-stop function plus both required triggers. Then corrected DB058 updater blob 270fd7417b37a9c078027aeeb7c99cb91ba4bdc9 installed archive/status functions in a function-only transaction.
- **Postflight:** DB058 function presence true; connected sessions 1; unexpired requested 0; pending STOP 4; API source still BASELINE_057. No rental/session/Coin rows changed. No API, PostgreSQL, or Agent service restart. No account archived.
- **Backups:** Verified DB054 backup stardesk_custom_v0.before-054-058.20261220-171236.dump under $HOME/ani-games-stardesk-custom-v0/backups/db054-058-live-safe/; DB058 updater created another verified backup under $HOME/ani-games-stardesk-custom-v0/backups/admin-rental-058/.
- **Current limitation:** The API process holds its RPC allowlist in memory; the DB058 RPC is not active in the running BASELINE_057 process. Safe API activation requires CONNECTED=0, UNEXPIRED_REQUESTED=0, and PENDING_STOP=0. Do not bypass this guard or restart services to force activation. Admin APK route/click-through remains unverified and no rental was archived.


### INC-2026-12-20-001 follow-up — API activation handoff prepared (2026-12-20)

- **Preparation only:** Audited the latest feature branch `feature/admin-rental-archive-058-20261220` at `9d9df3a61e41829f7edc9a9b4ed4035f74fa2292`. Its `backend/android-db/server/server.mjs` Git blob SHA-1 `8e762a6b3fa74d7ad1570c4286b025061f02d7ad` matches the DB058 updater's pinned API source checksum. The authenticated RPC route is included in that immutable source.
- **Safe installer:** Reuse `backend/android-db/termux/upgrade-stardesk-admin-rental-archive-058.sh` (blob `270fd7417b37a9c078027aeeb7c99cb91ba4bdc9`); no extra API code patch or ad-hoc file edit is required. Its `--activate-api` mode verifies DB058, requires zero CONNECTED, zero unexpired REQUESTED, zero pending Agent STOPs, rechecks counts after confirmation, validates source checksum and Node syntax, backs up the installed API source, restarts only service `stardesk-custom-v0-api`, and performs health/rollback handling.
- **Ops index:** Handoff and exact pinned download/audit/activation commands recorded in `docs/OPERATIONS/INDEX.md` (commit `05bcbff63370f8420f0197c97b541c253f635672`).
- **Live status unchanged:** This preparation did not access or modify the Redmi, database, API file, rental rows, Agent commands, or service. Latest recorded live snapshot remains CONNECTED=1, unexpired REQUESTED=0, PENDING_STOP=4, API source BASELINE_057. Do not infer that the host is currently idle from this historical snapshot.
- **Outstanding acceptance:** Run a fresh Termux audit; only execute `--activate-api` when all three guards are zero. Afterward verify API health and actual Hapus on a safe inactive rental while confirming Coin wallet/lots/ledger/session history remain intact. No account is marked archived and no device click-through is claimed.


### INC-2026-12-20-001 closure update — DB058 API activated (2026-12-21)

- **Recovery backup verified:** `$HOME/ani-games-stardesk-custom-v0/backups/operator-recovery-20261221/stardesk_custom_v0.before-recovery.20261221-042640.dump`; API source backup at `$HOME/ani-games-stardesk-custom-v0/backups/admin-rental-058/server.mjs.before-admin-rental-058.20261221-042655`.
- **Stale test session reconciled:** ARYA3383 / DESKTOP-F9CBK6E session `f7251d02-482e-473f-be38-f14ff73e3347` ended at last meter timestamp, reason `agent_state_unconfirmed`, termination `unconfirmed`. Five stale STOP rows reconciled to `failed`, explicitly not Agent-confirmed. Host disconnect was not proven. No wallet/Coin ledger/history deletion was part of the recovery transaction.
- **Activation preflight:** CONNECTED=0, unexpired REQUESTED=0, PENDING_STOP=0; failed STOP=5.
- **API live:** DB058 updater completed route activation and restarted only `stardesk-custom-v0-api`; health response reported API online, database online, `apiVersion=db-android-v1`, loopback `127.0.0.1`, relay `android-db`, remote access false. PostgreSQL and Agent were not restarted.
- **Operations index:** `docs/OPERATIONS/INDEX.md` update commit `a3ef8e97cb17926234806f5adde2f9ff71e1bf74`.
- **Still pending:** Admin APK install/login and real authenticated Hapus click-through; verify archive protections and wallet/lots/ledger/topup/session-history invariants. API activation alone does not certify the complete UI workflow.


## INC-2026-12-26-001 — Multi-lot Coin estimate and API branch divergence

- **Date:** 2026-12-26
- **Subsystem:** Android PostgreSQL DB / API 8789 / Remote Web / Partner registration
- **Finding:** Debit source in DB031 + DB040 already consumes a single rental billing event across eligible `coin_lots` ordered by expiry/creation/id. A lot transition alone does not end a connected rental; aggregate exact-zero/insufficient balance remains the end condition. The older DB047 projection helper stopped its cursor at a fully consumed first lot, so the end-time estimate could hide subsequent lots. DB047 also had a preflight bound to an older DB044/045 marker and was not safe to apply as-is on the DB048/WOL_MULTI_PC_056 baseline.
- **Cross-branch defect:** the Admin DB058 API branch had `androiddb_v0_admin_delete_rental` but no Partner public registration route; the Remote Web/DB059 API branch had the Partner route and rate limits but lacked the Admin archive route. A source-only merge was required to preserve both.
- **Correction candidate:** isolated branch `feature/db-unified-partner-coin-continuity-061-20261226`; add DB059 function-only Partner public registration; add DB061 rebase of the DB047 projected-end helper onto DB048/WOL_MULTI_PC_056 without altering the debit function; merge the API routes; copy iOS-safe Remote Web and Netlify proxy sources; add Termux audit/apply/activate modes and PostgreSQL 16 tests.
- **Coin safety rule:** logical balance aggregation across FIFO lots only; preserve every lot row, expiry and ledger. One meter event that crosses lots must keep the same rental session connected and create no STOP while total eligible balance remains sufficient.
- **Validation:** initial CI static contracts caught two test-source mismatches (legacy scale comparison text and an assertion token name), not an SQL/database failure. Those assertions were corrected in subsequent commits. At this incident-log update, the latest PostgreSQL 16 workflow was still in progress; do not mark DB059/061 as CI PASS until its final job result is checked.
- **Live/deployment status:** NOT LIVE. No live Termux audit, pg_dump, DB migration, API restart, Netlify deployment, device install or rental-PC test was performed in this task. Historical DB058 activation on Dec-21 does not prove the live state today.
- **Rollback / prevention:** DB059+061 run in a single transaction after a verified backup; source markers, role grants and billing-function contract must match. API is activated separately only with CONNECTED=0, unexpired REQUESTED=0, PENDING STOP=0 and has its own source backup/health rollback. Never restart PostgreSQL, Agent or Relay for this update.
- **Follow-up:** verify latest CI, then Termux `--audit`; if baseline/guards mismatch, stop and prepare a separate recovery plan rather than adapting the migration on a live phone.



### INC-2026-12-26-001 validation follow-up — CI PASS, live not deployed

- **Final CI:** [workflow run #8 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51909111620), tested code/updater commit `c2ba46c3fdaea56fa46766cb9385a0cea04d7dd7`.
- Source contracts, Node/Netlify/Web syntax, Termux `bash -n`, PostgreSQL 16 baseline integration DB053 + DB054/055/056/057/058/059/061 all passed.
- The FIFO rollover regression confirms one event consumes 500 Coin from the oldest lot then 200 from the next, leaves 1,800 Coin, keeps the same rental connected and the Agent pointer unchanged, creates no pending STOP, writes two lot-specific ledger rows and remains idempotent on replay. Expiry-aware projected ETA passed.
- CI is not a live Redmi proof. No live audit, backup, migration, API restart, Netlify publish, APK install or PC rental acceptance occurred. Status remains SAFE-TEST / NOT LIVE.


### Review handoff — Draft PR #54

- Opened [draft PR #54](https://github.com/anigamesready/Billing_stardesk_custom/pull/54) against the Admin DB058 source branch so existing Admin archive behavior remains in the base.
- PR is not merged. CI #8 is SUCCESS. Live Redmi/Termux deployment and physical customer-session validation remain OPEN.


### INC-2026-12-26-001 — Patch-number collision and incomplete DB058–DB061 bundle

- **Discovery:** Review of PR #54 showed DB059 and DB061 were present but DB060 was excluded and the second DB058 feature (Remote WoL Multi-PC) was absent. The repository also contains separate DB058 Admin Rental Archive and DB058 Remote WoL Multi-PC migrations, plus separate DB057 Agent Stop Reconciliation and DB057 Remote WoL Queue Recovery migrations.
- **Dependency:** Remote WoL Multi-PC DB058 requires the DB057 Remote WoL Queue Recovery marker. The queue patch must not be confused with Agent Stop Reconciliation. The bundled fixture now applies both DB057 modules before DB058 Remote WoL.
- **Selected DB060 design:** APK-only renter policy acknowledgement in Remote Play 1.0.4. The older DB-managed policy acknowledgement and expiry-tier SQL branch is excluded because it conflicts with the selected APK-only architecture and previously caused an RPC_NOT_ALLOWED login failure.
- **Expiry limitation:** APK 1.0.4 can show the expiry-tier calculation as a preview; actual lot expiry still comes from the server's `expiry_days`. Do not represent tier expiry as live until a generic expiry input/validation contract is separately reviewed.
- **Candidate:** PR #55, branch `feature/db-unified-058-061-all-patches-20261226`; Termux script `upgrade-stardesk-db-unified-058-061.sh`. The script detects DB056/DB057/DB058-WoL states and stops on unknown/partial definitions; it requires idle counters and a verified database backup.
- **Deployment status:** Draft / SAFE-TEST. No fresh Termux audit or DB apply, no current API activation, no Netlify deploy and no physical Android/PC test have been established by this task. Historical DB058 Admin live notes are not current proof.


### CI isolation fixes — 2026-12-26

- Run 51935883681 failed static assertion patterns; no PostgreSQL fixture was run. Assertions were corrected to inspect the migration and updater separately.
- Run 51936058739 passed source/syntax tests, then failed because the disposable PostgreSQL fixture lacked the non-login role stardesk_v0_owner before DB057 WoL GRANTs. Added role creation to the test fixture only.
- Run 51936208163 progressed through DB057 Queue Recovery and its smoke PASS, then DB058 found the fixture client token had been revoked by the DB057 rotation test. DB058 smoke now establishes its own fresh test token.
- Run 51936346448 passed DB057 smoke and exposed that the DB057 capacity test left 32 synthetic queue commands that correctly blocked DB058's PC1. DB057 smoke now deletes only those synthetic CI commands after the queue-full assertion.
- Latest candidate head at this update: b4bda74327e4649b0f1a14ea905369742f124628. DB workflow PR run 51936536637, push run 51936530408, and Remote Play 1.0.4 build 51936536635 were in progress. Earlier APK builds passed, but the latest-head build is the final artifact gate.
- Do not mark the combined DB test PASS until the full PostgreSQL run reaches the DB061 FIFO test and prints the final PASS line. No production DB was touched by these CI runs.


### Final CI result — 2026-12-26 (SAFE-TEST; not deployed)

- Full DB058–061 workflow: PR run https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936536637 and push run https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936530408 — **success** on code commit b4bda74327e4649b0f1a14ea905369742f124628.
- Source contract/syntax stage: 24 tests, 24 passed, 0 failed.
- PostgreSQL 16 integration: complete DB053 baseline + DB054/055/056 + DB057 Agent reconciliation + DB057 Remote WoL queue + both DB058 features + DB059 Partner + DB061 FIFO — **PASS**.
- FIFO continuity smoke: one rental tick spans oldest and next Coin lots, keeps the same rental CONNECTED, emits no STOP, preserves per-lot provenance, checks expiry-aware ETA, and is idempotent — **PASS**.
- Remote Play 1.0.4 APK build: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936536635 — **success**. Artifact: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936536635 (artifact id 17907497339; size 2,576,914 bytes; archive SHA-256 a1d2ce098ea1a35f2afe12dc3ab66fced57478572bb4b2f9c1992f56d73b41d5). VersionCode 41, versionName 1.0.4-apk-only-renter-policy-SAFE-TEST.
- CI source commit b4bda74327e4649b0f1a14ea905369742f124628; all later commits on this candidate branch only append documentation/index/skill records, with no production source changes after the passing CI commit.
- CI PASS does not equal LIVE. The Redmi/Termux audit, database backup/apply, API 8789 activation, Netlify deployment, APK install, and physical iPhone/PC/Relay acceptance have not been performed. Keep this PR in Draft until those gates pass.

### INC-2026-12-26-002 — DB058–DB062 PC inventory, Partner fee/privacy and Termux audit defects

- **Requested behavior:** hide revoked PC cards, keep one valid Agent selected per PC, configurable Partner fee per Partner, and suppress aggregate top-up turnover from Partner while retaining Admin full reporting and five eligible top-ups/member.
- **DB060:** replace the dashboard Agent `LEFT JOIN LATERAL` (which selected a revoked Agent if no active Agent existed) with an inner `JOIN LATERAL` constrained to `revoked_at IS NULL` and status not revoked, `LIMIT 1`. Paired offline PCs remain visible. No rental PC or Agent rows are deleted.
- **DB062:** add Partner-specific commission rate with an Admin-only setter/audit event; use the current Partner rate for future eligible commission snapshots only; preserve historic ledger entries. Partner RPC drops aggregate turnover and caps displayed/history transactions to first five; restore full Owner/Admin turnover if legacy DB053 had applied the same first-five cap to Admin.
- **Audit findings corrected before delivery:** (1) test originally rejected any `LEFT JOIN LATERAL`, although another legitimate session estimate uses one; scope checks to the Agent join. (2) Partner member count rewrite required whitespace-tolerant matching of `pg_get_functiondef`. (3) Partner JSON aggregate key required complete removal before function execution; DB062 postflight reports individual guard values. (4) updater DB060 query initially had `SELECT AND`; fixed to a valid `SELECT position(...) AND ...` and added a source-contract assertion.
- **Validation:** [CI run #36 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51944338608), source commit `149114b6eedf6d303f9199601a3012255d44f104`; 30/30 Node tests, API/UI syntax, Bash syntax, full PostgreSQL 16 DB053–DB062 integration PASS.
- **Remaining OPEN:** the first Redmi `--audit` ran on 2026-12-27 and failed closed at the overly narrow DB060 shape detector; the corrected script has not yet been audited live. DB apply/API activation remain unrun; duplicate PC rows sharing different PC IDs require reliable hardware identity and must not be auto-merged by hostname/GPU; physical PLAY test pending; Admin/Partner UI build/install/deployment pending.
- **Preventive rule:** do not trust `bash -n` alone for a script embedding SQL. Validate every embedded SQL query in disposable PostgreSQL and keep exact tests for SELECT clauses, function anchors, migration postflight, and data-preservation constraints.

### Follow-up diagnosis — 2026-12-27: deployed dashboard join shape

- Evidence: Redmi pg_get_functiondef('api.androiddb_v0_remote_dashboard(text)') shows the PC inventory relation as LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id; the separate session relation is a LEFT JOIN LATERAL (...coin_rental_sessions...).
- Root cause: DB060 and the Termux preflight assumed a different Agent alias and Agent LATERAL block. The previous diagnostic also inspected the first occurrence of agent_devices and the first LEFT JOIN LATERAL, which were not the inventory join.
- Correction: support both known exact Agent-join baselines; replace only the Agent join with an inner one-row-per-PC LATERAL selection constrained by revoked_at IS NULL and status IS DISTINCT FROM 'revoked'. Preserve the legitimate session LATERAL and public_session_estimate.
- Safety: the failed live command was --audit; it made no database changes. Do not use --apply until the revised script is pinned, CI passes and a fresh Redmi audit reports DB060 READY/APPLIED plus all idle guards.
- Validation target: PostgreSQL integration must deliberately reproduce the live direct-join definition before DB060 and assert the direct join is gone, exactly one active Agent relation is present, the public estimate remains, and the migration is idempotent.


### Resolution evidence — 2026-12-27 (code/CI fixed; live rollout still OPEN)

- **Corrected source:** branch head ab8c54a5a2a023e13520d02b5db494be2362ac88.
- **Corrected DB060 migration:** blob 8e2172bc03adffd3e31490961c7d73d27f5fbf91; supports the exact Redmi direct JOIN and the prior known Agent LATERAL baseline.
- **Corrected updater:** blob 1cc5332f74ab49fb2f5e88fb04806092eaa2dc7d; SOURCE_REF 971d72db7fcdda7de31381f30a20947e5ef57fcf.
- **CI run #47:** https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52028724887 — SUCCESS. 30/30 Node tests, syntax gates, PostgreSQL 16 full DB053–DB062 integration, live-shape DB060 replacement, preserved public estimate, and idempotent re-run passed.
- **Validation boundary:** this is disposable PostgreSQL and source CI only. Production DB remains untouched. The first live audit stopped before backup/apply; rerun --audit from the corrected pinned updater before any deployment.


### INC-2026-12-27-003 — Owner-disabled and duplicate PC cards in Remote inventory (OPEN until CI/live acceptance)

- **Symptom:** Android Remote screenshot showed a card marked `PC DINONAKTIFKAN OWNER` and repeated cards with the same display label/GPU.
- **Source confirmation:** footer text `ANI GAMES READY • ANDROID DB v0` identifies the native Remote APK asset, not only the web client. Both Android APK and web assets are patched.
- **Root cause:** DB060's first candidate selected one non-revoked Agent per PC but omitted the Owner-enabled predicate, while the dashboard/browser could show multiple Agent rows per rental_pc_id. The UI mapped all rows directly to cards.
- **Correction candidate:** DB060 requires `pc.enabled IS TRUE`; upgrade compatibility handles its previous candidate shape. Android/web clients defensively omit Owner-disabled, revoked and unpaired rows, deduplicate by stable PC ID, and place offline-but-valid PCs in collapsed POWER ON to retain WoL.
- **Duplicate identity guard:** repeated names across different rental_pc_id rows are counted as candidates, not merged. Same display name/GPU/hostname is not enough evidence to delete or consolidate a physical PC record.
- **Release:** DB/UI/test commit `59576ed34d4cccb86191b944272fe6c9ed7e1772`; updater/APK build commit `5faa103f9f43aabe2c60ef6a97f9d85d6803452d`. APK candidate 1.0.5 / versionCode 42.
- **Status:** CI and physical/live validation pending. No DB apply, API restart, Netlify deploy or APK install claimed. Existing pending Agent STOP rows continue to block production apply.
- **Preventive rule:** identify the precise APK/web asset from its footer/build before patching; test both clients where they share RPC data. Only dedupe by canonical PC ID; verify physical identity before merging distinct IDs.


### INC-2026-12-27-003 validation update

- Unified DB058–DB062 workflow run 52032914965 passed source tests, JS/Bash syntax and disposable PostgreSQL 16 integration.
- Remote APK 1.0.5 SAFE-TEST build run 52032684988 succeeded; v2 signature and package/version identity verified. SHA-256: 0db0f07943e6846729c905b73d1dd5f9f5b3f17bbc6f4b019f9972ec039dfb65.
- These are candidate validation results only. No production migration or app deployment. Two live pending STOPs still block DB apply; distinct PC IDs with similar display labels remain manual physical-identity review candidates.


### Final artifact verification — 2026-12-27

- Latest PR build run 52032914803 succeeded; artifact ID 17944309773.
- Verified APK file: Ani-Games-Ready-Remote-1.0.5-PC-Inventory-SAFE-TEST.apk; package com.anigamesready.stardeskclient.coinrp10.optimization; versionCode 42; versionName 1.0.5-pc-inventory-cleanup-SAFE-TEST; APK Signature Scheme v2 verified.
- APK SHA-256: 90b9c5175a175aa176763c14be9ad95dfbda9f1affd0ff40da210edc358c81e6.
- Artifact ZIP SHA-256: 245a81d06b527d7ae5b5e4c80e989f085e2c1e932be8bf022782a1f6dbe1ef3e.
- This is a SAFE-TEST side-by-side package with the .optimization suffix. No installation or live deployment is claimed.


### INC-2026-12-27-004 — Local custom API hash blocks unified activation (OPEN until live activation)

- **Symptom:** local API checksum is custom after Partner route mappings were manually inserted; earlier updater accepted only canonical hashes and safely refused activation.
- **Correction candidate:** `PRESERVE_CUSTOM` compares exact single mapping lines for Admin archive, public Partner signup and Admin Partner commission setter against pinned source. If local syntax and all mappings match, it backs up and restarts only the StarDesk Custom API without replacing local source. Mismatch stops without restart or overwrite. Canonical known hashes retain the backed-up install/rollback mode.
- **Audit improvement:** pending STOP IDs, PC labels, hostnames, reasons, Agent status, last heartbeat and attempt count are printed from a read-only query.
- **Validation:** CI pending. No production DB apply or API restart occurred.


### Termux updater hardening CI closure — 2026-12-27

- Candidate commit: `f9d9d823c8dd0edb97f29741b443d48a31887b15`; updater Git blob SHA: `e755e36bdf02687c824511eb2eca4644db1c49d6`.
- CI run 52036588116 SUCCESS: 32/32 Node contracts, JavaScript syntax, Termux `bash -n`, PostgreSQL 16 full DB057–DB062 integration and DB060 idempotent re-run passed.
- Integration log confirms DB057/058 WoL, DB058 Admin, DB059 Partner registration, DB060 PC inventory, DB061 FIFO and DB062 Partner rate/privacy. FIFO test confirmed a lot rollover keeps the same rental CONNECTED, emits no STOP, preserves lot provenance and is idempotent.
- API preserve-custom path is syntax/contract validated; real Redmi route equality and API restart are not yet run. The new Termux command should be run with `--audit` only first.
- No live DB apply/API restart/production deployment is claimed. Two pending STOP rows remain the expected apply blocker until Termux audit proves otherwise.
