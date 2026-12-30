# OPERATIONS INDEX — baca file ini terlebih dahulu

Tanggal update: 22 Desember 2026 (Asia/Jakarta)  
Repo: https://github.com/anigamesready/Billing_stardesk_custom  
Tujuan: menjadi satu pintu pencarian untuk versi final yang terpasang, versi database/aplikasi, SHA, build, catatan perubahan, risiko dan rollback. Baca index ini sebelum menyisir source.

## Latest project checkpoint — 2026-12-20

Full cross-subsystem record: [PROJECT-CHECKPOINT-2026-12-20.md](PROJECT-CHECKPOINT-2026-12-20.md).

| Subsystem | Current candidate | Evidence | Deployment status |
|---|---|---|---|
| DB/API | DB057; DB058 archive or soft-delete alternatives | DB057 PostgreSQL CI PASS; latest archive DB058 postflight FAIL | Live schema/migration state UNVERIFIED; DB058 blocked |
| Admin | 0.5.8 Rental Archive SAFE-TEST | APK build PASS; latest DB regression FAIL | Not production-approved |
| Remote | 1.0.3 WoL Multi-PC SAFE-TEST | PostgreSQL/source/build PASS | Physical installation/WoL UNVERIFIED |
| Partner | 0.2.7 preview | Integrated APK bundle 13-Dec; binary SHA verified | Current installation/payout UNVERIFIED |
| Owner | 0.1.3 preview; combined Admin 0.5.7 + Owner 0.1.2 candidate | CI/integrated artifact evidence | DB046/047 not applied live per deployment README |
| Windows Agent | 0.3.12 candidate | Windows build artifact; previous source/DB057 CI gates | Not production-approved; preserve installed 0.3.6 rollback baseline |\n| Remote Web | 0.1.0 SAFE-TEST / cross-browser Origin fix CI_PASS | GitHub Actions 52690090076 PASS; 24/24 contract tests; Netlify Function syntax PASS | PR #63 awaits merge; Netlify publish and physical iPhone/Safari + Android/desktop verification pending |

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
- The browser client opens the official StarDesk invite but is not a streaming player. Official help documents signed-in clients on Windows/macOS/Android/iOS, not a browser streaming client; universal-link handoff still needs device acceptance. https://www.stardesk.net/help/step-2.html\n- **P0 commercial-use gate:** the StarDesk Terms of Use updated 2026-11-27 restrict paid remote-access services and commercial/rented account use (clauses 10.1–11.1). Obtain written GearUP/StarDesk permission or an appropriate commercial license before production deployment: https://www.stardesk.net/license/user-agreement.

## Remote Play Web production-branch API error fix — 2026-12-27

- Change record: [FIX-REMOTE-PLAY-WEB-PRODUCTION-APIERROR-2026-12-27.md](FIX-REMOTE-PLAY-WEB-PRODUCTION-APIERROR-2026-12-27.md).
- Netlify build log supplied by owner shows production was built from `feature/remote-play-web-netlify-20261222`, deploy ID `6b2f0df561fc45eabcf2c71`, build completed and reported live.
- The deployed branch at its recorded source SHA `7f98b6234bf4831231a0197412939084dc6fd3f8` had six calls to `apiError()` and no definition. The previous fix had been merged into a different branch, so it was not included in this production deploy.
- Added `apiError()` to the actual Netlify-configured branch before `requestBrowserRpc()`; added regression tests for helper existence/order and HTTP 429/network error metadata.
- Hotfix is source-pushed on `feature/remote-play-web-netlify-20261222`; GitHub Actions [run 52092612449](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52092612449) PASS on code/test commit `e37ebb74bd990e620c04d66e6c0fa7e686a11976`: Netlify Function syntax PASS and 13/13 contract tests PASS. A fresh Netlify production build and iPhone acceptance remain to be verified. No database/API/Termux/Worker/Relay/APK/Agent changes.
- Keep `main` untouched; this is a branch-scoped hotfix to match Netlify's configured production branch.

## Remote Play Web total audit + top-up safety fix — 2026-12-27

- Audit/change record: [REMOTE-WEB-TOTAL-AUDIT-TOPUP-2026-12-27.md](REMOTE-WEB-TOTAL-AUDIT-TOPUP-2026-12-27.md).
- Baseline: current Netlify production branch feature/remote-play-web-netlify-20261222, SHA ace3814ed138be0b9b582a8bf38d806ac715299.
- Work branch: fix/remote-web-total-audit-topup-20261227.
- Fixes: renter-scoped persistent top-up idempotency key, amount-bound retry guard, exact whole-Rupiah validation, persistent diagnostic panel, clearer WhatsApp handoff label, and escaping server-derived PC readiness state text.
- No live DB/API/Termux/Worker/Relay/APK/Agent changes. No DB migration 036 or referral migration 059 is applied by this patch.
- Web 0.1 top-up remains static QRIS plus manual Owner verification; this patch does not make payment verification automatic.
- Five new source-contract tests are added. Require CI PASS and one reviewed merge into the configured Netlify production branch; all docs are included before that merge to avoid a second publish. Physical iPhone top-up and authenticated live RPC remain UNVERIFIED.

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
| [Change record SOP](CHANGE-RECORD-SOP.md) | Mandatory fields for every app/DB update, hash/test/deploy evidence and base selection |\n| [Remote Play Web 0.1.0 release record](RELEASE-REMOTE-PLAY-WEB-0.1.0-2026-12-22.md) | Netlify web client source, 13-RPC allowlist, CI, deployment state, limitations and rollback |

