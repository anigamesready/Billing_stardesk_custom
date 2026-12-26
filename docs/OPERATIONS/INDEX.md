# OPERATIONS INDEX — baca file ini terlebih dahulu

Tanggal update: 26 Desember 2026 (Asia/Jakarta)  
Repo: https://github.com/anigamesready/Billing_stardesk_custom  
Tujuan: menjadi satu pintu pencarian untuk versi final yang terpasang, versi database/aplikasi, SHA, build, catatan perubahan, risiko dan rollback. Baca index ini sebelum menyisir source.

## Latest project checkpoint — 2026-12-20

Full cross-subsystem record: [PROJECT-CHECKPOINT-2026-12-20.md](PROJECT-CHECKPOINT-2026-12-20.md).

| Subsystem | Current candidate | Evidence | Deployment status |
|---|---|---|---|
| DB/API | DB057; DB058 archive or soft-delete alternatives | DB057 PostgreSQL CI PASS; latest archive DB058 postflight FAIL | Live schema/migration state UNVERIFIED; DB058 blocked |
| Admin | 0.5.8 Rental Archive SAFE-TEST | APK build PASS; latest DB regression FAIL | Not production-approved |
| Remote | 1.0.4 Renter Policy / Coin Expiry SAFE-TEST | DB060 PostgreSQL + 34/34 contracts + APK build/identity/signature PASS; run 51889870538 | Physical install/WoL and live DB060 application UNVERIFIED |
| Partner | 0.2.7 preview | Integrated APK bundle 13-Dec; binary SHA verified | Current installation/payout UNVERIFIED |
| Owner | 0.1.3 preview; combined Admin 0.5.7 + Owner 0.1.2 candidate | CI/integrated artifact evidence | DB046/047 not applied live per deployment README |
| Windows Agent | 0.3.12 candidate | Windows build artifact; previous source/DB057 CI gates | Not production-approved; preserve installed 0.3.6 rollback baseline |
| Remote Web | 0.2.0 SAFE-TEST / CI_PASS | Post-merge run 51869077213; 15/15 tests and syntax gates PASS | Fix merged to source branch; Netlify deploy, physical iPhone login, and live DB/API state remain unverified |

### Source and deployment discipline
- Do not assume `main` is the latest working source. Use the exact candidate branch and full SHA listed in the checkpoint.
- The documentation branch is `docs/project-index-checkpoint-20261220`; documentation changes are separate from code branches and are not a production merge.
- Live DB state must be established from fresh read-only Termux output. Source migration files and CI smoke tests do not prove live application.
- DB058 has two distinct implementations and function signatures. Do not mix or apply either until one canonical path passes full PostgreSQL regression and live preflight.
- User-accepted Agent 0.3.6 remains the rollback reference. Agent 0.3.12 must pass physical STOP, shutdown/cancel, fullscreen, new-renter and identity-preservation tests before replacement.
- Every change must update the checkpoint, repository index, operations index, and component incident/release record in the same branch/PR.

## Remote Play Web 0.1.0 — 2026-12-22

- Release record: [RELEASE-REMOTE-PLAY-WEB-0.1.0-2026-12-22.md](RELEASE-REMOTE-PLAY-WEB-0.1.0-2026-12-22.md).
- Branch: `feature/remote-play-web-netlify-20261222`; source snapshot `d374aef6fbc50e21f106a81da466034b3bc889e0`.
- Base is the exact Remote Android 1.0.3 source candidate at `814524605255e781f6e7cfdb8789a3fb3e1886c0`; do not use stale `main` as the source base for this web port.
- CI: run [51070770140](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51071980711) succeeded; Function syntax check and 12/12 contract tests passed.
- Netlify config: Node 24, static publish folder `web-remote`, Function folder `netlify/functions`, no build command and no environment secrets required.
- Deployment: NOT DEPLOYED. Connect the repository to Netlify and select this feature branch to create a preview. Do not promote to production before the iOS/Android/desktop and live-session acceptance matrix is completed.
- Browser auth tokens are memory-only. Server remains the authority for Coin, expiry, reservation and Connected billing. Proxy permits 13 renter Remote RPCs only.
- No database migration, API/Worker/Relay change, Android APK replacement or Windows Agent change was part of the web patch.
- The browser client opens the official StarDesk invite but is not a streaming player. Official help documents signed-in clients on Windows/macOS/Android/iOS, not a browser streaming client; universal-link handoff still needs device acceptance. https://www.stardesk.net/help/step-2.html
- **P0 commercial-use gate:** the StarDesk Terms of Use updated 2026-11-27 restrict paid remote-access services and commercial/rented account use (clauses 10.1–11.1). Obtain written GearUP/StarDesk permission or an appropriate commercial license before production deployment: https://www.stardesk.net/license/user-agreement.

