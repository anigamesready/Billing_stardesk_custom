# Agent Desktop 0.3.15 — Agent-owned idle power and disconnect recovery

Date: 2026-12-21 (Asia/Jakarta)

## Release provenance

- Parent working baseline: `fix/agent-start-session-discovery-0313-20261221`
- Exact parent baseline SHA: `3fbdd747cc97803725cc5a9fb7ff022c68ee71b3` (Agent 0.3.14).
- Candidate branch: `fix/agent-idle-power-disconnect-0315-20261221`.
- Agent version: 0.3.15.
- Status: CODE_CANDIDATE; CI and physical acceptance pending. Not merged to the parent branch, not deployed and not LIVE_VERIFIED.
- Rollback source/artifact: retain the entire 0.3.14 parent branch/build; never delete or reset ProgramData/DPAPI pairing identity or LocalAppData session markers.

## Goals

1. Replace dependence on Windows automatic idle standby timeout with an Agent-owned countdown based on the existing Admin Sleep/Hibernate settings stored in the shared Android DB.
2. Detect a StarDesk renter disconnect even while the Agent Tray monitor remains alive, including an unknown UIA screen, without falsely ending a live session.
3. Carry all Agent 0.3.14 behavior forward unchanged except for the narrow Service/Tray/DB/API work below.

## Changes

### Agent-owned Sleep/Hibernate

- DB058 adds `androiddb_v0.agent_power_policies` and persists values from the existing `power_policy` Admin command atomically with its existing command queue.
- Existing heartbeat/pulse returns the persistent policy; Service reapplies it after restart when no matching policy command is queued.
- Once a valid DB policy has been read and Windows powercfg readback succeeds, automatic Windows standby timeout AC/DC is set to zero. Agent Service then owns the Sleep countdown. The existing Windows Hibernate AC/DC timeout remains configured by the Admin's hibernate-after value and performs the Hibernate transition after Sleep.
- Tray reads `GetLastInputInfo` in the interactive Windows session and sends only the idle duration, recent StarDesk UIA state/age, and fullscreen flag over the existing local monitor named pipe.
- Sleep is blocked unless policy is fresh and applied, server guard is known/released, DB session context is fresh and host idle, no Coin rental is requested/connected, no durable STOP is pending, no organization-wide Remote Play session is active/unsettled, Tray heartbeat is fresh, StarDesk UIA is positive IDLE, no fullscreen foreground exists, and input data is valid.
- At expiry, Service performs a final authenticated `androiddb_v0_agent_power_context` read before calling the existing `SetSuspendState(hibernate:false, forceCritical:false, disableWakeEvent:false)` Sleep method. Resume starts a 60-second quiet grace interval.
- No `forceCritical`, process kill, `powercfg /requestsoverride`, weakening DB guards or disabling StarDesk requests is used.

### StarDesk disconnect recovery

- Monitor heartbeat liveness is treated separately from actual renter connectivity.
- A previously authorized session that transitions to UIA UNKNOWN starts a targeted 2-second StarDesk probe.
- After at least 5 seconds of UNKNOWN, a local OCR snapshot may be taken with `allowCopy=false`. No Copy & Share, credential capture or clipboard write is performed.
- IDLE still requires the inherited positive sample gates: two UIA samples or three OCR samples with the existing minimum spacing. ACTIVE resets confirmation.
- The existing idempotent session-ended flow remains authoritative. It requires fresh DB context and `db_clean=true`; Coin settlement is not performed locally. Input inactivity, missing HWND, disappearing button, or UNKNOWN alone never ends a rental.

### Database/API/Termux

