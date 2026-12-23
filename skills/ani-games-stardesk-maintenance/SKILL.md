---
name: ani-games-stardesk-maintenance
description: Audit, repair, test, and maintain Ani Games Ready / StarDesk Custom billing, Android DB, Windows Agent Desktop, session guard, Coin meter, session stop, and Relay/WOL without regressing the final working build.
---

# Ani Games / StarDesk Maintenance Skill

## Mandatory invocation

Use this skill before **every** repository task that reads, audits, changes, migrates, packages, or deploys any part of Billing StarDesk Custom. Read this file and `INCIDENTS.md` first. Re-check the incident log after each substantial discovery and before choosing a baseline.

The repository named by the user as `anigamesready/Billing_stardesk_custom` is the source of truth for tracked code. The running Redmi/Termux PostgreSQL database and the installed Windows Agent are separate live systems; repository state is not proof of live state.

## Non-negotiable operating rules

1. **Preserve the latest known-good final build.** Never select a branch because its name sounds relevant. Establish the exact source commit, release/version, installer or archive, and all included features. Compare it with the latest known-good final build before editing. Never downgrade a displayed version, package version, feature set, pairing state, or protocol contract. If the actual final build/source is not available, say so and do not claim equivalence.
2. **Audit before editing.** Trace the complete flow and the callers/callees, database RPCs, triggers, schemas, Agent Service, Tray, UI Automation, packaging workflow, and relevant tests. Identify the actual failure point and evidence. Do not patch only the visible symptom.
3. **Make the smallest additive change.** Preserve login, owner/partner authorization, pairing identity, Coin lots/ledger, PC mapping, Relay/WOL, ports, agent heartbeat, sleep/hibernate, and all unrelated working features. Do not reset or rebuild a live database to make a test pass. Do not change the legacy API port 8788 when the current API is 8789 unless the user specifically requests it and the dependency audit proves it is required.
4. **Never trust a pointer as authorization.** A device/session pointer is not sufficient. Validate the matching Agent device, rental PC, Coin rental session, and actual connected status in the database. A stale pointer to an ended/cancelled session is not a registered session.
5. **Database owns Coin arithmetic and time.** Do not calculate or settle Coin independently in the Windows Tray, browser, OCR, screenshot, or a local countdown. Use DB/server time, native Coin units, FIFO lots, expiration semantics, and idempotent event IDs. A duplicate meter tick must not double-charge.
6. **UNKNOWN is not IDLE and not authorization.** Do not stop billing or confirm session end just because UI Automation/OCR cannot read StarDesk. Do not accept a new external session solely because a button or window exists. Ask the DB for the authoritative session context; if authorization is absent, follow the durable STOP path. If DB transport fails, do not mark the session authorized or confirm it ended; log the failure and retry safely.
7. **Disconnect exactly one session.** Use the row-level `Disconnect` control for the targeted session. Never click `Disconnect All Sessions`. If the target row cannot be uniquely identified, fail closed: keep STOP pending, report ambiguity, and do not guess which user to disconnect.
8. **STOP is not complete when queued or clicked.** It is complete only after the Agent observes positive evidence that the targeted StarDesk session is disconnected/IDLE and the database accepts the Agent confirmation. Keep pending commands durable and retryable. Do not clear them on UI click, timeout, transport failure, or inferred status.
9. **Protect live data.** Run audit/preflight first. Before a production SQL migration, create and verify a restorable backup. Require exact expected schema/source markers, roles, grants, units, and dependencies. Keep migrations idempotent, transactional where possible, with explicit postflight checks. Never weaken a production preflight merely to make CI green.
10. **Separate test levels.** A passing source-contract test is not a compile. A successful compile is not a PostgreSQL test. PostgreSQL disposable smoke tests are not a live Redmi test. A package upload is not a physical PC UI test. State each result separately and never imply an unrun test passed. For every Agent release, also verify that the Service version constant, both Service/Tray .csproj versions, installer AppVersion/output filename, workflow publish flags/artifact names, README version, and test expectations all match; wire every new contract test into the CI command and path filters.
11. **No silent release or production mutation.** Work on a dedicated branch/PR from the correct release base. Do not merge to the production branch, deploy SQL, replace the live Agent, reset pairing, or alter live data without explicit deployment authorization and a reviewed backup/audit result.
12. **Report honestly.** Give the exact commit/branch, files changed, build version, tests and results, artifact identifiers/expiry, deployment state, and known limitations. Never call the feature "working" solely because code exists.

## Required audit workflow