## Remote Play Web 0.2.0 — 2026-12-24

- Release record: [RELEASE-REMOTE-PLAY-WEB-0.2.0-2026-12-24.md](RELEASE-REMOTE-PLAY-WEB-0.2.0-2026-12-24.md).
- Dated checkpoint: [PROJECT-CHECKPOINT-REMOTE-WEB-2026-12-24.md](PROJECT-CHECKPOINT-REMOTE-WEB-2026-12-24.md).
- Branch: `feature/remote-play-web-member-referral-20261224`; base is prior Web 0.1.0 source `7f98b6234bf4831231a0197412939084dc6fd3f8`.
- Member registration records existing fields into `androiddb_v0.partner_registration_requests`; referral code resolves the active Partner server-side. Requests remain pending Admin approval.
- New RPC: `androiddb_v0_partner_public_register_client`; Netlify public allowlist includes only this added registration RPC. Local API applies a fixed-window limit of 8 requests/minute per referral code plus a global cap of 40 requests/minute (in-memory per process; no original browser-IP claim behind Gateway/Relay).
- DB migration 059 is function-only; no tables, columns, indexes, triggers, or Coin ledger/wallet objects change.
- Apply via Termux updater `upgrade-stardesk-partner-public-registration-059.sh`: audit first, then `--apply` after checking DB marker/backup and approving the exact terminal phrase. Only service `stardesk-custom-v0-api` on port 8789 restarts.
- CI: [51456609418](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51456609418) PASS; Netlify Function, API, Termux updater syntax and 14/14 contract tests passed.\n- Deployment: Netlify NOT DEPLOYED; DB/API migration 059 NOT APPLIED; real member signup/Admin approval NOT VERIFIED.
- Existing Partner commission remains 10% Rupiah for the first five approved QRIS top-ups. A separate 10% Coin bonus to the member is not implemented.
- Existing StarDesk paid-commercial-use licensing P0 remains unresolved.

## Remote Play Web iOS/Safari login error fix — 2026-12-26

- Change record: [FIX-REMOTE-PLAY-WEB-IOS-APIERROR-2026-12-26.md](FIX-REMOTE-PLAY-WEB-IOS-APIERROR-2026-12-26.md).
- Baseline: Web 0.2.0 source at `feature/remote-play-web-member-referral-20261224`, SHA `01a4ec4ff0c93c0927853ff4eb04e93a42ef8147`.
- Fix branch: `fix/remote-web-ios-apierror-20261226`; PR #53 merged into `feature/remote-play-web-member-referral-20261224`.
- Merged source full SHA: `d4d001faa0bd2b6050a358a8bf38d806ac715299` (main remains unchanged).
- Root cause: `web-remote/index.html` called `apiError()` for HTTP/network/timeout failures without defining it. Safari exposed the missing function as `Can't find variable: apiError`, masking the actual gateway/API error.
- Source fix: add a normalized Error factory with `code`, `status`, and `retryAfterSeconds`; preserve the existing same-origin Netlify proxy, login/token refresh, referral and rental flows.
- Regression coverage: contract test checks helper ordering, Error shape, rate-limit metadata, and network-failure metadata. CI [post-merge run 51869077213](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51869077213) PASS on merged SHA `d4d001faa0bd2b6050a358a8bf38d806ac715299`: 15/15 tests; Netlify Function, API and Termux syntax gates PASS.
- DB/API/Termux/Worker/APK/Partner/Agent impact: none; no migration, live DB operation, Coin/session change, or APK rebuild.
- Netlify deployment and physical iPhone Safari login: not verified by this patch session. Do not label production LIVE_VERIFIED until the deployed site is exercised on iOS.
- Rollback: restore the prior `web-remote/index.html` and contract-test blobs from baseline SHA above, or redeploy the previous Netlify deployment.

