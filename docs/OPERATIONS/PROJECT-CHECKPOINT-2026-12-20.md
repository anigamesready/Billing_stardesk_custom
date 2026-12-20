# StarDesk Custom — Project Checkpoint & Source Index

**Audit date:** 2026-12-20 (Asia/Jakarta)  
**Repository:** https://github.com/anigamesready/Billing_stardesk_custom  
**Documentation branch:** \`docs/project-index-checkpoint-20261220\`  
**Purpose:** one reliable entry point for DB/API, Admin, Remote, Partner, Owner, Windows Agent, CI artifacts, deployment evidence, source locations, and rollback decisions.

> **Important:** this is a documentation checkpoint, not a production release. Source branches are separate and are not automatically integrated. CI success, an uploaded artifact, a user-reported install, and a live-verified deployment are four different evidence levels.

## 0. Read this before any StarDesk task

1. Read this checkpoint and \`docs/OPERATIONS/INDEX.md\`.
2. Read \`docs/ANI_GAMES_REPO_INDEX.md\`, \`docs/OPERATIONS/CHANGE-RECORD-SOP.md\`, \`skills/ani-games-stardesk-maintenance/SKILL.md\`, and \`skills/ani-games-stardesk-maintenance/INCIDENTS.md\`.
3. Audit the current GitHub branch heads and exact commit SHAs. Never assume \`main\` is the latest working source.
4. Verify the installed PC/phone version from the actual device or artifact. A branch name, version label, or CI artifact is not deployment proof.
5. For DB work, query the real Termux database read-only first. Verify schema/source markers, roles, database name, service/port, and current sessions before selecting an updater.
6. Record every subsequent patch in the dated change record and update the central index in the same branch/PR.

## 1. Status vocabulary

| Label | Meaning | Minimum evidence |
|---|---|---|
| SOURCE_ONLY | Source exists; no verified artifact | Exact branch + commit + source path |
| CI_PASS | Automated checks/build passed | Workflow run and job results |
| SAFE_TEST | Test artifact exists; not production approved | Artifact ID, binary SHA-256, package identity |
| USER_INSTALLED | User reports installed | Exact version/device/date and scenarios reported |
| LIVE_VERIFIED | Live DB/API/device behavior verified | Read-only/live output or controlled physical test |
| RELEASE_APPROVED | User explicitly approves production | Explicit approval + all release gates |
| SUPERSEDED | Newer candidate replaces this candidate | Preserve history; do not use as the base without comparison |
| BLOCKED | A required gate failed or baseline mismatch | Failure log and next action |
| UNVERIFIED | Evidence is missing or stale | State exactly what must be checked |

**Never promote CI_PASS to LIVE_VERIFIED, or SAFE_TEST to RELEASE_APPROVED, by inference.**

## 2. Executive status as of 2026-12-20

| Subsystem | Latest source/candidate found | Latest evidence | Production/live conclusion |
|---|---|---|---|
| DB/API | DB057 STOP reconciliation; two competing DB058 implementations | DB057 PostgreSQL smoke passed in CI; DB058 archive PostgreSQL regression failed in latest run | Live DB marker and migration application: **UNVERIFIED** |
| Admin | 0.5.8 Rental Archive SAFE-TEST | APK build passed; latest DB regression job failed | **BLOCKED / not production-approved** |
| Remote | 1.0.3 WoL Multi-PC SAFE-TEST | PostgreSQL/source tests and APK build passed | Device installation and physical WoL: **UNVERIFIED** |
| Partner | 0.2.7 five-top-up cap preview | APK in 13-Dec integrated bundle; checksum verified | Current live installation: **UNVERIFIED** |
| Owner | 0.1.3 Owner Pro preview; combined Admin 0.5.7 + Owner 0.1.2 candidate | Integrated APK bundle and isolated CI tests exist | DB046/047 live application and Owner payout lifecycle: **not verified** |
| Windows Agent | 0.3.12 Unified STOP candidate | Windows build artifact produced; earlier source/DB057 CI gates passed | Candidate not production-approved; actual 0.3.12 PC installation: **UNVERIFIED** |
| WoL Relay | Multi-Relay Android SAFE-TEST | CI artifact produced 18-Dec | Live relay/PC binding and physical power-on: **UNVERIFIED** |

### Known accepted/rollback reference

The operations index records **Agent Desktop 0.3.6** as the user-accepted baseline (source SHA \`47e4f2268daa7c7d7afcc799731e2ba1bb54d888\`, branch \`feature/agent-session-minimize-058-20261216\`). Preserve it as a rollback reference. Do not replace it with 0.3.12 solely because 0.3.12 has a newer version label or a CI artifact.

The user has reported later Agent patch use on operational PCs in project conversations, but the currently installed version and binary hash per PC must be re-read before any upgrade. In particular, do not assume PC3060 is on 0.3.12.

## 3. Database and API — authoritative source map

**Architecture rules**
- One authoritative StarDesk Custom database: \`stardesk_custom_v0\`.
- PostgreSQL Termux socket/port: \`5432\`.
- Dedicated API: \`127.0.0.1:8789\`, service \`stardesk-custom-v0-api\`.
- Roles: \`stardesk_v0_owner\`, \`stardesk_v0_runtime\`, \`stardesk_v0_login\`.
- Application schemas: \`androiddb_v0\`, \`private\`, \`api\`.
- Legacy system/API port \`8788\` is out of scope. Do not restart or migrate it during StarDesk changes.
- No dual-DB, DB1/DB2, fallback-DB, dual-write, or database synchronization architecture.

**Source locations**
- Migrations: [backend/android-db/migrations](https://github.com/anigamesready/Billing_stardesk_custom/tree/feature/admin-rental-archive-058-20261220/backend/android-db/migrations)
- API: [backend/android-db/server](https://github.com/anigamesready/Billing_stardesk_custom/tree/feature/admin-rental-archive-058-20261220/backend/android-db/server)
- Termux updaters: [backend/android-db/termux](https://github.com/anigamesready/Billing_stardesk_custom/tree/feature/admin-rental-archive-058-20261220/backend/android-db/termux)
- Owner deployment notes: [backend/android-db/deploy/owner-pro-046-047](https://github.com/anigamesready/Billing_stardesk_custom/tree/feature/owner-portal-admin-fifo-20261210/backend/android-db/deploy/owner-pro-046-047)

### Current migration topics

| Migration | Source file | Purpose | Evidence/status |
|---|---|---|---|
| DB046 | \`046_owner_pro_pc_revenue_claims.sql\` | Owner PC assignment, fee policy snapshots, revenue ledger, claims/audit | CI-tested; live not proven |
| DB047 | \`047_coin_meter_total_lots_fifo_projection.sql\` | Projected finish across all non-expired FIFO lots | CI-tested; live not proven |
| DB048 | \`048_agent_pulse_request_batch.sql\` | Agent heartbeat/monitor/STOP/meter pulse | Baseline marker must be verified live |
| DB049–052 | \`049\` through \`052\` migration files | WoL multi-relay, sleep, hibernate/power policy, Remote power-on | Source/integration evidence; live ledger must be read |
| DB053 | \`053_partner_first_five_topups_turnover.sql\` | Partner referral turnover capped at first five approved top-ups per client lifetime | Source contract and integrated artifact |
| DB054 | \`054_agent_authorization_revocation_stop.sql\` | Durable STOP on rental/client authorization revoke | Source + CI history |
| DB055 | \`055_session_safety_restore.sql\` | UNKNOWN is not disconnect; durable STOP and session guard | Source + PostgreSQL test history |
| DB056 | \`056_androiddb_v0_wol_multi_pc.sql\` | One relay can serve multiple PCs | Source + WoL CI artifact |
| DB057 | \`057_agent_stop_session_reconciliation.sql\` | Reconcile missing/stale Agent session pointer from the correct connected rental row | PostgreSQL 16 smoke and updater contracts passed in CI; live application not proven |
| DB058-A | \`058_admin_rental_soft_delete.sql\` | One DB058 soft-delete implementation with its own RPC/API contracts | Separate branch; full CI passed on run 50596168593 |
| DB058-B | \`058_admin_rental_archive_safe_delete.sql\` | Newer archive implementation; preserves financial/session history and separates DB apply from API activation | Latest PostgreSQL CI failed postflight; do not apply |

### DB057 deployment gate

Pinned updater:
- \`backend/android-db/termux/upgrade-stardesk-agent-stop-reconciliation-057.sh\`
- It is audit-first, verifies the migration Git blob, requires a valid DB backup on apply, and does not restart PostgreSQL/API.
- The script expects metadata \`androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056\` and dedicated StarDesk roles.
- Migration source commit used by the updater: \`d2eb0a9cee29a348faeed3a64db4bf16ac9c135e\`.
- Expected DB057 migration Git blob: \`4c18d2b9794a3f4cf43f31d274ebbdbc610f5cea\`.

**Live state warning:** the exact current Termux metadata and a completed DB057 postflight have not been established in this checkpoint. A prior 2026-12-05 observation had schema/source marker \`androiddb_v0_043_admin_reporting_agent_fallback\`; that is historical, not a claim about 2026-12-20. Re-read live metadata before using DB057. If it is not the exact supported baseline, stop; do not bypass the guard.

### DB058 conflict — do not mix implementations

Two branches contain different DB058 designs and incompatible function signatures/activation assumptions:

1. **Soft-delete variant:** branch \`feature/admin-rental-soft-delete-058-20261220\`; branch head \`2feb3cb4b90b2933ed2f0da3fb3dc197ee42eea5\`; run [50596168593](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50596168593) passed source contracts, PostgreSQL 16 DB055/057/058 smoke, and APK build. Its API/SQL contract includes \`api.androiddb_v0_admin_delete_rental(text,uuid,text)\`.
2. **Archive variant:** branch \`feature/admin-rental-archive-058-20261220\`; branch head \`aedc5f1e41c0d03ded207dda6f0274e0e04993f0\`; latest run [50598847486](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50598847486). Source/Termux checks and APK build passed, but disposable PostgreSQL job failed with \`ADMIN_RENTAL_ARCHIVE_058_POSTFLIGHT_FAILED\`. Its RPC is \`api.androiddb_v0_admin_delete_rental(text,uuid)\`, and API activation is separate and requires zero connected rentals and zero unexpired reservations.

These are **not interchangeable**. Do not run both migrations, cherry-pick one updater onto the other API, or infer success from matching number 058. Select one canonical implementation only after reviewing the full DB/API/UI contract, fixing the failing regression, and running the complete supported migration chain. No live DB058 application is confirmed.

## 4. Admin Android

**Latest candidate**
- Version: \`0.5.8-rental-archive-safe-SAFE-TEST\`
- Version code: \`31\`
- Package: \`com.anigames.billingadmin.coinrp10.fix052.optimization\`
- Source path: \`admin-androiddb-v0/app/\`
- Branch: \`feature/admin-rental-archive-058-20261220\`
- Artifact: \`Ani-Games-Admin-AndroidDB-v0.5.8-Rental-Archive-SAFE-TEST.apk\`
- Artifact ID: \`17355181513\`
- Artifact SHA-256 (APK binary): \`1cc86f6f4a8aa27016235084570682986aae426e26aef97f93e6327210320fd1\`
- GitHub artifact ZIP digest: \`b2a5c6a4fb76eeec99eb8ce2d8db783e41af65a2af93526a329ee195319dad9e\` (this is the ZIP digest, not the APK file hash).
- CI run: [50598847486](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50598847486).
- Build/source-contract jobs: PASS. PostgreSQL DB058 archive regression: FAIL.
- The APK is a debug SAFE-TEST package; do not treat it as production-signed or release-approved.

**Source paths**
- App/UI: \`admin-androiddb-v0/app/src/main/assets/index.html\`
- Gradle identity: \`admin-androiddb-v0/app/build.gradle\`
- DB058 archive migration: \`backend/android-db/migrations/058_admin_rental_archive_safe_delete.sql\`
- Termux updater: \`backend/android-db/termux/upgrade-stardesk-admin-rental-archive-058.sh\`
- Workflow: \`.github/workflows/build-admin-rental-archive-058.yml\`

## 5. Remote Android

**Latest candidate**
- Version: \`1.0.3-remote-wol-multipc-058-preview\`
- Version code: \`40\`
- Package: \`com.anigamesready.stardeskclient.coinrp10.optimization\`
- Source path: \`android-client/\`
- Branch: \`fix/remote-wol-same-account-multipc-058-20261218\`
- Source commit: \`814524605255e781f6e7cfdb8789a3fb3e1886c0\`
- Artifact: \`Ani-Games-Ready-Remote-1.0.3-WoL-Multi-PC-058-SAFE-TEST.apk\`
- Artifact ID: \`17245050803\`
- APK binary SHA-256: \`9a91a076297de94f531c87d2dc29a8ca453130213a7436be9607680308d6006b\`
- GitHub artifact ZIP digest: \`80c48c318681ac8003b6f964ad642413d7bb47d8dfa98f12cdfef4280aed8765\`.
- CI run: [50336079342](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50336079342), PostgreSQL/source contracts PASS and APK build PASS.
- APK size: 2,708,756 bytes. Physical install, account/PC selection, WoL relay ACK, Agent heartbeat freshness, StarDesk pairing readiness, and actual power-on on the user's LAN: **UNVERIFIED**.
- Manifest label mismatch: application label still says Remote 1.0.0 while Gradle versionName is 1.0.3; align branding metadata before production release.

**Source paths**
- UI/app: \`android-client/app/src/main/\`
- Gradle: \`android-client/app/build.gradle\`
- Manifest: \`android-client/app/src/main/AndroidManifest.xml\`
- WoL/Remote DB migrations: \`backend/android-db/migrations/052_remote_client_wol_power_on.sql\`, \`056_androiddb_v0_wol_multi_pc.sql\`
- Relevant SAFE-TEST build workflow is on the candidate branch under \`.github/workflows/\`.

## 6. Partner

**Latest identified package/source**
- Version name in Gradle: \`0.2.7-partner-5topup-direct-pinned-preview\`
- Version code: \`8\`
- Package: \`com.anigames.reseller.androiddb.partnerfix024\` (debug build suffix may add \`.optimization\`)
- Editable source: \`reseller-android/\`
- Five-top-up cap migration: \`backend/android-db/migrations/053_partner_first_five_topups_turnover.sql\`
- Contract test: \`tests/partner-5-topup-cap-contract.test.mjs\`
- Integrated source branch: \`release/remote-wol-owner-partner-cap-20261213\`, source commit \`32c10e5adc33a8f7afcd9815e24b84935cc61926\`.
- Integrated bundle CI: [49139221075](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49139221075), all Android, Windows, source, validation and packaging jobs PASS.
- APK in bundle: \`Partner.apk\`, 37,194 bytes.
- APK binary SHA-256: \`0b3d117645b11b6e4c576d4c757ea9bbdad1ffeabc6115eefc553175c389a061\`.
- Bundle artifact ID: \`16687215753\`; GitHub artifact ZIP digest: \`8740a00ff70468c171f99858d6799dc14c1b6f7840f22897e29c5736b358d78f\`.

Business rule: Partner referral turnover uses the first five approved QRIS top-ups over the **client's lifetime**. Top-up six onward remains a valid wallet top-up for the client, but is excluded from Partner referral turnover/commission. The agreed commission model is 10% of eligible top-up value for those first five top-ups; claim and payment approval are separate from turnover reporting.

**Status boundary:** artifact/CI evidence exists; latest actual Partner app installation, live login, registration, claim approval, and payout ledger behavior are not proven by this checkpoint. Do not state that source-only 0.2.7 is a newer installed package unless device evidence is supplied.

## 7. Owner Pro

**Latest identified standalone package**
- Version: \`0.1.3-owner-pro-pinned-preview\`
- Version code: \`4\`
- Package: \`com.anigames.owner.androiddb.ownerpro\` (debug suffix: \`.power049test\`)
- Source path: \`owner-android/\`
- Integrated source branch: \`release/remote-wol-owner-partner-cap-20261213\`, source commit \`32c10e5adc33a8f7afcd9815e24b84935cc61926\`.
- Integrated APK: \`Owner-Pro.apk\`, 38,759 bytes.
- APK binary SHA-256: \`f3e8400b7322878b604fcb00802a5323cfc7627944a0b10f396481c8360712b7\`.
- Bundle artifact ID: \`16687215753\`.
- Another combined candidate was built 2026-12-18: Admin 0.5.7 + Owner Pro 0.1.2, artifact ID \`17277798108\`, run [50414331248](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50414331248); source contracts, PostgreSQL DB031–050 test, and APK builds passed.

**Database source**
- \`backend/android-db/migrations/046_owner_pro_pc_revenue_claims.sql\`
- \`backend/android-db/migrations/047_coin_meter_total_lots_fifo_projection.sql\`
- \`backend/android-db/deploy/owner-pro-046-047/README.md\`
- Termux updater: \`backend/android-db/termux/upgrade-stardesk-owner-pro-047.sh\`
- Working branch: \`feature/owner-portal-admin-fifo-20261210\`, recorded source snapshot \`7de5aae071b244555b5449601a9aea048758319d\`.

Owner feature set: PC assignment, effective-dated fee policy, per-billing-event revenue ledger, Owner claims and audit, scoped Owner/Admin RPCs, and projected session finish across all unexpired Coin lots. The documented default Owner revenue fee split is 15% Partner + 5% Admin = 20%; configurable by Admin. This is a different accounting rule from the Partner 10% referral commission and must not be double-counted.

**Live status:** the Owner DB046–047 deployment README explicitly states PREPARED AND CI-TESTED; NOT APPLIED TO THE LIVE DATABASE. Do not claim Owner earnings or payout is live until the actual DB/API migration and authenticated device smoke test are evidenced.

## 8. Windows Agent Desktop

**Latest candidate**
- Version: Agent Desktop / StarDesk Agent Installer \`0.3.12\`.
- Source branch: \`fix/agent-desktop-0311-stop-session-cleanup-20261219\`.
- Branch head used for latest documentation refresh: \`f7064eea2f7f57db52f5fb179ef4f8d557edaf0e\`.
- Principal implementation parent/build commit: \`1df49bdd079572b3cf17325d53b5c5f054f5a2bf\`.
- Source path: \`win-agent/\` (Service, Tray, Shared) and the DB updater/migration paths below.
- Installer: \`Ani-Games-Ready-StarDesk-Agent-Setup-0.3.12-win-x64.exe\`.
- Artifact ID: \`17301295429\`, workflow run [50465700763](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50465700763).
- Extracted installer size: 75,519,148 bytes.
- Installer binary SHA-256 independently computed from the downloaded artifact: \`e7a89b761fbbb7a2e4cd53b3e453272e3a5858a7433a5c3313cacfbd9b1d6606\`.
- GitHub artifact ZIP digest: \`af930fc75d5d118eacbba7635bbd6ef9ce1f76161fcceff5f719dee6e09588d4\`.
- The run 50465700763 contained the Windows x64 build job only. Earlier Agent/DB057 gate evidence is run [50464800318](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50464800318) and PostgreSQL/Termux evidence [50435139869](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50435139869).
- PR [#46](https://github.com/anigamesready/Billing_stardesk_custom/pull/46) is DRAFT, not merged and not production-approved.

**Important artifact mismatch:** the release note file on the candidate lineage describes a different 0.3.12 artifact (artifact ID \`17300805628\`, installer size 75,514,534, documented SHA beginning \`EF4F91...\`). The downloaded binary in artifact \`17301295429\` is 75,519,148 bytes and hashes to \`e7a89...\`. Do not copy the older note's SHA onto the newer artifact. Record artifact ID + binary SHA together.

**Behavior in 0.3.12 source:** unified termination gate for StarDesk exit, Coin exhaustion, manual STOP/SHUTDOWN; concurrent/repeated triggers converge idempotently; re-read authoritative session context before disconnect; stale STOP cannot disconnect a new renter; ENDED confirmation only after DB-clean/host idle conditions; Coin settlement remains DB-owned.

**Live boundary:** PR body says DB057 has not been applied to the live Termux DB and physical PC acceptance is still required. Therefore 0.3.12 is a build candidate, not a replacement for installed Agent 0.3.6 until its exact installed artifact and full physical acceptance are verified.

Release note link on the Agent candidate branch: [RELEASE-AGENT-0.3.12-2026-12-19.md](https://github.com/anigamesready/Billing_stardesk_custom/blob/fix/agent-desktop-0311-stop-session-cleanup-20261219/docs/OPERATIONS/RELEASE-AGENT-0.3.12-2026-12-19.md). Its recorded installer checksum belongs to artifact 17300805628, not the downloaded artifact 17301295429.

Source paths:
- Windows: \`win-agent/Agent.Service/\`, \`win-agent/Agent.Tray/\`, \`win-agent/Agent.Shared/\`
- DB057: \`backend/android-db/migrations/057_agent_stop_session_reconciliation.sql\`
- DB057 updater: \`backend/android-db/termux/upgrade-stardesk-agent-stop-reconciliation-057.sh\`
- Release record location expected on candidate branch: \`docs/OPERATIONS/RELEASE-AGENT-0.3.12-2026-12-19.md\` (verify exact branch/ref; do not reuse hash values across artifacts).

## 9. Integrated 2026-12-13 bundle — historical comparison point

CI run [49139221075](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49139221075), source branch \`release/remote-wol-owner-partner-cap-20261213\`, source commit \`32c10e5adc33a8f7afcd9815e24b84935cc61926\`. All five workflow jobs (Android, Windows, source, validate, package) passed.

Artifact \`star-droid-apks\`, ID \`16687215753\`, contained:
| APK | Size | SHA-256 |
|---|---:|---|
| Admin-Android-DB-v0.apk | 94,826 | \`2f93afabd4f73d6faaa7e5c126f892f49077ce0384bf8f41687947a08efefd9b\` |
| Owner-Pro.apk | 38,759 | \`f3e8400b7322878b604fcb00802a5323cfc7627944a0b10f396481c8360712b7\` |
| Partner.apk | 37,194 | \`0b3d117645b11b6e4c576d4c757ea9bbdad1ffeabc6115eefc553175c389a061\` |
| Remote-Play.apk | 2,704,588 | \`0638906e013b4952186e85982b9e1df428b36d1ddd85a8906eb3e8f1506d1e9e\` |
| WoL-Multi-Relay.apk | 35,060 | \`b5276ef782cf582b1f5fd90128eb548e87dcd2734983d053ec3bfc22a99bd5a0\` |

These are preview/debug artifacts, not production-key APKs. They are a dated integration snapshot, not proof that these exact binaries are installed now.


## 10. Uploaded StarDesk vendor reference binaries — not repo release artifacts

The conversation includes two separately uploaded vendor files:
- `StarDesk-1.6.0-13j6BjxC.exe`
- `StarDesk_1.6.1.apk`

They are user-provided reference binaries, not build outputs from this GitHub repository. This checkpoint has not independently verified their internal version/resource metadata, signatures, hashes, or end-to-end compatibility. Do not use their filenames as proof of installed version, and do not treat them as editable source for Agent/Admin/Remote application changes. If a future task depends on the exact vendor binary, inspect that exact file and record its own SHA-256 and package/version evidence separately.

## 11. Release and patch logging — mandatory from now on

For **every** patch, build, migration, API change, UI fix, release, rollback, or live deployment, update the index in the same branch/PR. Do not rely on chat history or commit messages.

Every record must include:
1. Date/time in Asia/Jakarta and subsystem.
2. Reason/incident and user-facing goal.
3. Baseline version + exact branch + full 40-character source SHA.
4. Candidate version + exact branch + full source SHA.
5. Changed files and clickable repository paths.
6. API/RPC contracts and DB migration numbers/files/blob hashes; state explicitly if no DB/API change.
7. Workflow/run link, exact jobs and results; distinguish source tests, compiler/build, disposable PostgreSQL, physical test, and live DB.
8. Artifact ID, file name, byte size, package/version metadata, binary SHA-256, and GitHub artifact ZIP digest in separate fields.
9. Device/PC identity in non-sensitive form, OS/Android version, install date, and actual scenarios tested.
10. Deployment state: SOURCE_ONLY / CI_PASS / SAFE_TEST / USER_INSTALLED / LIVE_VERIFIED / RELEASE_APPROVED / SUPERSEDED / BLOCKED / ROLLED_BACK.
11. Known gaps, risk/impact, verified rollback version/source/artifact, and next action.
12. Link this record from both \`docs/ANI_GAMES_REPO_INDEX.md\` and \`docs/OPERATIONS/INDEX.md\`.

**Never invent or truncate SHA values. Never call an artifact ZIP digest the APK/EXE hash. If evidence is missing, write UNVERIFIED.**

## 12. Next actions in priority order

1. **DB:** obtain a fresh read-only Termux audit of database name, health, schema_version, source_ref, roles, active/requested sessions, pending STOP, and DB057 function definitions. Compare to the exact DB057 updater baseline.
2. **DB058:** select one canonical implementation. Resolve why archive variant postflight fails, rerun the full PostgreSQL fixture, then verify API RPC and updater contracts. Keep the alternate variant separate.
3. **Agent:** preserve Agent 0.3.6 rollback reference; test 0.3.12 only on a dedicated/test PC for remote exit, actual process exit, Coin exhaustion, repeated/concurrent STOP, shutdown/cancel, fullscreen game, next renter, and identity preservation.
4. **Admin:** repair DB058 regression and test login, every menu, list/update/archive rental, retained finance history, STOP guard, and exports on a test Android device.
5. **Remote:** install 1.0.3 on a test phone and validate login, one-PC-per-user, PC lock while active, countdown/reconnect, WoL, relay ACK, heartbeat, StarDesk readiness and power-on.
6. **Partner:** test login, referral/client attachment, first-five approved top-ups lifetime ranking, 10% eligible commission, top-up six excluded from referral only, claim and Admin approval.
7. **Owner:** apply DB046/047 only after live preflight + verified backup; test PC assignment, fee snapshot, ledger, FIFO projection, claim lifecycle, and separation from ordinary Partner referral commission.
8. **Release:** produce one integrated release only after the chosen branches are reconciled, all CI gates pass, physical device tests pass, and the user explicitly approves production.

## 13. Quick repository links

- Repository root: https://github.com/anigamesready/Billing_stardesk_custom
- Documentation branch: https://github.com/anigamesready/Billing_stardesk_custom/tree/docs/project-index-checkpoint-20261220
- Central repo index: https://github.com/anigamesready/Billing_stardesk_custom/blob/docs/project-index-checkpoint-20261220/docs/ANI_GAMES_REPO_INDEX.md
- Operations index: https://github.com/anigamesready/Billing_stardesk_custom/blob/docs/project-index-checkpoint-20261220/docs/OPERATIONS/INDEX.md
- This checkpoint: https://github.com/anigamesready/Billing_stardesk_custom/blob/docs/project-index-checkpoint-20261220/docs/OPERATIONS/PROJECT-CHECKPOINT-2026-12-20.md
- Change Record SOP: https://github.com/anigamesready/Billing_stardesk_custom/blob/docs/project-index-checkpoint-20261220/docs/OPERATIONS/CHANGE-RECORD-SOP.md
- Repository skill: https://github.com/anigamesready/Billing_stardesk_custom/blob/docs/project-index-checkpoint-20261220/.agents/skills/stardesk-custom/SKILL.md
- Maintenance skill: https://github.com/anigamesready/Billing_stardesk_custom/blob/docs/project-index-checkpoint-20261220/skills/ani-games-stardesk-maintenance/SKILL.md
- Incident log: https://github.com/anigamesready/Billing_stardesk_custom/blob/docs/project-index-checkpoint-20261220/skills/ani-games-stardesk-maintenance/INCIDENTS.md