- DB058 preflights the exact DB056/057 baseline and the existing DB057 session-context implementation.
- DB metadata `androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056` is retained; the migration is additive and does not modify rental rows or Coin lots/wallet/ledger.
- API adds only Agent-authenticated `androiddb_v0_agent_power_context` to the RPC registry and existing rate limiter.
- New Termux updater `backend/android-db/termux/upgrade-stardesk-agent-idle-power-058.sh` is audit-first, pins the SQL blob, checks live sessions, creates and validates a PostgreSQL custom backup plus API source backup, requires typed confirmation, postflights grants/metadata, and restarts API 8789 only. It does not restart PostgreSQL.
- The updater has not been executed on the live phone.

## Preserved scope

No planned changes to Agent pairing identity, DPAPI storage/recovery, startup/Tray behavior, StarDesk Start Session discovery, 3-minute credential sync, Coin meter/settlement, FIFO/expiry, STOP/SHUTDOWN, floating Coin panel, fullscreen safety, one-time minimize, WoL Relay, Admin APK, Remote APK, Partner APK, tariff, or other existing API/RPC contracts.

The DB051 Remote Play guard remains organization-wide because a proven Remote Play-device ↔ Agent-rental-PC mapping has not been established. One unsettled Remote Play session can still keep every PC awake; do not narrow this condition without mapping proof and multi-PC isolation tests.

## Validation and deployment state

- Parent baseline is the exact 0.3.14 source SHA above.
- Source regression suite includes inherited Agent tests and new 0.3.15 contract coverage.
- Windows x64 Service/Tray publish, installer, package and artifact upload: pending CI.
- DB058 disposable PostgreSQL apply/idempotency/role-grant/pulse smoke: pending.
- Termux updater Bash syntax/contract: pending CI.
- Live Termux --audit/backup/apply: not run.
- Physical Windows test: not run. Must use a dedicated idle PC, never a PC currently rented by a customer.
- Physical test matrix: Admin policy persists after Service restart; no Sleep during Coin requested/connected, pending STOP, Remote Play or UIA UNKNOWN; user input resets counter; Sleep executes after DB-defined idle interval; wake resumes Agent; Hibernate occurs after configured HIBERNATEIDLE interval; fullscreen blocks Sleep; DB/Tray failure is fail-closed; direct StarDesk disconnect is detected; DB ends only after positive evidence; next renter is unaffected; STOP/SHUTDOWN, pairing, sync, fullscreen and WoL continue working.

CI_PASS or source-contract PASS is not LIVE_VERIFIED. No production DB, API service, or rental PC has been modified by this candidate.


## Build evidence update — 2026-12-21

- Windows Agent Desktop build Actions run **#50764086508 (run #444): SUCCESS**. Built Agent source commit: `3b402ca39dcea4dd3413ec74451058388338b4fc`.
- Source contracts: **116 passed / 0 failed**. DB058 updater `bash -n`: PASS. Windows x64 Service publish: PASS. Tray publish: PASS. Inno Setup compile/package integrity: PASS.
- Installer artifact ID `17421644250`, ZIP size 75,009,704 bytes, ZIP SHA-256 `85b1d71a10c70a68b883dbbbd69c9beebf5b36fcc085c750739dbb36f5933954`, expires 2027-01-20.
- Extracted installer EXE: 75,539,815 bytes, SHA-256 `ac926f89172291ba214ed4d738bf28c7c72e11d439b6ab2b3eb45d6dca0fb2a4`.
- Combined portable artifact ID `17422317100`, size 256,661,779 bytes, archive SHA-256 `4b7c4e80798c70e3292c76a09358f86ec3a245d4cb6ca8300362016f66f91cbb`, expires 2027-01-20.
- Pairing Recovery 039 source contract + PostgreSQL regression passed in run #50764086455. Its separate legacy 0.3.3 installer build failed because the script expected an outdated hardcoded filename after shared installer source advanced to 0.3.15. Workflow was made source-version-aware in commit `d6a4fa1ad92b26f08353a4fae1d93916c9d97e28`; rerun pending.
- DB058 disposable PostgreSQL apply/idempotency/grant/pulse smoke, live Termux audit/apply, and physical PC testing remain OPEN. The build is a CI-verified candidate, not LIVE_VERIFIED.