## Remote Play Android 1.0.4 — Renter Policy + Coin Lot Expiry — 2026-12-26

- Release record: [RELEASE-REMOTE-PLAY-1.0.4-RENTER-POLICY-EXPIRY-2026-12-26.md](RELEASE-REMOTE-PLAY-1.0.4-RENTER-POLICY-EXPIRY-2026-12-26.md).
- Checkpoint: [PROJECT-CHECKPOINT-REMOTE-PLAY-2026-12-26.md](PROJECT-CHECKPOINT-REMOTE-PLAY-2026-12-26.md).
- Status: **SAFE-TEST / CI_PASS**. Not deployed, not production-approved, and no physical Android/Windows/iOS test yet.
- Branch: `feature/remote-play-expiry-renter-policy-20261226`.
- Base: `feature/remote-play-web-member-referral-20261224`, full SHA `8cf698447175443f67e3b7e7f802543b67fe0d38`.
- Android/DB code and validated APK build SHA: `d12c7f68bf39d2870b57c49a9484f083a97a0eb0`. Later release/index/checkpoint commits are documentation-only and do not change the APK.
- Android: versionCode 41, versionName `1.0.4-remote-renter-policy-expiry-SAFE-TEST`, package `com.anigamesready.stardeskclient.coinrp10.optimization`.
- Artifact: [GitHub Actions run 51889870538 — success](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51889870538); artifact ID `17889720508`, name `Ani-Games-Ready-Remote-1.0.4-Renter-Policy-SAFE-TEST`, ZIP digest `48f50be55525a8259551dca4d5a54722ade950ded101e01ce5321f71c126d8f6`, APK SHA-256 `194779f86cf33140540e62933c27478fcd5f454a05fd7b83e9d76a91699cb105`.
- CI: disposable PostgreSQL baseline DB053 + DB060 migration/behavior smoke PASS; Android/Web/PowerOn contract suite **34/34 PASS**; JS/native API mapping, Gradle build, AAPT version/label/package, apksigner signature and APK ZIP integrity PASS.
- DB060: `backend/android-db/migrations/060_remote_renter_policy_and_coin_expiry.sql`; new policy acknowledgement RPCs mapped in local API and authenticated Netlify proxy. DB060 is **NOT applied to the live Termux DB**; no live backup, DB migration, API restart or schema marker change has happened.
- Expiry uses the projected unexpired wallet balance (current valid Coin + new top-up) to determine the **new lot's** expiry: <=1,000 = 3d; 1,001–2,000 = 5d; 2,001–3,000 = 7d; 3,001–4,000 = 15d; 4,001–5,000 = 19d; 5,001–6,000 = 23d; 6,001–7,000 = 27d; >7,000 = 30d cap. Existing lots and balances are not rewritten.
- First-login renter policy popup is mirrored in Android and Web. DB060 refuses PLAY and POWER ON until the account acknowledges the current policy version. The existing Power On minimum of 1,000 valid Coin and zero-debit behavior remains.
- Audit caveats: pop-up wording cannot detect another remote-control app or automatically prove a violation; ban is not automated. The accepted Agent 0.3.6 source is identical to the inspected candidate blob and minimizes StarDesk once after DB authorization; it does not fight a manual restore during the same session. Existing DB-driven STOP processing remains durable and requires verified disconnect before confirmation. The exact renter-facing Counter Coin > STOP control placement is not visible in AgentTrayForm and needs real-PC confirmation. Keep installed Windows Agent 0.3.6 untouched.
- **P0 licensing gate remains:** obtain written StarDesk/GearUP commercial/rental-use approval before selling paid rental access. Live deployment and physical customer use remain blocked pending licensing, DB deploy audit/backup, and end-to-end device/PC tests.

## 1. Current approved operational checkpoint

<badge>USER_INSTALLED</badge>

