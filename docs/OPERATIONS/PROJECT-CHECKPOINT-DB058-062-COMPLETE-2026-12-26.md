# Project checkpoint — Unified DB058–DB062 Termux candidate

Date: 2026-12-26 (Asia/Jakarta)
Repository: `anigamesready/Billing_stardesk_custom`
Branch: `feature/db-unified-058-062-pc-partner-20261226`
Latest documentation checkpoint: `854a2e03e14f54d97a31c59e03c62cb342b8826a`
Last source/test commit: `149114b6eedf6d303f9199601a3012255d44f104`
Draft PR: https://github.com/anigamesready/Billing_stardesk_custom/pull/56
Previous fallback: https://github.com/anigamesready/Billing_stardesk_custom/pull/55

## Included scope

| Module | Scope | State |
|---|---|---|
| DB058 Admin Rental Archive | Existing Admin archive baseline retained | Base dependency |
| DB057 Remote WoL Queue Recovery | Dependency for Remote WoL DB058 | Included |
| DB058 Remote WoL Multi-PC | Multi-PC shared Relay, FIFO, per-PC request guard, no Coin debit | Included |
| DB059 Partner | Public referral registration | Included |
| DB060 PC inventory | Renter Remote dashboard selects a valid, non-revoked Agent per existing PC ID; keeps paired/offline PCs | Included |
| DB061 Coin continuity | FIFO-aware projected end time; separate lot rows and provenance preserved | Included |
| DB062 Partner | Manual Partner-specific commission rate, Partner-only transaction privacy cap | Included |

## PC identity and PLAY safety

- The DB060 migration replaces the Remote dashboard Agent `LEFT JOIN LATERAL` with an inner `JOIN LATERAL` that only selects a non-revoked Agent, ordered by heartbeat/update and limited to one Agent per `rental_pc_id`.
- A paired-but-offline PC remains visible. A PC with only revoked/unpaired Agent rows is not shown in renter list.
- Existing partial unique active-Agent-per-PC index and Admin restore path remain the canonical pairing guards.
- The updater reports same-Windows-hostname collisions across different `rental_pc_id` values as audit candidates. It does not delete/merge PC records: hostname/GPU is not enough to prove two records are the same physical PC.
- Actual PLAY after revoke/re-pair and physical duplicate cleanup remain pending device acceptance.

## Partner fee and privacy

- DB062 adds `partner_profiles.commission_rate_percent numeric(5,2)`, default 10%, range 0–100%.
- Admin RPC `androiddb_v0_admin_partner_set_commission_rate(text,uuid,numeric)` is owner-scoped and writes an audit event with old/new rate.
- Top-up commission trigger snapshots current Partner rate for new eligible first-five QRIS top-ups/member. Existing commission ledger rows and rate/amount snapshots are not recalculated.
- Partner context no longer returns aggregate `topup_volume_rp`; member top-up display and commission history are limited to five eligible QRIS transactions/member.
- Admin reporting is restored to full top-up turnover if DB053's historical first-five display CTE was installed.

## Unified Termux updater

Path: `backend/android-db/termux/upgrade-stardesk-db-unified-058-062.sh`
Blob SHA-1: `eb90ce5683dcd890cb3e64e465963b01f51c8b58`
Pinned source ref for migrations/API: `58b71970ec7410afbe62ca6fcb67590e1ba252fa`

Modes:
- `--audit`: read-only DB/API/health/role/metadata/function marker/active-session/duplicate-PC candidate checks.
- `--apply`: requires zero CONNECTED sessions, zero unexpired REQUESTED reservations and zero pending Agent STOP; takes custom-format pg_dump, verifies with `pg_restore --list`, then applies missing migrations transactionally with typed confirmation `APPLY-DB-UNIFIED-058-062`.
- `--activate-api`: separate guard; backs up API source and restarts only `stardesk-custom-v0-api` (8789); checks health and restores prior source on failure.

No wallet, coin lot, ledger, top-up, or rental-session rows are intentionally rewritten. No PC row is deleted/merged. No PostgreSQL, Agent, Relay/WoL, Netlify or legacy 8788 service is restarted.

## CI evidence

- Workflow: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51944338608
- Result: SUCCESS on source/test commit `149114b6eedf6d303f9199601a3012255d44f104`.
- Node source tests: 30 passed, 0 failed.
- API source syntax, Admin/Partner inline JavaScript syntax and Termux Bash syntax: PASS.
- PostgreSQL 16 disposable integration: DB053 baseline plus DB054/055/056, DB057 Agent reconciliation, DB057 WoL recovery, DB058 Admin + Remote WoL Multi-PC, DB059, DB060, DB061 and DB062: PASS.
- Final integration line: `PASS: DB057/058 WoL + DB058 Admin + DB059 + DB060 PC inventory + DB061 FIFO + DB062 per-Partner rate/privacy.`

