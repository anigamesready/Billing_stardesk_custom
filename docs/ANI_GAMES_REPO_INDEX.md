# Ani Games / StarDesk Repository Index

Last verified: 2026-12-24 (Asia/Jakarta)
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
- Remote: 1.0.3 WoL Multi-PC SAFE-TEST APK exists; CI PostgreSQL/source and build jobs passed. Physical install/WoL is UNVERIFIED.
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

## 8. Remote PC inventory revoke/recovery correction — DB060 (2026-12-24)

**Status: CI_PASS / SOURCE_ONLY. Live DB application and physical Remote PLAY are UNVERIFIED.**

- Incident record: [REMOTE-PC-INVENTORY-060-2026-12-24.md](OPERATIONS/REMOTE-PC-INVENTORY-060-2026-12-24.md)
- Maintenance incident: [OPEN-2026-12-24-016](../skills/ani-games-stardesk-maintenance/INCIDENTS.md)
- Source branch: `fix/remote-pc-inventory-filter-060-20261224`
- Baseline branch/SHA: `feature/remote-play-web-member-referral-20261224` / `e2f3fea92a62b8f1099cecf273c0a3e7b48d8f17`
- CI-tested source commit: `ae9162072685cb7a4b529ccd979c44d31ca1168f`
- Documentation/incident branch HEAD may be newer than the CI-tested source commit; read each artifact/commit separately.
- Migration: [060_remote_pc_inventory_active_agent.sql](../backend/android-db/migrations/060_remote_pc_inventory_active_agent.sql), blob SHA-1 `f3c4621da8da9f794940b5b801d9b506878086ea`.
- Termux updater: [upgrade-stardesk-remote-pc-inventory-060.sh](../backend/android-db/termux/upgrade-stardesk-remote-pc-inventory-060.sh), blob SHA-1 `6a8718c1db5ca6cc6b9bbed6baba5b1d2efbe2d0`. Default mode is read-only audit; apply is backup-first and requires explicit typed confirmation.
- Regression coverage: [DB060 PostgreSQL smoke](../tests/partner-remote-045-postgres-smoke.sql) and [DB060 source contracts](../tests/remote-pc-inventory-060-contract.test.mjs).
- CI run: [51487551037 — source/shell safety + updater detection + disposable PostgreSQL PASS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51487551037).
- DB/API contract: same `api.androiddb_v0_remote_dashboard(text)` RPC; DB060 filters renter-visible PCs to a single non-revoked Agent per `rental_pc_id`. Paired-but-offline PCs remain visible; revoked-only and unpaired PC rows are omitted. No schema marker, Coin, session, pairing, Relay or Worker data change.
- Android/Windows build: none; no APK/EXE source or binary was changed. Existing Remote 1.0.3 SAFE-TEST remains the current candidate; install identity/hash and physical behavior are UNVERIFIED by this patch.
- Deployment state: SOURCE_ONLY / CI_PASS. Live Termux DB audit: UNVERIFIED. DB060 apply and verified live backup: NOT RUN. Physical Remote PC list/PLAY and UI Monitor reconnection: UNVERIFIED.
- Critical limitation: identical labels/specs do not prove one physical PC. Separate PC IDs with valid Agents are not auto-merged. Run the read-only Termux audit and review the Windows computer name, Agent ID, PC ID and revoke/restore history before deciding whether legacy PC rows need a separately reviewed data repair.
- Rollback: retain the pre-apply verified custom DB dump; restore only the pre-DB060 Remote dashboard function definition if DB060 must be rolled back. Do not restore the whole database over subsequent live rental activity.
- Next action: run the pinned Termux `--audit`, classify the rows, then only after the report is reviewed decide on the backup-first DB060 apply and physical PLAY test.
