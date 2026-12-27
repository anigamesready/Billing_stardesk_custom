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


## Coin lot rollover and session continuity (DB061)

- Interpret "merge Coin lots while renting" as **one aggregate wallet debit stream across FIFO lots**, not physical lot-row consolidation. Never delete/combine lot rows because each top-up has its own `expires_at`, source and ledger provenance.
- The database-owned charge remains the only authority for Coin arithmetic. Each event locks the rental session, wallet and lot rows, then consumes eligible lots ordered by `expires_at, created_at, id`; one event may finish one lot and continue into the next in the same transaction.
- A lot boundary is not a session boundary and must not enqueue Agent STOP. The rental remains `connected` when the aggregate eligible wallet balance still covers elapsed usage. Exact-zero or aggregate insufficiency retains the existing immediate exhaustion/STOP semantics.
- Projected end-time helpers must walk the whole FIFO queue and account for each lot's expiry. Never return an estimate at the first lot boundary.
- Required regression: two unexpired lots 500 + 2,000 Coin at 700 Coin/hour; one hour tick consumes 500 + 200, leaves 1,800; same session remains connected, Agent pointer is unchanged, STOP count stays zero, ledger records both source lots, and identical event replay does not debit twice. Also test a first lot expiring before its spend duration.
- DB061 is function-only and must preflight the exact current marker `androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056`, native Coin 1/Rp10 and the existing debit-function FIFO/exact-zero contract. It must preserve the shared metadata marker and never rewrite the debit function.



## Patch numbering collisions and the DB058–DB061 bundle (2026-12-26)

- Patch numbers are not globally unique across subsystems. DB058 Admin Rental Archive and DB058 Remote WoL Multi-PC are distinct function-only migrations; preserve both.
- DB057 Agent Stop Reconciliation and DB057 Remote WoL Queue Recovery are also distinct. The DB058 Remote WoL migration requires the DB057 Remote WoL queue function marker. Inspect function bodies and module markers, not filenames alone.
- Current complete candidate is PR #55 / branch `feature/db-unified-058-061-all-patches-20261226`. The audit-first installer is `backend/android-db/termux/upgrade-stardesk-db-unified-058-061.sh`; read its pinned source and backup/idle gates before running it.
- DB060 renter policy uses APK-only local secure acknowledgement to preserve the selected architecture. Do not add the alternative DB060 SQL policy acknowledgement migration or change top-up expiry tiers in DB unless the product contract is explicitly redesigned.
- DB061 updates projected end-time calculation only. Coin debit remains FIFO across separate provenance lots within the same rental event; lot expiry and ledger history are not merged/deleted; crossing a lot boundary must not disconnect the renter or enqueue STOP.
- CI PASS is not LIVE. Require fresh Termux evidence, verified backup, separate API activation, APK install/login/PLAY/STOP/Power-On tests, WoL same-Relay multi-PC test, and Admin/Partner route checks before declaring deployment complete.


### Final CI result — 2026-12-26 (SAFE-TEST; not deployed)

- Full DB058–061 workflow: PR run https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936536637 and push run https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936530408 — **success** on code commit b4bda74327e4649b0f1a14ea905369742f124628.
- Source contract/syntax stage: 24 tests, 24 passed, 0 failed.
- PostgreSQL 16 integration: complete DB053 baseline + DB054/055/056 + DB057 Agent reconciliation + DB057 Remote WoL queue + both DB058 features + DB059 Partner + DB061 FIFO — **PASS**.
- FIFO continuity smoke: one rental tick spans oldest and next Coin lots, keeps the same rental CONNECTED, emits no STOP, preserves per-lot provenance, checks expiry-aware ETA, and is idempotent — **PASS**.
- Remote Play 1.0.4 APK build: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936536635 — **success**. Artifact: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936536635 (artifact id 17907497339; size 2,576,914 bytes; archive SHA-256 a1d2ce098ea1a35f2afe12dc3ab66fced57478572bb4b2f9c1992f56d73b41d5). VersionCode 41, versionName 1.0.4-apk-only-renter-policy-SAFE-TEST.
- CI source commit b4bda74327e4649b0f1a14ea905369742f124628; all later commits on this candidate branch only append documentation/index/skill records, with no production source changes after the passing CI commit.
- CI PASS does not equal LIVE. The Redmi/Termux audit, database backup/apply, API 8789 activation, Netlify deployment, APK install, and physical iPhone/PC/Relay acceptance have not been performed. Keep this PR in Draft until those gates pass.

## Unified DB058–DB062 Termux deployment (2026-12-26)

- Source of truth: PR #56, branch `feature/db-unified-058-062-pc-partner-20261226`; keep PR #55 as the DB058–061 fallback.
- Updater: `backend/android-db/termux/upgrade-stardesk-db-unified-058-062.sh`; audit mode must remain read-only, apply must require idle CONNECTED/REQUESTED/STOP counts and verified custom-format pg_dump, and API activation must remain separate.
- DB060 only selects one non-revoked Agent per existing `rental_pc_id`, retaining offline-but-paired PCs. It does not delete/merge physical PC records. A same-hostname collision is not proof of the same hardware; require stable hardware identity and review before any canonicalization.
- DB062 stores a per-Partner 0–100% fee with 2 decimal places. Commission rate is snapshotted on future eligible first-five top-ups/member; never recalculate old ledger rows after an Admin rate change.
- Partner-facing context/API must omit aggregate turnover and Partner transaction display/history must not exceed five eligible QRIS top-ups per member. Admin reports retain full turnover.
- CI run #36 (2026-12-26) passed: 30 tests, syntax checks, and complete PostgreSQL 16 DB053–DB062 integration. CI does not equal LIVE.
- Before deployment: fetch exact pinned script, run `--audit`, inspect baseline/roles/function markers/duplicate PC candidates/active counts, then separately approve/apply only with zero active counts. Verify backup. Run `--activate-api` only after DB postflight. Rebuild/deploy Admin and Partner UI independently and test login, Partner fee save, five-top-up view, PC revoke/restore, PLAY, WoL and stop/continuation.
- Incident prevention: run shell syntax and execute the actual audit SQL in disposable PostgreSQL; a Bash script can pass `bash -n` while embedded SQL still contains invalid syntax. Keep a contract test for each critical audit SQL query.