### A. Identify the live and repository baselines

- Inspect the repo default branch, release branches, recent commits, and exact source files.
- Determine the latest known-good Agent build and the user's installed/final version from the actual supplied artifact, release record, or verifiable repository build metadata.
- Compare the baseline against the candidate: versions, source files, migrations, workflow, installer manifest, capabilities, RPC names/payloads, and feature contracts.
- Inspect live Termux state using non-mutating diagnostics when available: API health (current service port 8789), installed migration/source marker, DB role/schema state, services, backup status, and Agent pairing/heartbeat. Do not infer this state from a branch or screenshot.
- For the StarDesk Android DB API on port 8789, use its implemented `GET /health` endpoint, which executes `SELECT 1`; `/healthz` is not implemented. A `404` from `/healthz` is an endpoint mismatch, not proof that the API process is down. Before the DB058 updater probes health, verify the installed `server.mjs` contains the DB-backed `/health` route, then use `/health` both before and after an API restart.

### B. Trace the security and billing flow end to end

For a remote session, verify each link:

1. StarDesk reports a remote controller/session.
2. Windows Agent recognizes the session (or records UNKNOWN without falsely treating it as IDLE).
3. Agent asks the database for the registered session context.
4. DB verifies Agent identity, PC binding, current Coin rental row, and `status='connected'`.
5. Unauthorized or zero-Coin conditions create a durable, idempotent STOP command.
6. Service obtains STOP using the normal DB pulse/session-context contract and hands it to Tray over the local pipe.
7. Tray restores/shows StarDesk, identifies the exact row-level Disconnect control, and requests the click.
8. Agent verifies the targeted remote session is no longer active.
9. Agent confirms STOP to DB; DB marks termination confirmed and releases the PC/session.
10. Logs and user/admin views reflect the same final state.

Check every error path: UIA UNKNOWN, OCR failure, minimized/hidden StarDesk, multiple Disconnect controls, row disappearing, PC/Agent mismatch, stale session pointer, missing/expired Coin lots, exact-zero balance, duplicate tick, DB unavailable, gateway unavailable, Service/Tray restart, pending STOP retry, and confirm RPC failure.

### C. Coin meter and exact-zero requirements

- The DB is the source of truth for balance, hourly rate, lot ordering, lot expiry, charges, and server timestamps.
- Verify exact-zero closure uses the correct inclusive threshold (for the current design, due amount greater than or equal to available Coin).
- Keep charging according to the approved DB policy while the session remains connected and STOP is awaiting actual Agent disconnect confirmation; do not silently freeze the meter on UI UNKNOWN.
- Make meter ticks idempotent with event IDs and transaction/session locking.
- If the DB provides `projected_end_at`, pair it with DB `server_time`; schedule from their **difference**, not the Windows wall clock. The projection is a scheduling aid; final settlement still comes from the DB meter tick.
- Do not add frequent Cloudflare/Worker calls just to poll locally. Prefer using the existing DB pulse to cache pending STOP and hand it to Tray over the local named pipe.

### D. StarDesk UI disconnect requirements

- Discover controls by exact, localized, row-level labels and accessibility/UIA roles.
- Never include the global label/action `Disconnect All Sessions` in allowed controls.
- Restore/show the StarDesk window before attempting a row-level disconnect if minimized/hidden.
- If there are zero or multiple row-level candidates, do not click. Keep durable STOP pending and expose diagnostics.
- After clicking, independently re-read StarDesk state. Only positive IDLE/disconnected evidence allows DB confirmation.
- Do not treat window existence, button invocation, toast text, or elapsed timeout as disconnect confirmation.

### E. Database migration rules

- Read the entire migration and its updater script. Verify preflight and postflight variable declarations, function signatures, role/grant requirements, transaction boundaries, marker update behavior, backup path and restore plan.
- Preserve DB056 metadata. For the current baseline, the schema marker is `androiddb_v0_048_agent_pulse_request_batch` and the source marker may be `WOL_MULTI_PC_056`; never force a downgrade or replace the marker with an older source label.
- Keep the existing 8789 API service and do not touch 8788, Cloudflare secrets, Agent/Relay pairing, or unrelated services unless the dependency trace proves a change is required.
- Run updater `--audit` first. Do not run `--apply` until the live audit and backup are reviewed.
- Confirm backup file exists, is non-empty, and can be listed/restored in a disposable environment before production mutation.

### F. Windows Auto Sleep/Hibernate safety

