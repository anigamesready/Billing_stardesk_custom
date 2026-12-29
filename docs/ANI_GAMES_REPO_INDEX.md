# Ani Games / StarDesk Repository Index

Last verified: 2026-12-26 (Asia/Jakarta)
Source of truth: this repository, `anigamesready/Billing_stardesk_custom`.
Documentation baseline: `docs/project-index-checkpoint-20261220` (cross-system checkpoint); latest web change record is in `feature/remote-play-web-member-referral-20261224`.

## Operating rules

- Preserve the existing working system. Add features only unless the user explicitly approves a breaking change.
- Never replace a known-good build with an unverified build or an arbitrary `main` head.
- Before every update: read this index, inspect the exact source commit/build, compare changes, run tests, and record full commit SHA, artifact SHA-256, build date, and test result.
- Do not alter database migrations, login, pairing, relay secrets, or legacy services as a side effect of an Agent-only update.
- Keep the user's current deployment constraints: VPS migration planning is separate; do not introduce Netlify or Supabase into that plan without explicit approval.
- Mark unknown versions and hashes as **UNVERIFIED**; do not infer them from a product name or a nearby build.

## Latest verified project checkpoint — 2026-12-20

**Read this first for current subsystem status:** [PROJECT-CHECKPOINT-2026-12-20.md](OPERATIONS/PROJECT-CHECKPOINT-2026-12-20.md)

- Repository remains the single StarDesk Custom source of truth: https://github.com/anigamesready/Billing_stardesk_custom
- Current code is distributed across feature/fix/release branches. The default `main` branch is not a reliable indicator of the latest installed or candidate build. Always read exact branch + full commit SHA + artifact metadata.
- DB/API: DB057 source and CI tests exist; live migration marker/application remains UNVERIFIED. Two non-interchangeable DB058 implementations exist. The latest archive branch's PostgreSQL postflight failed; do not apply DB058.
- Admin: 0.5.8 Rental Archive SAFE-TEST APK exists; APK build/source checks passed, DB regression failed. Not production-approved.
- Remote: 1.0.4 Renter Policy / Coin Expiry SAFE-TEST APK built 26-Dec; DB060 + 34/34 contracts + Android build/identity/signature PASS on run 51889870538. Physical install, live DB apply and WoL are UNVERIFIED. Agent 0.3.6 remains untouched.
- Partner: 0.2.7 preview source and 13-Dec integrated APK exist; actual current installation and live payout are UNVERIFIED.
- Owner: 0.1.3 preview and combined 0.1.2 candidate exist; DB046/047 deployment notes explicitly say not applied to live.
- Windows Agent: 0.3.12 candidate artifact exists; 0.3.6 remains the accepted rollback reference until 0.3.12 physical acceptance is proven. Do not promote a CI artifact to production.
- Full branch names, SHA-256 binary checksums, GitHub artifact ZIP digests, workflow results, file paths, DB warnings and next actions are in the checkpoint.

**Mandatory patch rule:** every subsequent patch, migration, build, release, rollback or live deployment must update this file, `docs/OPERATIONS/INDEX.md`, the dated checkpoint/release record, and the relevant skill/incident note in the same branch/PR. Never rely on chat memory alone. Keep binary SHA-256 separate from GitHub artifact ZIP digest.
## Remote Play Web candidate — 2026-12-22

**Status: SAFE-TEST / CI_PASS; not deployed and not production-approved.**

- Version label: `WEB SAFE-TEST 0.1.0`.
- Branch: `feature/remote-play-web-netlify-20261222`.
- Code/test snapshot: `d374aef6fbc50e21f106a81da466034b3bc889e0`.
- Base: Remote Android 1.0.3 Multi-PC candidate commit `814524605255e781f6e7cfdb8789a3fb3e1886c0`.
- Source: `web-remote/index.html`; Netlify proxy: `netlify/functions/remote-api.mjs`; Netlify config: `netlify.toml`.
- CI run [51071980711](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51071980711): Netlify Function syntax and 12/12 contract tests passed.
- Deployment: **NOT DEPLOYED**. Netlify account/site connection was not available during this work.
- Feature scope: User ID login, account/wallet, PC list/readiness, tariff, history, top-up order, per-PC WoL queue, PLAY reservation, 90-second server expiry, session status/cancel, StarDesk invite and browser-resume.
- Safety: 13 exact Remote RPCs only; no open proxy; auth tokens held in JS memory and not persisted; no DB/API migration, Worker, Relay, APK or Agent was changed.
- Limitation: web replaces the Ani Games Ready management panel, not the StarDesk streaming engine. Official StarDesk help lists native clients (Windows/macOS/Android/iOS) and requires the client app; no browser stream client is documented. See https://www.stardesk.net/help/step-2.html. Invite handoff still needs device testing.\n- **P0 licensing gate:** StarDesk's 2026-11-27 Terms of Use clauses 10.1–11.1 restrict paid remote-access services and commercial account use. Obtain written commercial authorization before offering this PC-rental flow to customers: https://www.stardesk.net/license/user-agreement.
- Release detail and Netlify setup: [Remote Play Web 0.1.0](OPERATIONS/RELEASE-REMOTE-PLAY-WEB-0.1.0-2026-12-22.md).