## Live function-shape diagnostics (2026-12-27)

- When a migration replaces one relation inside a large PL/pgSQL function, inspect all occurrences of the target table and every relevant JOIN context. Never infer the target Agent join from the first agent_devices occurrence or the first LEFT JOIN LATERAL; the latter may belong to a rental-session subquery.
- Record the exact pg_get_functiondef context from the running device. A known direct LEFT JOIN agent_devices d and a known Agent-specific LEFT JOIN LATERAL are distinct supported baselines; use exact, separately validated anchors for each.
- The migration must preserve unrelated JSON keys, public estimate helpers, SECURITY DEFINER owner, runtime grants, and other lateral joins. Unknown/custom shapes remain fail-closed.
- Execute a PostgreSQL integration test with the live Redmi function shape before publishing a new pinned updater. Bash syntax and source-contract tests alone are insufficient.


## Remote PC inventory visibility and duplicate prevention

- Confirm the screen/source from the footer or build metadata first. The Android native Remote APK inventory is `android-client/app/src/main/assets/index.html`; the equivalent browser client is `web-remote/index.html`.
- Apply server-side `rental_pcs.enabled IS TRUE` and one valid, non-revoked Agent per PC in `api.androiddb_v0_remote_dashboard(text)`; also filter Owner-disabled/revoked/unpaired rows defensively in both clients.
- Deduplicate only by stable dashboard PC ID (`device_id` / rental_pc_id). Identical display names across separate rental_pc IDs are not proof of one physical PC; audit and obtain a stable physical identity before merging.
- Keep offline-but-valid PC records in a collapsed POWER ON group when preserving WoL. Never make an offline Agent PLAY-ready.
- Verify both APK and web inline JavaScript, Android build identity/version, DB060 disposable PostgreSQL integration and read-only Termux updater preflight. Do not claim live success from source contracts alone.


## Validation note — 2026-12-27

- Remote PC inventory cleanup now has CI evidence: DB058–DB062 unified test workflow 52032914965 SUCCESS; Remote Play 1.0.5 build 52032684988 SUCCESS, APK v2 signature verified, versionCode 42 and package suffix .optimization retained.
- Production changes remain blocked until the two durable pending STOP commands are completed by authenticated Agents. Do not manually clear them or delete/merge Agent/PC records.


### Final artifact verification — 2026-12-27

- Latest PR build run 52032914803 succeeded; artifact ID 17944309773.
- Verified APK file: Ani-Games-Ready-Remote-1.0.5-PC-Inventory-SAFE-TEST.apk; package com.anigamesready.stardeskclient.coinrp10.optimization; versionCode 42; versionName 1.0.5-pc-inventory-cleanup-SAFE-TEST; APK Signature Scheme v2 verified.
- APK SHA-256: 90b9c5175a175aa176763c14be9ad95dfbda9f1affd0ff40da210edc358c81e6.
- Artifact ZIP SHA-256: 245a81d06b527d7ae5b5e4c80e989f085e2c1e932be8bf022782a1f6dbe1ef3e.
- This is a SAFE-TEST side-by-side package with the .optimization suffix. No installation or live deployment is claimed.


## Termux API activation with local custom source

- Never overwrite an unknown local `server.mjs` merely to install required RPC mappings.
- For a custom checksum, compare the full mapping lines (single occurrence each) for Admin rental archive, public Partner signup and Admin Partner commission setter byte-for-byte against the pinned source. Preserve all other local source changes. If any mapping differs or local syntax fails, stop without restart.
- Back up before restarting only the StarDesk Custom API. In preserve mode verify the original local blob hash remains unchanged and health checks pass. Canonical known hashes may use pinned source install/rollback.
- Print durable pending STOP details in read-only audit; never clear or confirm STOP directly in SQL.


### Termux updater hardening CI closure — 2026-12-27

- Candidate commit: `f9d9d823c8dd0edb97f29741b443d48a31887b15`; updater Git blob SHA: `e755e36bdf02687c824511eb2eca4644db1c49d6`.
- CI run 52036588116 SUCCESS: 32/32 Node contracts, JavaScript syntax, Termux `bash -n`, PostgreSQL 16 full DB057–DB062 integration and DB060 idempotent re-run passed.
- Integration log confirms DB057/058 WoL, DB058 Admin, DB059 Partner registration, DB060 PC inventory, DB061 FIFO and DB062 Partner rate/privacy. FIFO test confirmed a lot rollover keeps the same rental CONNECTED, emits no STOP, preserves lot provenance and is idempotent.
- API preserve-custom path is syntax/contract validated; real Redmi route equality and API restart are not yet run. The new Termux command should be run with `--audit` only first.
- No live DB apply/API restart/production deployment is claimed. Two pending STOP rows remain the expected apply blocker until Termux audit proves otherwise.
