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
10. **Separate test levels.** A passing source-contract test is not a compile. A successful compile is not a PostgreSQL test. PostgreSQL disposable smoke tests are not a live Redmi test. A package upload is not a physical PC UI test. State each result separately and never imply an unrun test passed.
11. **No silent release or production mutation.** Work on a dedicated branch/PR from the correct release base. Do not merge to the production branch, deploy SQL, replace the live Agent, reset pairing, or alter live data without explicit deployment authorization and a reviewed backup/audit result.
12. **Report honestly.** Give the exact commit/branch, files changed, build version, tests and results, artifact identifiers/expiry, deployment state, and known limitations. Never call the feature "working" solely because code exists.

## Required audit workflow

### A. Identify the live and repository baselines

- Inspect the repo default branch, release branches, recent commits, and exact source files.
- Determine the latest known-good Agent build and the user's installed/final version from the actual supplied artifact, release record, or verifiable repository build metadata.
- Compare the baseline against the candidate: versions, source files, migrations, workflow, installer manifest, capabilities, RPC names/payloads, and feature contracts.
- Inspect live Termux state using non-mutating diagnostics when available: API health (current service port 8789), installed migration/source marker, DB role/schema state, services, backup status, and Agent pairing/heartbeat. Do not infer this state from a branch or screenshot.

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

### F. Required validation matrix

Run and report separately:

| Layer | Required checks |
|---|---|
| Static/source contracts | DB RPC contracts, Agent Service/Tray behavior, UI labels, version, unchanged critical features |
| Script safety | `bash -n`, audit-only behavior, backup creation/validation, preflight/postflight |
| Windows compilation | Publish Service and Tray for win-x64; no compiler errors |
| Installer | Compile EXE, verify expected file names and non-trivial size, portable ZIP, SHA-256 |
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
- CI/PostgreSQL runs validate disposable environments only. The live Redmi database and physical Windows PC remain unverified until their own diagnostics and tests are supplied.


## Project index and patch ledger — mandatory

Current entry points:
- `docs/ANI_GAMES_REPO_INDEX.md` — repository/build inventory and source-of-truth map.
- `docs/OPERATIONS/INDEX.md` — operational status and read order.
- `docs/OPERATIONS/PROJECT-CHECKPOINT-2026-12-20.md` — latest cross-subsystem checkpoint (follow its latest linked replacement when newer).
- `docs/OPERATIONS/CHANGE-RECORD-SOP.md` — required record fields.
- `skills/ani-games-stardesk-maintenance/INCIDENTS.md` — root-cause and prevention history.

Read these before choosing a base, version, migration, or artifact. Re-audit the latest relevant branch heads and source files every task; `main` is not automatically the latest source and documentation branches are not automatically merged.

**Every patch or operational change must update the index in the same branch/PR.** This includes source-only patches, DB migrations, API/RPC changes, Android APKs, Windows Agent/Installer, Relay/WoL, CI workflow changes, releases, live deployment, and rollback. Add a dated record containing:
- date/time Asia/Jakarta, subsystem, reason/incident, baseline and candidate versions;
- exact branch and full 40-character source SHA, PR and clickable repository paths;
- migration filename/blob SHA, API/RPC contract, or an explicit statement that DB/API is unchanged;
- workflow/run, individual job results, and separated test levels;
- artifact ID, name, size, package/version identity, actual binary SHA-256, and GitHub artifact ZIP digest as separate fields;
- install/device evidence, deployment label, risk/rollback, and next action.

Do not report a version as installed merely because a build artifact exists. Do not report a migration as applied because its SQL file or CI smoke exists. Mark missing values `UNVERIFIED`; never infer or truncate checksums. If two branches contain competing migrations or RPC contracts with the same label, document the conflict and stop before applying either until one canonical contract is selected.
