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


## INC-2026-12-20-014 — Legacy physical rental delete is not safe for native Coin accounts

- **Date:** 2026-12-20
- **Subsystem:** Admin Android DB v0 / native Coin rental lifecycle / DB migration lineage
- **Observed symptom:** The Admin rental list had only activate/deactivate and wallet actions. A previous attempted Admin DB050 delete updater stopped because it belonged to a different migration lineage (DB044/045), while the live StarDesk Custom database retained the DB048 schema marker with `WOL_MULTI_PC_056`. The legacy `admin_delete_rental_global` routine physically deletes rows from `public.rental_accounts`; it is not the native Coin rental table/API.
- **Root cause:** The older delete routine and its database branch target the legacy timer schema. Native Coin accounts are in `androiddb_v0.rental_accounts` and are referenced by wallet, top-up, lot, ledger, client credential/session, and rental-session records. Reusing the legacy hard-delete routine or mismatched DB050 updater could target the wrong schema and cascade-delete financial history.
- **Correction in DB058 candidate:** Add the Owner-authenticated native `androiddb_v0_admin_delete_rental` RPC and Admin 0.5.8 SAFE-TEST action. It requires typing the rental code, rejects requested/connected Coin sessions, marks the account `deleted`, revokes client credentials/sessions, rejects pending top-up orders without deleting them, blocks future top-up credit and reactivation, and preserves wallet, lots, ledger, top-up rows, rental sessions, audit events, and durable Agent STOP commands. DB058 requires the exact DB056 marker and DB057 session reconciliation; it does not change the install metadata.
- **Evidence:** Branch `feature/admin-rental-soft-delete-058-20261220`; DB migration `058_admin_rental_soft_delete.sql`; Admin RPC allowlist in `server.mjs`; Termux updater `upgrade-stardesk-admin-rental-soft-delete-058.sh`; source and PostgreSQL smoke contracts added. GitHub Actions run 50595005928 was queued when this record was written.
- **Validation level:** Source contract, PostgreSQL 16 migration smoke, Android APK build, and package verification are pending CI. No DB058 migration, API patch, API restart, or Admin APK install has been performed on the live Redmi/device. Do not use the candidate until CI and live audit/backup gates pass.
- **Prevention:** For native Coin account operations, inspect the exact live schema/source markers and all FK relationships first. Never reuse legacy `public.rental_accounts` delete functions or migration numbers from a divergent branch. Account removal must be a native soft-delete with an Owner authorization check and server-side session/top-up guards.


### Resolution / validation update for INC-2026-12-20-014

- **CI result:** GitHub Actions run [50596168593](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50596168593) on commit `fbbb3b7fee8531083565e041d7f884de34d20269` completed successfully on 2026-12-20.
- **Source/Termux:** DB058 source-contract tests passed; updater `bash -n` passed; Admin inline JavaScript syntax passed.
- **PostgreSQL:** Disposable PostgreSQL 16 smoke passed DB055 + DB057 + DB058. It exercised wrong confirmation, successful soft-delete, credential revocation, pending top-up rejection, wallet/lot/ledger preservation, rejection of later top-up approval/reactivation, idempotent retry, and no change to the durable Agent STOP queue.
- **APK:** Admin 0.5.8 SAFE-TEST APK built and uploaded as artifact `Ani-Games-Admin-0.5.8-Rental-Soft-Delete-SAFE-TEST` (artifact ID `17354080962`, expires 2027-01-19). Package is `com.anigames.billingadmin.coinrp10.fix052.optimization`, versionCode 31, versionName `0.5.8-rental-soft-delete-preview-SAFE-TEST`; app is intentionally debuggable/SAFE-TEST. Build checks for AAPT identity, apksigner verification, zipalign, and ZIP integrity passed. APK SHA-256: `72a07b7e57d1df7ff898ae9292af1b9a90e985e6af0fbd885fcbb4451ed71ba2`.
- **Remaining live acceptance:** No live DB058 apply, no local API patch/restart, and no Android device install or Admin click-through has occurred. Production readiness is NOT established. First audit DB057 on the phone, then audit DB058; apply only after exact baseline and a verified restorable backup are confirmed.
