# OPERATIONS INDEX — baca file ini terlebih dahulu

Tanggal update: 18 Desember 2026 (Asia/Jakarta)  
Repo: https://github.com/anigamesready/Billing_stardesk_custom  
Tujuan: menjadi satu pintu pencarian untuk versi final yang terpasang, versi database/aplikasi, SHA, build, catatan perubahan, risiko dan rollback. Baca index ini sebelum menyisir source.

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
| [Relay stale status recovery 2026-12-18](RELAY-STALE-STATUS-RECOVERY-2026-12-18.md) | WoL Relay local ONLINE cache vs DB OFFLINE, source diagnosis, SAFE-TEST scope and read-only runtime checks |

Historical notes remain in the repo. If a historical note disagrees with current DB055 behavior or this index, this index and latest dated release record take precedence; history should not be erased.

## 4. Current app and database map

| Component | Source path | Source metadata / runtime target |
|---|---|---|
| Windows Agent Service + Tray + Shared | win-agent/ | Installed 0.3.6; full SHA above |
| Admin Android DB | admin-androiddb-v0/ | app/build.gradle source: versionCode 30, versionName 0.5.7-remote-wol-owner-preview, applicationId com.anigames.billingadmin.coinrp10.fix052 |
| Remote Android | android-client/ | app/build.gradle source: versionCode 37, versionName 1.0.0-remote-wol-1000coin-preview, applicationId com.anigamesready.stardeskclient.coinrp10 |
| StarDesk DB migrations | backend/android-db/migrations/ | Source contains migrations 000, 002–037 except 038, 039–056; historical duplicate migration label 045A/045B |
| Local API | backend/android-db/server/ | Intended loopback 127.0.0.1:8789; service stardesk-custom-v0-api |
| Relay Agent (Termux) | backend/android-db/relay-agent/ | service ani-games-stardesk-relay-agent; hub redmi-stardesk-custom |
| Android WoL Relay app | wol-relay-android/ | User screenshot reports installed appVersion 1.0.1; 1.0.3 candidate is debug SAFE-TEST only, not user-installed and not pairing-compatible until package/signing are matched |
| Termux tools | backend/android-db/termux/ | Install/upgrade/audit/control scripts; use exact pinned SHA |
| DB schema | androiddb_v0, private, api | User's 2026-12-18 post-DB057 audit: metadata remains `androiddb_v0_048_agent_pulse_request_batch` / `WOL_MULTI_PC_056`; Remote WoL Queue 057 function marker is active; API and database online |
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

Important: source migration files do **not** prove migration is applied to live DB. Before any DB change, read private.stardesk_custom_install_meta schema_version/source_ref from the correct live database and take a verified backup. Do not use scripts targeting ani_games_ready_stage. As of 2026-12-18, the user confirmed DB057 `REMOTE_WOL_QUEUE_057` applied and its post-apply audit passed; the install metadata intentionally remains DB056 / `WOL_MULTI_PC_056`.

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

## 11. WoL Relay stale-status incident (2026-12-18)

- Incident note: [Relay stale status recovery](RELAY-STALE-STATUS-RECOVERY-2026-12-18.md).
- Same Relay ID was shown ONLINE by the Redmi app but OFFLINE in the Admin/Owner view; server last_seen was outside the 90-second lease and Remote Power On returned `ANDROIDDB_V0_REMOTE_WOL_RELAY_OFFLINE`.
- Source candidate: [PR #42](https://github.com/anigamesready/Billing_stardesk_custom/pull/42). Local cached status now has a 90-second freshness check and app-open service recovery.
- Status: **CI_PASS / SAFE_TEST**, not USER_INSTALLED or LIVE_VERIFIED. Keep the installed Relay app and current PC bindings as rollback baseline.
- The CI artifact is the Android debug variant with a `.debug` application ID suffix and separate Android Keystore/SharedPreferences store. Do not install it as an update or pair it to production PCs. Match the existing package ID and signing certificate before preparing an in-place production update.
- Do not loosen the database 90-second liveness gate. The actual failed runtime hop remains subject to read-only Termux, Gateway, and WebSocket relay health checks in the incident note.