- Trace the full path: Admin `power_policy` command → durable Agent command queue/ACK → Agent heartbeat/pulse `power_guard` → Windows `SetThreadExecutionState` hold-awake thread → active Windows power plan.
- Never remove the fail-closed rule: missing/unknown `power_guard` means keep the PC awake; active Coin or Remote Play guard means keep the PC awake. A stored timer is not evidence that Sleep/Hibernate is currently permitted.
- On each successful power-policy command, read back `powercfg /getactivescheme`, the active AC/DC Sleep and Hibernate timeout values using `powercfg /query`, and `powercfg /requests`. Return the active guard state and blockers in the Admin-visible command ACK.
- Check for stale Coin session state and active/uncleared Remote Play sessions before deciding the guard is erroneous. The current DB051 Remote Play guard is organization-wide because no proven Remote Play device ↔ Agent rental-PC mapping exists; do not narrow it to one PC without proving that mapping and adding multi-device isolation tests.
- For DB050/051 deployment on the current baseline, preserve `androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056` exactly. Verify DB050 explicitly accepts `WOL_MULTI_PC_056`; pin both SQL blobs, run updater audit first, create/list a restorable backup, require explicit apply confirmation, and do not restart API/PostgreSQL unless the audited deployment requires it.
- Physical acceptance must cover idle Sleep, wake, Hibernate, timer reset/release after an active Coin session, AC and DC power states where available, and a second PC while Remote Play is active. CI/source tests alone are not live validation.

### F.1 Agent-owned idle Sleep/Hibernate counter (Agent 0.3.15)

- The Admin's existing `power_policy` payload remains the only user-facing configuration source. DB058 persists the per-Agent values in `androiddb_v0.agent_power_policies`; heartbeat returns the persistent policy so Service restart never loses the setting.
- The Agent Service owns the countdown. The interactive Tray session reads `GetLastInputInfo` and sends only the elapsed idle duration plus a fresh StarDesk UIA state/fullscreen observation over the existing local named pipe. Do not call `GetLastInputInfo` from the LocalSystem Service session and assume it represents the interactive user's desktop.
- When the DB policy is valid and successfully applied, Windows automatic standby timeout AC/DC is set to zero; Sleep is requested by the existing `SetSuspendState(hibernate:false, forceCritical:false, disableWakeEvent:false)` path when the Agent counter expires. Hibernate remains configured through `HIBERNATEIDLE` AC/DC and follows Sleep. Never use force-critical, `requestsoverride`, killing StarDesk/StarDeskServer, or removing third-party power requests as a workaround.
- Missing/stale policy, failed Windows power-plan readback, missing/unknown `power_guard`, active/requested Coin session, pending durable STOP, non-idle DB host state, any unsettled Remote Play session, stale Tray heartbeat, StarDesk UIA ACTIVE/UNKNOWN, fullscreen foreground, or unavailable LastInputInfo must hold the PC awake and reset the eligibility interval.
- Immediately before Sleep, use the authenticated one-shot `androiddb_v0_agent_power_context` RPC to recheck the DB session context, pending STOP and organization-wide Remote Play guard. After returning from Sleep, require a 60-second quiet grace interval. Counter/input idle is never evidence that a rental session ended.
- Keep the Remote Play guard organization-wide while no proven Remote Play PC ↔ Agent PC mapping exists. Do not scope it down without a mapping and multi-PC isolation tests.
- DB058 Termux updater must remain audit-first, pin the immutable migration blob, verify the exact DB056/057 marker and DB057 session-context implementation, ensure no active Coin/Remote Play session before API restart, make/verify both PostgreSQL and API source backups, require typed apply confirmation, run postflight grants/health checks, and restart API 8789 only. Do not restart PostgreSQL.

### F.2 StarDesk disconnect recovery after Agent 0.3.15

- A running Tray heartbeat proves only that the Agent monitor is alive; it does not prove that a remote renter is still connected. Keep the two signals separate.
- If a previously DB-authorized session becomes UIA UNKNOWN, keep billing/session state conservative and start a bounded 2-second targeted StarDesk probe. After UNKNOWN persists for at least 5 seconds, a local OCR snapshot may be used with `allowCopy=false`; never invoke Copy & Share, touch credentials, or infer IDLE from missing controls, no mouse input, or missing HWND alone.
- Positive UIA IDLE requires two consecutive spaced samples. Positive OCR IDLE requires three spaced samples. ACTIVE resets the confirmation state. UNKNOWN stays UNKNOWN.
- Only after positive disconnect evidence may the existing idempotent session termination path send `ended`. It still requires fresh database context and `db_clean=true`; Coin settlement remains database-owned. Never clear a durable STOP or the local session cache solely because a local disconnect indicator disappeared.
- During recovery, preserve the same one-session authorization, row-level Disconnect only, no Disconnect All, session GUID, STOP/SHUTDOWN gate, Coin pulse, fullscreen safeguards, credential-sync guard and next-renter isolation.