| Item | Current approved value |
|---|---|
| Product | Ani Games Ready — StarDesk Custom |
| Installed app | Windows StarDesk Agent Desktop 0.3.6 |
| Source branch | feature/agent-session-minimize-058-20261216 |
| Full source SHA | 47e4f2268daa7c7d7afcc799731e2ba1bb54d888 |
| Date | 2026-12-16 |
| User status | User says installed and working well |
| CI | Workflow 49681424258, success; 56 passed, 0 failed |
| PR #35 | Draft / open / not merged |
| Parent Agent baseline | 0.3.5 at 2b88c1d09fc83da2df1535d2e8f91f29b2a55d82 |

**Do not use main as the current build base by default.** At this audit, main was a small 15-entry historical snapshot; the complete source for installed Agent 0.3.6, Android apps, API and migrations through 056 was on the feature branch above. Always compare branch + exact SHA before changing anything.

## 2. Read order for every future task

1. Read .agents/skills/stardesk-custom/SKILL.md on main.
2. Read .agents/skills/stardesk-custom/LOCAL_OVERRIDES.md from the latest approved baseline.
3. Read this file: docs/OPERATIONS/INDEX.md.
4. Read the linked release record and relevant issue/architecture note.
5. Only then inspect the specific source paths named in the note. Do not search the whole repo unless something is missing.
6. Start a new working branch from the latest approved full SHA. Keep the installed version as rollback.
7. After work, add a dated change record and update this index.

Detailed procedure: [CHANGE-RECORD-SOP.md](CHANGE-RECORD-SOP.md).

## 3. Core notes

| Note | Why read it |
|---|---|
| [System catalog 2026-12-16](SYSTEM-CATALOG-2026-12-16.md) | DB architecture, roles, tables/domain, Termux services, API/Relay, Android apps, Agent, migrations and source links |
| [Session recovery and anti-fraud analysis](SESSION-RECOVERY-ANTI-FRAUD-ANALYSIS-2026-12-16.md) | Stuck accounts, network drops, Agent/Tray loss, PC restart/off, Coin billing risk, anti-cheat tradeoffs and next design |
| [Agent 0.3.6 release checkpoint](RELEASE-AGENT-0.3.6-2026-12-16.md) | Installed version provenance, source SHA, CI, artifact IDs, hashes, limitations and rollback |
| [Change record SOP](CHANGE-RECORD-SOP.md) | Mandatory fields for every app/DB update, hash/test/deploy evidence and base selection |
| [Remote Play Web 0.1.0 release record](RELEASE-REMOTE-PLAY-WEB-0.1.0-2026-12-22.md) | Initial web portal, 13-RPC allowlist, deployment state and limitations |
| [Remote Play Web 0.2.0 release record](RELEASE-REMOTE-PLAY-WEB-0.2.0-2026-12-24.md) | Member signup, Partner referral RPC, function-only DB migration, Termux updater, tests and deployment status |
| [Remote Web 0.2.0 checkpoint](PROJECT-CHECKPOINT-REMOTE-WEB-2026-12-24.md) | Dated source/API/DB/CI status, rollback and unresolved business rules |

Historical notes remain in the repo. If a historical note disagrees with current DB055 behavior or this index, this index and latest dated release record take precedence; history should not be erased.

## 4. Current app and database map

| Component | Source path | Source metadata / runtime target |
|---|---|---|
| Windows Agent Service + Tray + Shared | win-agent/ | Installed 0.3.6; full SHA above |
| Admin Android DB | admin-androiddb-v0/ | app/build.gradle source: versionCode 30, versionName 0.5.7-remote-wol-owner-preview, applicationId com.anigames.billingadmin.coinrp10.fix052 |
| Remote Android | android-client/ | Latest candidate: versionCode 40, versionName 1.0.3-remote-wol-multipc-058-preview, package com.anigamesready.stardeskclient.coinrp10.optimization; SAFE-TEST, not physical-verified |\n| Remote Play Web | web-remote/ + netlify/functions/ | Web 0.2.0 SAFE-TEST, branch `feature/remote-play-web-member-referral-20261224`; Netlify publish `web-remote`, Functions `netlify/functions`; live DB/API migration 059 not applied; not deployed |
| StarDesk DB migrations | backend/android-db/migrations/ | Source contains migrations 000, 002–037 except 038, 039–056; historical duplicate migration label 045A/045B |
| Local API | backend/android-db/server/ | Intended loopback 127.0.0.1:8789; service stardesk-custom-v0-api |
| Relay | backend/android-db/relay-agent/ | service ani-games-stardesk-relay-agent; hub redmi-stardesk-custom |
| Termux tools | backend/android-db/termux/ | Install/upgrade/audit/control scripts; use exact pinned SHA |
| DB schema | androiddb_v0, private, api | Target database stardesk_custom_v0; live schema marker not verified in this audit |
| StarDesk vendor | External | Not source-controlled here; do not patch/inject vendor app |