## Remote Play Web member registration — 2026-12-24

**Status: SAFE-TEST / CI_PASS; not deployed and not production-approved.**

- Version label: `WEB SAFE-TEST 0.2.0`.
- Branch: `feature/remote-play-web-member-referral-20261224`.
- Base: prior Web 0.1.0 at `7f98b6234bf4831231a0197412939084dc6fd3f8`.
- New member UI: `web-remote/index.html`; public Netlify RPC allowlist: `netlify/functions/remote-api.mjs`.
- Local API route: `backend/android-db/server/server.mjs`, RPC `androiddb_v0_partner_public_register_client`, fixed-window limit 8 requests/minute per referral code plus 40 requests/minute global cap (in-memory per API process; API does not claim original browser IP behind Gateway/Relay).
- Function-only migration: `backend/android-db/migrations/059_partner_public_referral_registration.sql`; no table, column, index, or trigger change.
- Termux updater: `backend/android-db/termux/upgrade-stardesk-partner-public-registration-059.sh`; default `--audit`; `--apply` backs up DB and API and restarts only port 8789 service.
- Existing `partner_registration_requests` receives the registration as pending with the exact referral snapshot. Admin approval still creates the rental account and member attribution.
- Existing Partner commission remains 10% Rupiah on the first five approved QRIS top-ups; an additional customer Coin bonus is not implemented pending business-rule confirmation.
- Netlify deploy, live DB migration, API restart, real registration and device acceptance are **NOT DONE / UNVERIFIED**.
- Release/checkpoint: [Remote Web 0.2.0](OPERATIONS/RELEASE-REMOTE-PLAY-WEB-0.2.0-2026-12-24.md) and [2026-12-24 checkpoint](OPERATIONS/PROJECT-CHECKPOINT-REMOTE-WEB-2026-12-24.md).
- CI run [51456609418](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51456609418): final referral/global rate-limit source, updater syntax and 14/14 contract tests PASS.\n- Commercial-use P0 for paid StarDesk access remains unresolved; obtain written authorization before customer launch.

## Remote Play Android 1.0.4 Renter Policy / Coin Expiry — 2026-12-26

**Status: SAFE-TEST / CI_PASS. Not deployed, not production-approved, and not physically verified.**