### G. Required validation matrix

Run and report separately:

| Layer | Required checks |
|---|---|
| Static/source contracts | DB RPC contracts, Agent Service/Tray behavior, UI labels, version, unchanged critical features |
| Script safety | `bash -n`, audit-only behavior, backup creation/validation, preflight/postflight |
| Windows compilation | Publish Service and Tray for win-x64; no compiler errors |
| Installer | Compile EXE, verify expected file names and non-trivial size, portable ZIP, SHA-256 |
| Windows Auto Sleep/Hibernate | Admin command/ACK, `power_guard` state, active power plan, AC/DC Sleep/Hibernate timeout readback, `powercfg /requests`, idle Sleep → wake → Hibernate physical test |
| PostgreSQL | Full disposable migration sequence from the exact supported baseline; exact-zero, UNKNOWN, unauthorized session, stale pointer, FIFO/expiry, durable STOP, confirmation, metadata preserved, idempotent rerun |
| Live Redmi DB | Non-mutating health + migration marker/role/permission checks; after explicit approval, backup then migration; health and RPC smoke test |
| Physical Windows PC | Install/update without re-pairing; test registered session allowed; unregistered/unauthorized session disconnected; Coin positive balance; exact zero; StarDesk restored; row-level Disconnect only; no other PC/session disconnected; DB confirmed ended; reconnect/restart/retry behavior |

Do not claim full acceptance until the physical Windows PC test has been performed. Preserve the test evidence (logs, timestamps, DB state before/after) without exposing tokens, passwords, invite links, or user secrets.

## Incident learning procedure

Whenever an error is found and then corrected:

1. Add an incident to `INCIDENTS.md` in the same branch/PR as the fix.
2. Record date, symptom, actual root cause, evidence (commit/test/log), exact correction, validation level, and one preventive rule.
3. Mark unresolved items as OPEN; do not write them as fixed.
4. Before future work in the same subsystem, search this incident log for matching symptoms and repeat the preventive checks.
5. Update this skill if the incident changes a mandatory workflow or safety rule.
6. Never delete an incident merely because a later release supersedes the code; append a resolution link/status instead.

## Current known cautions