Historical notes remain in the repo. If a historical note disagrees with current DB055 behavior or this index, this index and latest dated release record take precedence; history should not be erased.

## 4. Current app and database map

| Component | Source path | Source metadata / runtime target |
|---|---|---|
| Windows Agent Service + Tray + Shared | win-agent/ | Installed 0.3.6; full SHA above |
| Admin Android DB | admin-androiddb-v0/ | app/build.gradle source: versionCode 30, versionName 0.5.7-remote-wol-owner-preview, applicationId com.anigames.billingadmin.coinrp10.fix052 |
| Remote Android | android-client/ | Latest candidate: versionCode 40, versionName 1.0.3-remote-wol-multipc-058-preview, package com.anigamesready.stardeskclient.coinrp10.optimization; SAFE-TEST, not physical-verified |\n| Remote Play Web | web-remote/ + netlify/functions/ | Web 0.1.0 SAFE-TEST, branch `feature/remote-play-web-netlify-20261222`; Netlify target publish `web-remote`, Functions `netlify/functions`; not deployed |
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


## 2026-12-28 — DB058–DB062 LIVE migration and API activation; Netlify client integration candidate

- **Subsystems:** Android PostgreSQL / API 8789 / Remote Play Web / Partner referral / PC inventory.
- **Production DB:** DB058 Remote WoL, DB059 public Partner referral registration, DB060 active Agent PC inventory, DB061 FIFO projected end time, and DB062 configurable Partner commission/privacy are **LIVE / POSTFLIGHT PASS** on Redmi Termux database `stardesk_custom_v0`.
- **Backup:** `$HOME/ani-games-stardesk-custom-v0/backups/db-unified-058-062/stardesk_custom_v0.before-db-unified-058-062.20261228-063109.dump`; checksum sidecar validated and `pg_restore --list` passed.
- **API 8789:** local custom source preserved at Git blob SHA `6937ef97967dd0474a798bea307023d8942a1121`; only `stardesk-custom-v0-api` restarted. Health and three route smoke tests passed. API backup at `$HOME/ani-games-stardesk-custom-v0/backups/db-unified-058-062/server.mjs.before-db-unified-058-062.20261228-063708`.
- **STOP safety:** two pre-audited durable Agent STOP commands remain pending and unchanged; neither was deleted nor falsely confirmed. CONNECTED=0 and unexpired REQUESTED=0 at migration and API activation.
- **Client integration candidate:** preserves existing Netlify top-up retry/idempotency while adding DB059 member referral registration and DB060 inventory filtering/offline POWER ON UI. CI/deployment and live browser/device acceptance remain pending.
- **Partner commission wording:** describes Owner-configured commission for up to five eligible first QRIS top-ups. No fixed 10% Coin bonus to members is promised, and no Coin/bonus rule is changed.
- **Rollback:** revert only the client patch; keep DB migrations and API independently applied. Netlify base head: `86d8f21a07237ff6fd45ed60942f976d62b8eb24`.

## 2026-12-28 — Remote Play Web iPhone ORIGIN_NOT_ALLOWED
- Audit/change record: [REMOTE-WEB-ORIGIN-ALLOWLIST-2026-12-28.md](REMOTE-WEB-ORIGIN-ALLOWLIST-2026-12-28.md).
- Baseline: Netlify production branch `feature/remote-play-web-netlify-20261222`; working branch `fix/remote-web-origin-allowlist-20261228`.
- Root cause found in `netlify/functions/remote-api.mjs`: the proxy compared browser Origin only with `new URL(request.url).origin`, which can reject the public site origin when Netlify exposes a different internal request URL.
- Fix is a strict origin allowlist for the exact public site `https://anigames-play.netlify.app`, request URL origin, and valid Netlify URL environment origins. No wildcard; unsupported origins remain blocked.
- Added regression coverage for public-origin/internal-request-URL mismatch; existing evil-origin rejection remains. GitHub Actions run 52231292065 PASS: Netlify Function syntax PASS and 22/22 contract tests. Merge/deploy and iPhone retest pending.
- No DB/API/Termux/Worker/Relay/APK/Agent or RPC allowlist changes.
## Remote Play Web all-browser compatibility fix — 2026-12-30

- Change record: [REMOTE-WEB-CROSS-BROWSER-2026-12-30.md](REMOTE-WEB-CROSS-BROWSER-2026-12-30.md).
- Base: production branch `feature/remote-play-web-netlify-20261222`, SHA `8008f2dc307bdc9d53f7c7a9b6d4f3d0370661cf`; work branch `fix/remote-web-cross-browser-origin-20261230`.
- Removes brittle browser-Origin matching in Netlify proxy; keeps POST+JSON, OPTIONS=405, form=415, no CORS headers, fixed RPC allowlist, Bearer for private RPCs and no Origin forwarding.
- Distinguishes downstream Gateway `ORIGIN_NOT_ALLOWED` as `REMOTE_GATEWAY_ORIGIN_REJECTED`.
- Makes browser 25s timeout work with or without AbortController.
- CI [run 52690090076](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52690090076) PASS: Node 24 Netlify Function syntax PASS and 24/24 contract tests PASS.
- PR [#63](https://github.com/anigamesready/Billing_stardesk_custom/pull/63) prepared for one merge into Netlify production branch. Netlify publish and physical iPhone Safari/Android Chrome/desktop browser acceptance remain pending.