Runtime separation:
- StarDesk Custom DB: stardesk_custom_v0; local API port 8789.
- Legacy system: port 8788 and its own DB/services. Never touch it for StarDesk operations.
- Coin native denomination source after DB036: coin_scale=1; Rp10 per Coin. Do not run old x100 conversion again.

## 5. Latest migration-source notes

Source migration list is in [System catalog](SYSTEM-CATALOG-2026-12-16.md#6-katalog-migration-yang-tersedia-pada-source-baseline).

Most relevant safety migrations:
- DB040 durable STOP, event receipts/idempotency and session termination.
- DB042 early monitor/meter continuity repair.
- DB048 bundles heartbeat + monitor + monitor_lost + server-time meter in one normal 15-second pulse.
- DB054 creates STOP when rental/client authorization is revoked.
- DB055 latest source safety behavior: UNKNOWN/monitor_lost is not disconnect; session stays connected, durable STOP is pending, tick timeout 45-second fallback is disabled; active-session guard blocks new session on unknown/STOP pending.
- DB056 WoL many-PC-to-one-relay support.

Important: source migration files do **not** prove migration is applied to live DB. Before any DB change, read private.stardesk_custom_install_meta schema_version/source_ref from the correct live database and take a verified backup. Do not use scripts targeting ani_games_ready_stage.

## 6. Current known issues / prioritized work

| Priority | Issue | Existing behavior / risk | Next action |
|---|---|---|---|
| P0 | StarDesk native X / hidden-to-tray behavior | 0.3.6 minimizes StarDesk once after DB authorization; its WinEvent watcher is observational and cannot cancel native Close | Audit actual installed StarDesk version/titlebar; prefer official vendor setting/API, otherwise test a tightly scoped close guard on one PC. Do not use broad cross-process hooks |
| P0 | Startup/end page not exact | Agent launches StarDesk and selects Remote Support parent only after positive IDLE; current check does not prove child Start Session is selected | Build a bounded UIA state machine: restore existing process/window, preserve ACTIVE/UNKNOWN, and after confirmed IDLE select/verify Remote Support > Start Session |
| P0 | Floating Coin panel | Existing pulse includes numeric Coin balance, but Tray local pipe doesn't expose it; renter User ID is not in Agent context | Agent-only local meter cache possible; rental code/User ID needs a separate read-only source approval. Protect controls from remote capture/input |
| P0 | STOP and Shutdown cleanup | Existing DB event/STOP confirmation path can safely end session after positive host disconnect evidence | Reuse existing Agent pipe + DB event/confirm path. Shutdown countdown starts only after host IDLE and DB confirmation; otherwise abort |
| P0 | Remote renter can click host overlay | Floating panel may be captured by StarDesk and remote mouse may activate controls | Prove capture exclusion and local-only input on real PC; otherwise move destructive controls to a separate local-only management surface |
| P1 | PC off/reboot / long network outage | DB055 tick source removes old 45s cap; after Agent returns it may charge elapsed server time from last billing tick | Separate billing cutoff from PC lock reconciliation. Design lease only after separate review; do not restore old timeout blindly |
| P1 | StarDesk HWND disappears but process remains | Current hidden/minimized path is passive-only; UNKNOWN is preserved, but active state may not restore window | Separate window restore from billing state; do not translate HWND absence to IDLE |
| P1 | User ID availability in Agent-only mode | Session context returns session UUID/projected_end/host state/STOP only; not rental account code | Omit/mark unavailable unless a read-only account-code source is approved |
| P2 | Display/DPI/work-area changes | No floating panel exists yet | Clamp to Screen.WorkingArea, normalize position per monitor, compact fallback, multi-DPI tests |

Corrected audit: [StarDesk window lifecycle + floating Coin panel](STARDESK-WINDOW-LIFECYCLE-FLOATING-PANEL-AUDIT-2026-12-16.md).  
Rejected direction: [Agent 0.3.7 rejection record](REJECTED-AGENT-0.3.7-2026-12-16.md).

## 7. Artifact and rollback record

Agent 0.3.6:
- Setup EXE SHA256: 041964491121fe786dc9e2915a819fec1990fdaab9098713c2734977f900cd8c
- Installer ZIP SHA256: aac2edc22de690354c1789abfa9d9bb6c0bc04c70a03e328605f94a4d08bb3d5
- Full package ZIP SHA256: 465a2cb901bf9ca225d8e0f4cc9f7b30343f0e97dce06cc627b949e82d2c45e7
- Workflow: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49681424258
- Release record: [Agent 0.3.6](RELEASE-AGENT-0.3.6-2026-12-16.md)
- Rollback source: Agent 0.3.5 / SHA 2b88c1d09fc83da2df1535d2e8f91f29b2a55d82. Preserve previous installer and DPAPI/pairing identity.

## 8. Source links

- [Installed source tree at exact SHA](https://github.com/anigamesready/Billing_stardesk_custom/tree/47e4f2268daa7c7d7afcc799731e2ba1bb54d888)
- [Installed Agent 0.3.6 source release note](https://github.com/anigamesready/Billing_stardesk_custom/blob/47e4f2268daa7c7d7afcc799731e2ba1bb54d888/docs/AGENT-0.3.6-SESSION-MINIMIZE-VERIFIED-COIN-STOP-2026-12-16.md)
- [PR #35 — Agent 0.3.6](https://github.com/anigamesready/Billing_stardesk_custom/pull/35)
- [Termux runbook](https://github.com/anigamesready/Billing_stardesk_custom/blob/47e4f2268daa7c7d7afcc799731e2ba1bb54d888/backend/android-db/termux/README.md)
- [Main project skill](https://github.com/anigamesready/Billing_stardesk_custom/blob/main/.agents/skills/stardesk-custom/SKILL.md)
- [Local skill overrides at installed SHA](https://github.com/anigamesready/Billing_stardesk_custom/blob/47e4f2268daa7c7d7afcc799731e2ba1bb54d888/.agents/skills/stardesk-custom/LOCAL_OVERRIDES.md)

## 9. Status labels

- SOURCE_ONLY: source exists; not built.
- CI_PASS: tests/build passed; not physical/live tested.
- SAFE_TEST: artifact available for controlled testing.
- USER_INSTALLED: user says installed; record only confirmed scenarios.
- LIVE_VERIFIED: supported by live DB/device/API evidence.
- RELEASE_APPROVED: user explicitly approves production.
- SUPERSEDED: old base retained for history, do not use as latest base.
- ROLLED_BACK: rollback was performed and destination is recorded.

## 10. Corrected StarDesk window/UI task (2026-12-16)

- Audit note: [StarDesk window lifecycle and floating Coin panel](STARDESK-WINDOW-LIFECYCLE-FLOATING-PANEL-AUDIT-2026-12-16.md).
- Agent 0.3.7 wrong-direction candidate: [rejection record](REJECTED-AGENT-0.3.7-2026-12-16.md). PR #36 is closed and not merged. Do not install its artifact and do not use its branch as a base.
- Correct base remains user-approved Agent 0.3.6 at SHA 47e4f2268daa7c7d7afcc799731e2ba1bb54d888.
- No Agent source build, no live DB call or change, no API route/secret change was made by this audit.
- Next implementation target is StarDesk window restoration, exact Remote Support > Start Session verification, native X-to-taskbar-minimize feasibility, and a protected local-operator Coin panel. Build only after the open decisions in the audit are settled.