- Detailed record: [Remote Play 1.0.4 release record](OPERATIONS/RELEASE-REMOTE-PLAY-1.0.4-RENTER-POLICY-EXPIRY-2026-12-26.md).
- Operations entry: [Remote Play 1.0.4 in Operations Index](OPERATIONS/INDEX.md#remote-play-android-104--renter-policy--coin-lot-expiry--2026-12-26).
- Dated checkpoint: [Remote Play 2026-12-26 checkpoint](OPERATIONS/PROJECT-CHECKPOINT-REMOTE-PLAY-2026-12-26.md).
- Working branch: `feature/remote-play-expiry-renter-policy-20261226`; source base: `feature/remote-play-web-member-referral-20261224` at `8cf698447175443f67e3b7e7f802543b67fe0d38`.
- Android code/build SHA: `d12c7f68bf39d2870b57c49a9484f083a97a0eb0`; later commits in this feature branch are documentation-only.
- VersionCode 41; versionName `1.0.4-remote-renter-policy-expiry-SAFE-TEST`; package `com.anigamesready.stardeskclient.coinrp10.optimization`.
- CI run [51889870538](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51889870538) PASS: DB053 baseline + DB060 PostgreSQL behavioral smoke, 34/34 contract tests, source/API checks, Gradle, AAPT, apksigner and APK ZIP integrity.
- GitHub artifact ID: `17889720508`; artifact ZIP SHA-256 `48f50be55525a8259551dca4d5a54722ade950ded101e01ce5321f71c126d8f6`; APK SHA-256 `194779f86cf33140540e62933c27478fcd5f454a05fd7b83e9d76a91699cb105`.
- DB migration: `backend/android-db/migrations/060_remote_renter_policy_and_coin_expiry.sql`. Additive acknowledgement table/functions, server-side policy gate for PLAY and Power On, and expiry tier update on the top-up RPC. Local API RPC mappings + Netlify allowlist + Web popup are mirrored.
- Lot lifetime is calculated from projected unexpired wallet balance at new top-up creation: <=1,000 3 days; 1,001–2,000 5; 2,001–3,000 7; 3,001–4,000 15; 4,001–5,000 19; 5,001–6,000 23; 6,001–7,000 27; >7,000 30-day cap. Existing lots/data are not rewritten.
- Current production Termux DB/API state: **UNVERIFIED / NOT CHANGED**. DB060 not applied live; no production backup/migration/API restart/Netlify deployment.
- Physical Android 16, iOS Safari, Windows PC session, POWER ON and Counter Coin STOP tests: **NOT DONE**. Keep Windows Agent 0.3.6 as the accepted baseline.
- Risks: a popup is not technical detection/auto-ban for other remote desktop software; auto-ban should require Agent evidence + Admin review. Agent 0.3.6 source is identical to the accepted baseline blob and performs a one-shot minimize only after DB session authorization; it does not fight manual restore. Existing durable DB STOP handling requires verified disconnect before acknowledgement. The renter-facing Counter Coin > STOP control placement still needs physical confirmation because the Windows EXE upload was unreadable.
- P0 licensing: obtain written StarDesk/GearUP commercial/rental-use authorization before paid customer use.

## 1. Frozen baseline — Windows StarDesk PC Agent

**Status: FINAL BASELINE / ACCEPTED FOR FUTURE ADDITIVE UPDATES**

- Product: Ani Games Ready StarDesk Agent for Windows x64.
- Version: **0.3.6**.
- User acceptance: on 2026-12-17 the user confirmed the live rental-session test succeeded on the RTX3060Hyg PC: normal session flow and ending the session through the user-facing floating panel worked.
- Previously recorded source commit: `2b88c1d09fc83da2df1535d2e8f91f29b2a55d82`.
- Previously recorded installer: `Ani-Games-Ready-StarDesk-Agent-Setup-0.3.6-win-x64.exe`.
- Previously recorded installer SHA-256: `041964491121fe786dc9e2915a819fec1990fdaab9098713c2734977f900cd8c`.
- Previously recorded automated test result: **56/56 passed**.
- Previously recorded deliverables: Windows Service, Tray application, and installer.
- Database/API/migration changes in that Agent build: none (as previously recorded).
- Earlier stable working branch reference: `feature/agent-session-minimize-058-20261216`, commit `47e4f2268daa7c7d7afcc799731e2ba1bb54d888`. Treat this as historical branch provenance, not a replacement for the exact source commit above.
- A later Agent 0.3.7 proposal was rejected by the user. Do not use it as the baseline.

### Agent 0.3.6 acceptance checklist

- [x] Agent reports heartbeat / online in the live DB observation.
- [x] Normal rental session test succeeded (user confirmation, 2026-12-17).
- [x] Floating panel successfully ended the session (user confirmation, 2026-12-17).
- [x] User designated 0.3.6 as final baseline for future updates.
- [ ] Re-run full automated suite against the exact artifact whenever a new release is prepared.
- [ ] Record the RTX3060Hyg device UUID and artifact installed on that machine when available; the SQL output shared in chat did not explicitly map that PC label to a device row.

**Future Agent rule:** branch from the exact accepted 0.3.6 source/build, preserve its login, pairing, heartbeat, Coin session lifecycle, Stop cleanup, floating panel, service/tray behavior, and installer behavior. New features only. Next release must be separately versioned and tested; never overwrite the 0.3.6 baseline.

## 2. Application and service inventory

This catalog distinguishes known architecture from versions that still need artifact-level verification.

| Component | Role / known contract | Version/build status |
|---|---|---|
| Windows PC Agent | Connects PC to StarDesk; heartbeat, device identity, session state, Coin session lifecycle, remote commands, user floating panel; Windows Service + Tray + installer | **0.3.6 FINAL BASELINE**; details above |
| Admin Android APK | Owner/admin control surface; Android DB administration, rental Coin, top-up, wallet, PC Host, StarDesk mapping, active rental status and daily Coin revenue | Exact APK version, source commit, artifact SHA-256: **UNVERIFIED** |
| Partner / Partner Pro / Owner APK | Partner-facing account and rental/turnover flows; Partner Pro Owner features were requested | Exact APK version, source commit, artifact SHA-256: **UNVERIFIED** |
| Remote Play web client | Responsive HTML/PWA + Netlify Function; Remote Android 1.0.3 session/RPC contracts + public Partner referral registration | **0.2.0 SAFE-TEST**; branch `feature/remote-play-web-member-referral-20261224`; API migration 059 not applied/live-unverified; not deployed |
| Termux PostgreSQL database | Local Android-hosted DB, database name `stardesk_custom_v0`; preserve existing data | Live environment previously observed; exact PostgreSQL build/version: **UNVERIFIED** |
| StarDesk local API | Termux API service `stardesk-custom-v0-api`, port **8789**, health endpoint `http://127.0.0.1:8789/health`; reported `apiVersion=db-android-v1`, relay `android-db` | Runtime contract known; deployed source commit/build hash: **UNVERIFIED** |
| Legacy service/API | Legacy port **8788**; explicitly out of scope for DB053 work | Do not touch without explicit approval |
| WebSocket relay agent | Relay transport between gateway and Android DB/API; known health path `/_relay/stardesk/health`; Agent connection path previously standardized to `/agent/connect/stardesk` | Deployed Worker/relay version and commit: **UNVERIFIED** |
| Cloudflare gateway / Worker | Previously used as gateway and WebSocket relay; Worker limits caused service interruptions | Deployment/version/secrets are environment-specific; never change secrets or routing during unrelated Agent work |
| Windows PC pairing | PC identity/pairing links Agent and Admin/relay | Preserve existing pairing; latest reported pairing issue was Agent relay-code acceptance, separately tracked |
| VPS target | Planned destination: Zavinix VPS 4 vCPU / 8 GB RAM / 50 GB disk | Planned only; migration not marked complete |

## 3. Database and migration ledger

- Database: `stardesk_custom_v0`.
- Known schema areas include `androiddb_v0` and `private`.
- Known migration history includes DB045–DB053 (remote estimates, partner estimates, owner pro revenue claims, FIFO Coin meter, agent pulse, WOL multirelay, sleep command, hibernate auto policy, client WOL power-on, and partner first-five-topups turnover).
- DB053 preflight contract previously recorded: `coin_scale=1`, `coin_price_rupiah=10`; do not run DB034/036 Coin conversion again.
- DB053 safety boundaries: do not touch Worker secrets, Relay pairing, Agent pairing, PostgreSQL service, or legacy port 8788.
- Later DB054/DB055 work was reported as not yet applied to production in the last recorded audit. Verify live migration ledger before any action; do not assume they are installed.
- Current DB migration head and exact applied migration list: **MUST VERIFY from live DB before migration or VPS backup/restore**.

## 4. Key runtime contracts and identifiers

- Main database: `stardesk_custom_v0`.
- Local API service: `stardesk-custom-v0-api`.
- Local API port: `8789`.
- Legacy port: `8788` (protected; do not modify casually).
- Android Termux service context: PostgreSQL on loopback, API health at `127.0.0.1:8789/health`.
- Known DB RPC families: `androiddb_v0_admin_dashboard`, `androiddb_v0_agent_heartbeat`, `androiddb_v0_agent_session_context`, `androiddb_v0_agent_session_tick` (verify exact deployed signatures before use).
- Known tables: `androiddb_v0.agent_devices`, `androiddb_v0.agent_stop_commands`, `androiddb_v0.remote_wol_power_requests`, `androiddb_v0.remote_wol_power_audit_events`.
- Agent live-test observation on 2026-12-17 showed three recent devices: two Agent 0.3.6 rows idle with no pending stop, and one Agent 0.3.4 row in unknown state with one pending stop. Do not clean that older row without a targeted audit and user approval.

## 5. Required build record for every application

For every future build, append a dated record containing:
1. Application/component and platform.
2. Version and release channel.
3. Repository + exact branch + full source commit SHA.
4. Build environment/toolchain versions.
5. Build command and reproducible steps.
6. Artifact filename, size, and SHA-256.
7. Automated test names and pass/total counts.
8. Manual test device and exact scenarios/results.
9. Database/API contract changes (or explicitly **none**).
10. Installation/update/rollback instructions and known limitations.
11. User acceptance date and status.

## 6. Pre-update checklist

- Read this index and the relevant component-specific skill note first.
- Confirm the currently installed artifact and its hash/version.
- Confirm exact source commit; do not build from an unpinned branch head.
- Audit all changed files and dependencies.
- For Agent-only work, prove no unintended DB/API/migration changes.
- Run automated tests, then staged live test on one designated PC.
- Verify session start, heartbeat, floating-panel stop, Coin settlement, cleanup, and idle return.
- Preserve other PCs and existing pairings.
- Update this index and component skill note with the resulting full hashes and test evidence.

## 7. Open verification items

- Map RTX3060Hyg to its exact `agent_device_id` and installed 0.3.6 artifact hash.
- Record current exact versions/SHAs for Admin APK, Partner/Owner APK, HTML Remote Play, API, relay, and gateway.
- Export a fresh live DB migration ledger and reconcile it with this note before VPS migration.
- Confirm whether the previous documentation branch has already been merged; this note is on the documentation branch named above.


## 2026-12-26 — Unified Android DB add-on DB059 + DB061 (SAFE-TEST / NOT LIVE)

| Area | Current source / candidate | Audit status |
|---|---|---|
| Branch | `feature/db-unified-partner-coin-continuity-061-20261226` | Isolated branch, not merged |
| DB baseline | `androiddb_v0_048_agent_pulse_request_batch` + `WOL_MULTI_PC_056`; native Coin scale 1; Rp10/Coin | Expected baseline; must be re-audited on Redmi before apply |
| DB059 Partner | Public referral registration function-only migration; reuses Partner 041 tables and pending-approval flow | Prepared; no production install claimed |
| DB061 Coin | Rebased DB047 FIFO/expiry-aware projected-end helper to current DB048/WOL marker | Prepared; no production install claimed |
| API 8789 | Web DB059 API source merged with the existing Admin DB058 archive RPC route | Unified source prepared; live source/restart not verified |
| Remote Web | Web 0.2.0 source and Netlify proxy from the Dec-26 iOS/API-error fix branch | Source synced; Netlify deploy and physical iPhone test pending |
| Remote Android | Remote 1.0.4 APK-only renter-policy branch is separate | No DB060 policy acknowledgement or DB policy RPC added |
| Admin | Admin AndroidDB 0.5.8 DB058 archive candidate | Existing DB058 route preserved; APK click-through remains pending |
| Partner | Partner Android 0.2.7 preview + DB059 public signup | Deployment and end-to-end approval/attribution test pending |
| Owner | DB046/047 Owner Pro | Excluded: old migration preflight is pinned to DB044/045; requires separate rebase/fee-policy review |
| Agent Desktop | Accepted installed baseline 0.3.6; newer 0.3.11/0.3.17 candidates remain separate | No Agent source or installer changed |
| Relay / WoL | DB056 multi-PC relay baseline | No relay or device config changed |

### Coin lot continuity decision

The billing source already consumes one event across multiple eligible `coin_lots` in FIFO order (`expires_at, created_at, id`) and writes ledger entries against each consumed lot. It does not need a new "lot changed" stop rule. The session ends only when aggregate eligible balance is insufficient or exactly exhausted. Do not physically combine/delete lot rows: each top-up must retain its individual expiry and audit provenance.

DB061 rebases the old DB047 *projection* correction to the current schema marker: projected end time advances across the entire FIFO queue instead of stopping at the first lot boundary, while respecting each lot's expiry. Its disposable PostgreSQL smoke explicitly asserts: oldest 500 + next 2,000 Coin; one 700-Coin/hour billing event debits 500 + 200; wallet leaves 1,800; the same session stays `connected`; Agent pointer remains unchanged; no pending STOP is created; two lot-linked ledger rows and one billing event are written; replaying the same event does not charge twice.

### Source and test pins

- DB059 migration blob: `688823caab8e81498ea3dfc3f25753a4bc665459`.
- DB061 migration blob: `183a486ebc4d4dc3d6dff3a7cca31fd8dea19ef3`.
- Merged API server blob: `50f6ad7de1760e2522e181d02a18de9141ba73bf`.
- Remote Web HTML blob: `7705e85e8eff848b9cf6b9eeabf4bb8049d24b6c`.
- Netlify Remote API blob: `887c75afbe7fc76654679634999fbc5245b7c33c`.
- Unified Termux updater: `backend/android-db/termux/upgrade-stardesk-db-unified-059-061.sh`; three modes: `--audit`, `--apply`, `--activate-api`. Its verified Git blob SHA-1 is `3b0fdda33d1e640153957195908f30ce6a6c625f`; it pins source commit `0fa96e4f1ffa730de1141687483a5248f7e30088`.
- Regression: `tests/db-unified-059-061-integration.sql`, `tests/coin-lot-continuity-061-postgres-smoke.sql`, and `tests/db-unified-059-061-contract.test.mjs`.
- CI workflow: `.github/workflows/db-unified-059-061.yml`; early attempts exposed stale static assertions, which were corrected. Final [run #8 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51909111620) completed the PostgreSQL 16 DB053 + DB054/055/056/057/058/059/061 sequence and FIFO continuity smoke. The result is CI_PASS only; live DB status remains NOT LIVE.

### Deployment state / gates

No Redmi/Termux audit, production database backup, DB059/DB061 apply, API restart, Netlify deploy, Remote/Admin/Partner APK install, or physical rental acceptance was performed for this candidate. The recorded Dec-21 DB058 activation is historical evidence only, not a Dec-26 live check. The updater fails closed unless the live schema/source marker, role boundaries, native Coin values, DB058/DB054 guards and FIFO debit contract match. It requires zero CONNECTED sessions, zero unexpired REQUESTED sessions and zero pending STOPs for apply/activation. It backs up PostgreSQL before the single transaction and separately backs up API source before restarting only `stardesk-custom-v0-api`.

### Rollback / follow-up

DB059 and DB061 are function-only; the SQL updater wraps them in one transaction, so a failed migration rolls back both changes. It retains a verified custom-format `pg_dump`. API activation has a separate source backup and restores the old API file if health verification fails. It never restarts PostgreSQL, Agent, Relay or legacy port 8788. Next: wait for full CI, run Termux `--audit`, inspect exact live counts/marker and only then schedule `--apply` + separate `--activate-api` during a zero-session/zero-pending-STOP window.


### CI validation closure — DB059 + DB061 (2026-12-26)

- **GitHub Actions:** [run #8 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51909111620), tested commit `c2ba46c3fdaea56fa46766cb9385a0cea04d7dd7`.
- Source contracts, Node syntax, Web inline JavaScript syntax, Termux updater `bash -n`, disposable PostgreSQL 16 baseline and DB053 + DB054/055/056/057/058/059/061 integration all passed.
- FIFO continuity smoke passed: one billing event crossed two lots; same rental remained CONNECTED; no STOP was created; each consumed lot retained its own ledger row; projected ETA respected expiry; duplicate event replay was idempotent.
- **Scope limitation:** this is CI / disposable PostgreSQL evidence only. No live Termux audit, verified production backup, DB apply, API restart, Netlify deploy or physical device/rental acceptance has yet been completed. Candidate stays SAFE-TEST / NOT LIVE.


### Review handoff — Draft PR #54 (2026-12-26)

- [Draft PR #54 — Unify DB059 Partner referral + DB061 FIFO Coin continuity](https://github.com/anigamesready/Billing_stardesk_custom/pull/54).
- Base: `feature/admin-rental-archive-058-20261220`; head: `feature/db-unified-partner-coin-continuity-061-20261226`.
- PR is intentionally **draft / not merged**. The successful CI run #8 is recorded above. Production Termux audit/apply and physical acceptance remain outstanding.


## 2026-12-26 — Complete DB058–DB061 candidate (PR #55)

- Branch: `feature/db-unified-058-061-all-patches-20261226`; code checkpoint `103ac7bd1e9ed88bd58423347372dc5322146752`.
- Draft PR: https://github.com/anigamesready/Billing_stardesk_custom/pull/55 (base: `feature/admin-rental-archive-058-20261220`).
- DB058 Admin archive remains in the base. DB058 Remote WoL Multi-PC is a second, independent function-only migration; the required DB057 Remote WoL Queue Recovery is added separately from DB057 Agent Stop Reconciliation.
- DB059 Partner referral and merged API allowlist are retained. DB060 is the Remote Play 1.0.4 APK-only renter policy (secure local acceptance; no new DB policy RPC). DB061 fixes FIFO-aware projected end time while retaining a single continuous session across lots.
- DB060 DB-managed policy/expiry SQL is not included. The 3/5/7/15/19/23/27/30-day tier calculation is preview-only; actual lot expiry remains server-returned until a separate generic expiry contract is designed.
- Unified Termux script: `backend/android-db/termux/upgrade-stardesk-db-unified-058-061.sh`. Requires a fresh audit, idle counters, verified backup, migration postflight and separate guarded API activation.
- CI runs 51935883681 (DB) and 51935883756 (Remote APK) were queued at initial checkpoint. Production deployment and physical device acceptance remain NOT VERIFIED.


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

## 2026-12-26 — Complete DB058–DB062 Termux bundle (PR #56)

- Branch `feature/db-unified-058-062-pc-partner-20261226`; Draft PR #56; base is PR #55 DB058–061 candidate.
- Tested commit `149114b6eedf6d303f9199601a3012255d44f104`; unified Termux updater `backend/android-db/termux/upgrade-stardesk-db-unified-058-062.sh`, blob `eb90ce5683dcd890cb3e64e465963b01f51c8b58`.
- [PostgreSQL 16 integration / Termux CI run #36 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51944338608): 30 tests passed, 0 failed; source/API/UI syntax and Bash syntax passed; full disposable DB053 baseline through DB062 passed.
- DB060 excludes revoked/unpaired Agents from renter-visible PC inventory while retaining paired/offline PCs; one valid Agent is selected per existing PC ID. Existing unique per-PC Agent index/recovery path retained. Same-hostname duplicate PC IDs are audit candidates only—no automatic destructive merge. Live PLAY/identity acceptance remains OPEN.
- DB062 adds Admin-configurable Partner-specific commission rate 0–100% (two decimals), effective only for future commission snapshots. Historical ledger rows remain unchanged. Partner app receives no aggregate turnover field and is capped to first five QRIS top-ups/member; Admin reports retain full turnover.
- One Termux script supports `--audit`, `--apply`, `--activate-api`; audit read-only, apply requires idle session/STOP queue and verified pg_dump, API activation separately backs up and restarts only API 8789.
- **NOT LIVE:** no Termux audit/production backup/migration, API activation, Partner/Admin build deployment or physical PC acceptance completed. Run `--audit` only first. Keep PR #55 and installed apps as fallback.

## 2026-12-27 — Remote Play offline panel persistence fix (PR #56)

- **Subsystem:** Remote Play Android APK + Remote Web UI.
- **Baseline:** PR #56 branch `feature/db-unified-058-062-pc-partner-20261226`, source head before fix `c803341b0d756f965d014ca68823160b14d91356`; fix commit `85e71cf0454d0d387bd28bb59258e89b03168586`; Remote Play 1.0.5 / versionCode 42 retained.
- **Root cause:** `renderPCs()` replaces `#pcList` using `innerHTML`; the one-second public-estimate clock also calls `renderPCs()`. Recreating the native `<details>` node discarded its `open` state immediately after the user expanded the OFFLINE group.
- **Fix:** Android `android-client/app/src/main/assets/index.html` and browser `web-remote/index.html` capture the current disclosure's `.open` state before rerender and reapply the boolean `open` attribute. User open/close choice, PC cards, POWER ON/WA actions and periodic refresh remain intact.
- **Tests:** Added a regression contract for Android and Web capture/reapply ordering and inline JavaScript parsing. Existing login, RPC, DB058–DB062, FIFO, inventory, WoL and expiry logic unchanged.
- **DB/API:** No migration, route, server, Termux updater, live DB, Relay or Netlify configuration changed.
- **CI:** PASS — APK runs `52036948831` (push) and `52036952648` (PR) both SUCCESS. Regression contract, Android/Web inline JavaScript parsing, Gradle APK build, package/version identity, APK Signature Scheme v2, ZIP integrity and artifact upload all passed. Repeated DB058–DB062 PostgreSQL 16 integration runs `52036948766` and `52036952750` also SUCCESS on this commit; they ran only in disposable CI containers.
- **Deployment:** SAFE-TEST / PR #56 draft; no merge, Redmi apply, APK install, physical panel interaction test or Web deployment. Do not replace the currently installed build until a separate device test confirms expand/collapse persists through the one-second refresh.
- **Artifact/checksum:** Artifact ID `17946812578`, run `52036948831`, retained until 2027-01-10. Downloaded APK `StarDesk-Remote-1.0.5-Offline-Panel-Fix-SAFE-TEST.apk` (2,711,072 bytes). Package `com.anigamesready.stardeskclient.coinrp10.optimization`; versionCode `42`; versionName `1.0.5-pc-inventory-cleanup-SAFE-TEST`; CI signature v2 verification PASS. APK SHA-256 `e1962465d6ee17dde51ce9db0b55247ba6ef7e10e48d3fbf662ae7da64d48696`; artifact ZIP SHA-256 `8f00c7b23e4233f531b89699c724c0d52987fa144f1cb42eb30a8e32cfdc8b59`.
- **Risk/rollback:** Low UI-only scope. Revert the fix commit on the PR branch to restore previous behavior.
- **Next:** Side-by-side install the SAFE-TEST APK and test panel open, panel close, auto-refresh after at least two ticks, manual Refresh, six offline cards and POWER ON/WA actions. Then review PR #56 for merge readiness separately from the still-required Redmi `--audit`/STOP gate.


## 2026-12-29 — Remote Play 1.0.6 / Admin 0.5.9 / DB063 Coin Expiry

- **Baseline:** Remote Play v1.0.5 PC Inventory SAFE-TEST, versionCode 42; base branch feature/db-unified-058-062-pc-partner-20261226, base SHA 9faf26663e58d4907380887cb1818474f256d043; reference [CI 52033234212](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52033234212). Preserve v1.0.5 as fallback.
- **Work branch / PR:** feature/remote-play-1.0.6-expiry-notify-20261229; Draft PR [#61](https://github.com/anigamesready/Billing_stardesk_custom/pull/61), unmerged. DB test source commit d34b8c4bd5f4706ae6230153a980b001149c1d02; APK source/build commit 780a331976582d77db7b64177589f3d3725ffc17.
- **Remote APK:** versionCode 43 / 1.0.6-expiry-policy-pc-notifications-SAFE-TEST; package com.anigamesready.stardeskclient.coinrp10.optimization; CI [52516234959 SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52516234959); artifact 18143290807; APK SHA-256 afd80f9784a5b5d998c249814852a792443538df953b2de0d2ce769be6e2fee2; ZIP SHA-256 c160779e3298dfc76bfea3baba193dca4a925b510523fdff34fe528af1130017.
- **Admin APK:** versionCode 32 / 0.5.9-coin-expiry-settings-SAFE-TEST; package com.anigames.billingadmin.coinrp10.fix052.optimization; CI [52516235015 SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52516235015); artifact 18142257319; APK SHA-256 bb5c843bd284164740efd48b8e7a14609f2366bddfad2ba2c83b0fa5f2520d5a; ZIP SHA-256 952713f6476b9160bca59c72b96393e4ebb88697b52ddf6fb3f5207516a8e707.
- **DB063:** migration backend/android-db/migrations/063_coin_expiry_policy_settings.sql. Owner-editable per-top-up nominal tiers: 3/5/7/15/21/28 days, max 28. Rp10=1 Coin preserved. Existing orders, lots, wallet, ledger, sessions are untouched. Idempotent retries keep the original order expiry.
- **Owner Admin:** UI at admin-androiddb-v0/app/src/main/assets/index.html; API GET/SET Owner-only. After DB063 is installed, future tier/day edits are configuration changes, no SQL migration needed for each change.
- **Remote:** DB-backed nominal expiry preview; fail closed for new top-ups if DB policy unavailable/mismatched; first-login expiry rule; foreground/in-app PC state events for READY, waiting, CONNECTED/in-use, StarDesk validation, OFFLINE and POWER ON. No background/push notification claim.
- **Termux:** standalone backend/android-db/termux/upgrade-stardesk-db063-coin-expiry.sh (--audit, --apply, --activate-api); pinned migration blob SHA f8e15e914f0ee20b46f20c6659c73eba44c611bd matches migration. Apply requires zero CONNECTED/active REQUESTED/pending STOP and verified backup; activation restarts API 8789 only.
- **CI:** Remote APK [52516234959 PASS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52516234959); Admin APK [52516235015 PASS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52516235015); full PostgreSQL 16 DB057–DB063 integration [52516459609 PASS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52516459609). DB063 smoke verifies tier boundaries, authoritative expiry, Owner GET/SET, Remote read-back, idempotency and Coin conversion.
- **Deployment:** SAFE-TEST only. DB063 not applied to live Termux DB; API routes not activated in production; no physical install, real top-up or real rental session verified. Run live Termux --audit first, then backup and apply only with all stop/session guards clear.
- **Detailed report:** docs/OPERATIONS/REMOTE-PLAY-1.0.6-DB063-COIN-EXPIRY-PC-NOTIFICATIONS-2026-12-29.md.

## 2026-12-29 — Remote Play 1.0.7 Coin usage summary / DB064 (SAFE-TEST)

- Stacked additive candidate from Remote Play v1.0.6 parent head `1cbe1417e74009a8cb82f54f13d7cb9befd2bb56`; branch `feature/remote-play-1.0.7-coin-usage-summary-20261229`; Draft PR [#62](https://github.com/anigamesready/Billing_stardesk_custom/pull/62), base is v1.0.6 branch and unmerged.
- Remote APK identity: versionCode44 / `1.0.7-coin-usage-summary-SAFE-TEST`; package `com.anigamesready.stardeskclient.coinrp10.optimization`.
- UI source: `android-client/app/src/main/assets/index.html`; one aggregate Coin amount per completed rental session, from start `connected_at` to stop `ended_at`. No per-tick `session_debit` transaction rows; top-ups and other entries remain.
- DB064: `backend/android-db/migrations/064_remote_coin_session_usage_history.sql`; adds `usage_sessions` to the existing Remote Coin history RPC using cumulative `debited_coin_units`. Only ended/failed sessions with Agent STOP confirmed are returned. No new RPC route or table/column; no changes to billing/settlement.
- Termux updater: `backend/android-db/termux/upgrade-stardesk-db064-coin-usage-history.sh`; `--audit` read-only; `--apply` requires zero CONNECTED/active REQUESTED/pending STOP, verifies migration source/blob SHA, asks explicit confirmation, validates a custom-format backup, and applies DB064 only. Does not restart API 8789. Its shell syntax and Node updater contract are CI checked.
- Smoke: multiple meter ticks (8 + 9.75) resolve to one 17.75-Coin usage summary; a pending STOP session is excluded.
- Android build [52523021298 PASS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52523021298); artifact ID `18145497263`; APK SHA-256 `c0f787340e22c5b4707a76ff08f1ff0e9e74ae82345d2b30c72887d3cec8cd67`; artifact ZIP SHA-256 `668d19da779695aa16252ecd0638e76a2e3f4272406793f01259579a37c8901f`. PostgreSQL DB057–DB064 + Termux contract [52523912161 PASS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52523912161); 43 Node contracts pass, DB064 `bash -n` passes, and smoke logs confirm the per-session total and pending-STOP exclusion. CI uses disposable PostgreSQL only.
- No production DB064 apply, API activation, physical Android install or real START→STOP acceptance has been performed. This remains SAFE-TEST; keep v1.0.6 and v1.0.5 as rollback.
- Detailed report: `docs/OPERATIONS/REMOTE-PLAY-1.0.7-COIN-USAGE-SUMMARY-2026-12-29.md`.