CI PASS is not LIVE. CI did not touch the Redmi production DB.

## Deployment status and next gate

- The first Redmi Termux --audit was run on 2026-12-27 and stopped safely because DB060 expected the wrong dashboard Agent-join shape. No production DB mutation or API restart occurred. The corrected updater now passes CI run #47; a fresh live --audit on the corrected pin is still pending. No apply, production pg_dump or API 8789 activation has been performed.
- Admin/Partner source UI changes require separate APK/Web build and install/deploy before the new controls appear in installed apps.
- No physical PC duplicate identity / PLAY / revoke-restore acceptance has been performed.
- Keep this PR in Draft. Do not replace installed apps or API until fresh live audit, verified backup/apply, guarded API activation, app delivery and physical acceptance pass.
- Next action is Termux `--audit` only. Review returned marker, counts, role, backup prerequisites and duplicate PC candidates before authorizing any apply.


## Live Redmi audit finding — 2026-12-27

The first DB058–DB062 updater --audit stopped safely at DB060 because the live dashboard uses a direct Agent join (LEFT JOIN androiddb_v0.agent_devices d ON ...), whereas the migration expected an Agent-specific lateral join with alias ad. The separate session-estimate lateral join caused the first diagnostic to inspect the wrong block. No production DB mutation or API restart occurred.

The DB060 correction supports both known exact legacy shapes and changes only the Agent join into an inner one-row-per-PC selection constrained to non-revoked Agents. The CI PostgreSQL fixture is converted to the live direct-join shape before migration. New Termux audit must pass before any apply; no live deployment is claimed.


## DB060 deployed-shape correction — 2026-12-27

- Live Redmi diagnostic evidence: the dashboard uses the single-line direct Agent relation LEFT JOIN androiddb_v0.agent_devices d ON d.rental_pc_id=pc.id AND d.org_id=pc.org_id; a separate LEFT JOIN LATERAL belongs to the active rental-session lookup.
- Corrected migration now supports both that direct join and the known legacy Agent-specific LATERAL join. Only the Agent relation is changed to an inner LATERAL that selects one non-revoked Agent per PC. Other joins, public_session_estimate, privileges and all existing PC/Agent/session rows are preserved.
- Latest branch head: ab8c54a5a2a023e13520d02b5db494be2362ac88. Migration blob: 8e2172bc03adffd3e31490961c7d73d27f5fbf91. Updater blob: 1cc5332f74ab49fb2f5e88fb04806092eaa2dc7d. Updater migration source ref: 971d72db7fcdda7de31381f30a20947e5ef57fcf.
- CI run #47: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52028724887 — SUCCESS; 30/30 Node tests, syntax checks and PostgreSQL 16 full integration passed. Integration forced the exact Redmi direct-join shape and verified DB060 idempotence on a second run.
- The live --audit failure was fail-closed and non-mutating. Rerun the corrected updater in audit mode only; do not apply until its actual live output is reviewed.


## Remote PC inventory cleanup — 2026-12-27 (PR #56, SAFE-TEST / NOT LIVE)

- **Screenshot source confirmed:** the footer `ANI GAMES READY • ANDROID DB v0` belongs to `android-client/app/src/main/assets/index.html`. Both the Android Remote APK and Remote web asset are now patched so the behavior remains consistent.
- **Database:** DB060 now joins exactly one non-revoked Agent per PC and requires `pc.enabled IS TRUE`; it also upgrades the previous candidate DB060 body that selected one Agent but did not filter Owner-disabled PCs. The public session estimate and current Coin/session APIs are retained.
- **Member UI:** Owner-disabled, revoked and unpaired PC rows are filtered from the inventory. Duplicate cards sharing the same stable dashboard PC ID are collapsed to one. Online Agent PCs stay in the main list; offline-but-valid PCs remain in a collapsed POWER ON section so the existing WoL route is preserved.
- **Physical identity limitation:** repeated display names across distinct `rental_pc_id` rows are reported as audit candidates only. Do not auto-delete/merge based on display name, GPU or Windows hostname. Confirm physical identity before a manual canonical-record repair.
- **Termux updater:** pinned to DB060 source commit `59576ed34d4cccb86191b944272fe6c9ed7e1772` and migration blob `f7b693a2931bb97713c4abb7e69c050c223cd33c`; read-only audit now reports Owner-disabled count, multiple valid Agents per PC and duplicate display-name candidates.
- **APK:** candidate bumped from 1.0.4 to `1.0.5-pc-inventory-cleanup` (versionCode 42) with isolated SAFE-TEST package suffix; existing app data/login/pairing preferences are not intentionally changed.
- **Commits:** DB/UI/test source `59576ed34d4cccb86191b944272fe6c9ed7e1772`; updater/APK version/build metadata `5faa103f9f43aabe2c60ef6a97f9d85d6803452d`.
- **Validation/deployment:** CI runs and artifact checks pending at this checkpoint. No live DB apply, API restart, APK install, Netlify deploy, PC deletion or data merge has occurred. The two existing pending Agent STOP commands remain a hard production DB apply blocker.