- The Agent 0.3.5 installer produced by the Session Safety integration branch must not automatically be assumed equivalent to any separately installed/user-held 0.3.6 final build. Compare the actual final artifact/source and feature set before replacing it.
- CI/PostgreSQL runs validate disposable environments only. As of 2026-12-23, live Redmi DB058 + API 8789 installation is verified by post-apply audit (DB state true|true|true|true; API route/rate limiter 1|1; /health OK; Coin/Remote Play unsettled counts 0). Agent 0.3.18 has passed Windows CI (run #51450346916) but is still SAFE-TEST; all physical Windows acceptance remains unverified until tested on a dedicated idle PC.


### Agent ACK contract and Agent-owned idle Sleep (2026-12-23)

- DB `api.androiddb_v0_agent_ack` limits `p_result` to 1,000 characters. Windows Agent code must cap both success and failure ACK diagnostics to a safe maximum of 900 characters before RPC. Never pass unbounded `powercfg` output to ACK.
- An Admin-visible `ANDROIDDB_V0_AGENT_ACK_INVALID` may mean the Windows action completed but the diagnostic ACK payload was too long. Inspect Agent command result and its ACK payload before diagnosing a pairing failure.
- ACK is command telemetry only. The Agent Service owns the idle countdown locally (one-second loop); it does not wait for the command ACK to decide to Sleep.
- Preserve the final authenticated DB power-context gate immediately before Sleep and the local recheck of UIA IDLE, input, Tray freshness and fullscreen. Do not remove rental/STOP/Remote Play fail-closed guards to make Sleep happen.
- Hibernate remains the configured Windows HIBERNATEIDLE transition after Sleep. CI is not physical acceptance; require Sleep → Wake → Hibernate and rental/Remote Play guard testing on a dedicated idle PC.


### Agent 0.3.17 validation result (2026-12-23)

- CI run #51194979422 passed Agent source contracts, ACK-bounds test, Agent-owned countdown test, updater Bash syntax, Windows x64 Service/Tray publish, installer compile/package, and artifact upload.
- Use the successful 0.3.17 artifact only; keep 0.3.16 as fallback. CI does not prove physical Sleep/Wake/Hibernate behavior.
- Live DB058/API 8789 remains already applied and post-audit verified. Do not run DB058 apply a second time for this Agent-only patch.


### Agent 0.3.18 popup, END cleanup and standby countdown rules (2026-12-24)

- Keep the renter STOP panel requested while a session may be active. Do not hide it because one cache poll has no session pointer. Hide only after a fresh DB-clean/host-idle context and a separate positive local StarDesk UIA IDLE observation with no previous session/STOP pointer.
- Fullscreen is an overlay suppression condition, not a session-end signal. Use stable entry/exit hysteresis and restore the panel once the foreground returns to non-fullscreen. Do not resize/reapply z-order every guard tick.
- A normal END must still be confirmed by DB `db_clean=true`. Only then clear local renter ID, session GUID, Coin panel cache, STOP presentation and prepare for the next session.
- Manual Sync must not emit END from a single passive IDLE observation or from an already-clean standby PC. Read a fresh Service DB context first; handle durable pending STOP through the STOP path; for a previously active rental require repeated positive UIA IDLE evidence. If DB is already clean, cleanup locally without creating an END event.
- The Agent Service owns the one-second Auto Sleep counter. It publishes a small local status snapshot; Tray only displays it. Do not create a second independent timer or extra DB/API polling.
- The visible countdown always follows the saved per-Agent Admin `sleep_after_minutes`; it is never fixed to 10 minutes. Sleep accepts 0–1440 minutes (0 disables it). Hibernate always follows the saved `hibernate_after_minutes` value (0–10080 minutes) and remains the Windows `HIBERNATEIDLE` transition after Sleep.
- Do not remove the final authenticated DB power-context gate or local input/UIA/fullscreen checks. Unknown/stale DB, STOP pending, Coin session, Remote Play, UIA ACTIVE/UNKNOWN, fullscreen or new input must hold/cancel Sleep.
- CI is not physical acceptance. Require the 10-minute countdown cancellation, Sleep → Wake → Hibernate, STOP/END cleanup and next-renter test on a dedicated idle PC before LIVE approval.


### Agent 0.3.18 CI validation and release boundary (2026-12-24)

- Windows CI [#51450346916](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51450346916) passed source contracts (including manual Sync, popup persistence and countdown), updater syntax, Service/Tray publish, installer packaging and artifact upload.
- Use artifact `Ani-Games-Ready-StarDesk-Agent-Installer-0.3.18-win-x64` from that exact successful run. Keep 0.3.17 as fallback. Do not reinstall/reset pairing or delete ProgramData/DPAPI.
- The standby popup displays the exact countdown derived from the saved per-Agent Admin Sleep timer, regardless of the value selected by Owner. No 10-minute constant is permitted. Hibernate continues using the separately configured Admin Hibernate-after-Sleep duration.
- Physical test remains mandatory: persistent popup, fullscreen return, STOP/END with DB clean, next-renter isolation, 10-minute cancellation on input/reservation, Sleep → Wake → Hibernate, active Coin/STOP/Remote Play guard.
- Do not apply DB058 again; DB058/API 8789 were already LIVE-applied and audit-verified.


### Auto Sleep duration clarification — Admin is the sole policy owner (2026-12-24)

- Treat 10 minutes as an example only. Never hardcode it in Agent, Tray, Service, UI or acceptance criteria.
- The Owner's Admin input sleep_after_minutes is the authoritative countdown duration. The Owner's hibernate_after_minutes is the authoritative Hibernate transition duration.
- Verify the full path when changing this subsystem: Admin input -> power_policy command payload -> DB058 agent_power_policies upsert -> heartbeat/final power-context readback -> Service UpdatePowerPolicy -> dynamic TimeSpan.FromMinutes(sleepAfterMinutes) countdown -> Windows Hibernate-after-Sleep applied from hibernateAfterMinutes.
- Sleep range 0–1440 minutes; zero means disabled. Hibernate range 0–10080 minutes; zero means disabled. DB validation rejects Hibernate > 0 when Sleep = 0.
- Tests must prove that distinct Admin values remain distinct throughout persistence, Service countdown, and Hibernate policy. Never replace the Owner's chosen value with a fixed constant or a display-only timer.
- This clarification does not change popup persistence, END/STOP cleanup, Coin, Remote Play guards, pairing, DPAPI, WOL, Start Session discovery or fullscreen behavior.
