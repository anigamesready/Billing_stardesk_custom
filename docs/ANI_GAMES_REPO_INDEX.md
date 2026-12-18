# Ani Games / StarDesk Repository Index

Last verified: 2026-12-18 (Asia/Jakarta)
Source of truth: this repository, `anigamesready/Billing_stardesk_custom`.
Documentation branch: `docs/session-recovery-index-060-20261216` (working documentation branch; do not assume it is production).

## Operating rules

- Preserve the existing working system. Add features only unless the user explicitly approves a breaking change.
- Never replace a known-good build with an unverified build or an arbitrary `main` head.
- Before every update: read this index, inspect the exact source commit/build, compare changes, run tests, and record full commit SHA, artifact SHA-256, build date, and test result.
- Do not alter database migrations, login, pairing, relay secrets, or legacy services as a side effect of an Agent-only update.
- Keep the user's current deployment constraints: VPS migration planning is separate; do not introduce Netlify or Supabase into that plan without explicit approval.
- Mark unknown versions and hashes as **UNVERIFIED**; do not infer them from a product name or a nearby build.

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
| Android WoL Relay app | Redmi-side WoL Relay foreground service; heartbeat/poll to the Android DB through Cloudflare gateway | User screenshot reports appVersion 1.0.1. PR #42 candidate 1.0.3 is **CI_PASS / SAFE_TEST only**; debug package suffix `.debug` is not an in-place production update and must not be paired to production PCs |
| Partner / Partner Pro / Owner APK | Partner-facing account and rental/turnover flows; Partner Pro Owner features were requested | Exact APK version, source commit, artifact SHA-256: **UNVERIFIED** |
| Remote Play web client (single-file HTML) | Non-Android remote-play access using the same Coin system as the latest APK | Exact build/version/hash: **UNVERIFIED** |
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
- Known migration history includes DB045–DB057 (remote estimates, partner estimates, owner pro revenue claims, FIFO Coin meter, agent pulse, WOL multirelay, sleep command, hibernate auto policy, client WOL power-on, partner first-five-topups turnover, DB056 multi-PC shared Relay binding, and DB057 Remote WoL queue recovery).
- DB053 preflight contract previously recorded: `coin_scale=1`, `coin_price_rupiah=10`; do not run DB034/036 Coin conversion again.
- DB053 safety boundaries: do not touch Worker secrets, Relay pairing, Agent pairing, PostgreSQL service, or legacy port 8788.
- Live DB056 baseline was confirmed on 2026-12-18 by audit: `source_ref=WOL_MULTI_PC_056`, three PCs with WoL bindings, one Relay shared by multiple PCs, and the one-active-request-per-PC guard remained true.
- On 2026-12-18 the user applied `upgrade-stardesk-remote-wol-queue-057.sh --apply`; the post-apply audit confirmed the DB057 marker `t` and `AUDIT LULUS`. The install metadata intentionally remains `androiddb_v0_048_agent_pulse_request_batch | WOL_MULTI_PC_056`.
- Verified pre-migration backup: `$HOME/ani-games-stardesk-custom-v0/backups/stardesk_custom_v0-before-remote-wol-queue-057-20261218-212229.dump`.
- Post-apply local API health returned `api=online`, `database=online`, `bind_host=127.0.0.1`; `remote_access_enabled=false` is consistent with the loopback bind and does not alone indicate a Relay failure.
- DB057 adds account-scoped request recovery, a 30-minute FIFO queue with a 32-command per-Relay cap, and idempotent Relay ACK. The server's 90-second live Relay requirement remains unchanged.
- Current DB migration head and exact per-migration ledger: verify from live DB before any future migration or VPS backup/restore.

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
- WoL Relay incident: inspect read-only Termux/API/Gateway/WebSocket health, then match the existing production package ID and signing certificate before preparing a user-installable update. See [Relay stale status recovery 2026-12-18](OPERATIONS/RELAY-STALE-STATUS-RECOVERY-2026-12-18.md).