## Validation closure update — 2026-12-27

- The test-only correction in commit 36bd774 restored the existing DB058–061 fallback updater's original contract; the fallback updater itself was not altered.
- Unified DB058–062 workflow run 52032914965 completed SUCCESS at PR head 36bd774bca61d867c1807c53a6ccf5bff4946c4d. Source contracts, JS syntax, Termux Bash syntax and PostgreSQL 16 integration all passed, including applying DB057–DB062 on a disposable DB053 baseline.
- Remote APK 1.0.5 build run 52032684988 completed SUCCESS. Artifact ID 17944708044. Package: com.anigamesready.stardeskclient.coinrp10.optimization; versionCode 42; versionName 1.0.5-pc-inventory-cleanup-SAFE-TEST; signature v2 verified.
- APK SHA-256: 0db0f07943e6846729c905b73d1dd5f9f5b3f17bbc6f4b019f9972ec039dfb65. Artifact ZIP SHA-256: f00cd5411b2c82f2fc57886a648c499d4ce04035d6cc4b67be7baa6e3e80ff7e.
- PR #56 remains Draft / SAFE-TEST / NOT LIVE. No live DB apply, API restart, Netlify deploy, or physical device acceptance. The two pending Agent STOPs remain the production DB apply blocker.


### Final artifact verification — 2026-12-27

- Latest PR build run 52032914803 succeeded; artifact ID 17944309773.
- Verified APK file: Ani-Games-Ready-Remote-1.0.5-PC-Inventory-SAFE-TEST.apk; package com.anigamesready.stardeskclient.coinrp10.optimization; versionCode 42; versionName 1.0.5-pc-inventory-cleanup-SAFE-TEST; APK Signature Scheme v2 verified.
- APK SHA-256: 90b9c5175a175aa176763c14be9ad95dfbda9f1affd0ff40da210edc358c81e6.
- Artifact ZIP SHA-256: 245a81d06b527d7ae5b5e4c80e989f085e2c1e932be8bf022782a1f6dbe1ef3e.
- This is a SAFE-TEST side-by-side package with the .optimization suffix. No installation or live deployment is claimed.


## Termux updater API-preservation hardening — 2026-12-27 (SAFE-TEST)

- The live Termux API file was manually patched earlier with two Partner route mappings and now has a custom checksum. The previous updater would refuse `--activate-api` for this local-custom checksum; overwriting user-local API changes is not acceptable.
- New candidate classifies unknown API checksums as `PRESERVE_CUSTOM`. Before activation it downloads the pinned API, compares the full exact single-occurrence route mapping lines for Admin rental archive, public Partner registration and Admin Partner rate setter, and syntax-checks the local file. If all match, it backs up and restarts only StarDesk Custom API while preserving the complete local file. Any mismatch fails closed. Canonical hashes retain backed-up install/rollback behavior.
- Read-only audit now emits pending STOP details (ID, PC label, hostname, reason, Agent state, heartbeat and attempt count). Apply remains gated on CONNECTED=0, unexpired REQUESTED=0 and PENDING_STOP=0.
- This commit changes updater logic only. No production SQL, API file, or service has been changed on Redmi.


### Termux updater hardening CI closure — 2026-12-27

- Candidate commit: `f9d9d823c8dd0edb97f29741b443d48a31887b15`; updater Git blob SHA: `e755e36bdf02687c824511eb2eca4644db1c49d6`.
- CI run 52036588116 SUCCESS: 32/32 Node contracts, JavaScript syntax, Termux `bash -n`, PostgreSQL 16 full DB057–DB062 integration and DB060 idempotent re-run passed.
- Integration log confirms DB057/058 WoL, DB058 Admin, DB059 Partner registration, DB060 PC inventory, DB061 FIFO and DB062 Partner rate/privacy. FIFO test confirmed a lot rollover keeps the same rental CONNECTED, emits no STOP, preserves lot provenance and is idempotent.
- API preserve-custom path is syntax/contract validated; real Redmi route equality and API restart are not yet run. The new Termux command should be run with `--audit` only first.
- No live DB apply/API restart/production deployment is claimed. Two pending STOP rows remain the expected apply blocker until Termux audit proves otherwise.
