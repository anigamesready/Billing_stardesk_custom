# OPERATIONS INDEX — baca file ini terlebih dahulu

Tanggal update: 16 Desember 2026 (Asia/Jakarta)  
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

Historical notes remain in the repo. If a historical note disagrees with current DB055 behavior or this index, this index and latest dated release record take precedence; history should not be erased.

## 4. Current app and database map

| Component | Source path | Source metadata / runtime target |
|---|---|---|
| Windows Agent Service + Tray + Shared | win-agent/ | Installed 0.3.6; full SHA above |
| Admin Android DB | admin-androiddb-v0/ | app/build.gradle source: versionCode 30, versionName 0.5.7-remote-wol-owner-preview, applicationId com.anigames.billingadmin.coinrp10.fix052 |
| Remote Android | android-client/ | app/build.gradle source: versionCode 37, versionName 1.0.0-remote-wol-1000coin-preview, applicationId com.anigamesready.stardeskclient.coinrp10 |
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
| P0 | Exit Agent Tray while session active | Tray can close while Service remains online; STOP executor is unavailable until Tray restarts | Agent-only candidate 0.3.7: block normal Exit when active / monitor_lost / STOP pending; X remains hide-to-tray |
| P0 | PC off/reboot / long network outage | DB055 tick can catch up elapsed server time after Agent reconnect; possible charging during downtime; no local short-lived server authorization lease | Design DB057 + Agent lease: billing ends at lease expiry, PC lock remains until host reconciliation |
| P1 | UI window disappears but process remains | Current code restores/activates and preserves session; do not interpret HWND absence as disconnect | Keep behavior; telemetry and tests |
| P1 | API/Relay outage but host stream remains | No local lease expiry enforcement yet | Local enforcement with monotonic clock and secure receipt |
| P1 | Account/PC stuck after STOP pending | Intentional safety lock, but no complete Owner recovery flow | Build audited Owner reconciliation; never clear lock/ledger blindly |
| P2 | Windows process identity | Current supervisor checks process name StarDesk; access/path proof can be improved | Review strict image identity before making any process-kill logic |

Analysis: [Session recovery and anti-fraud analysis](SESSION-RECOVERY-ANTI-FRAUD-ANALYSIS-2026-12-16.md).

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

## 10. Agent 0.3.7 candidate (not installed)

- Candidate release note: [Agent 0.3.7 candidate checkpoint](RELEASE-AGENT-0.3.7-CANDIDATE-2026-12-16.md).
- Draft PR #36: https://github.com/anigamesready/Billing_stardesk_custom/pull/36.
- Candidate build source SHA: af1eeabb7b48007940f4dc85d9c42332052e31e4.
- Candidate workflow run 49761957915: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49761957915.
- Status: CI_PASS / SAFE_TEST / NOT_INSTALLED. Workflow 49761957915 success; 59 passed, 0 failed; Service/Tray/installer build passed. 0.3.6 remains installed stable version. Artifact EXE SHA256 75526454cc9932307b736d8562c9d4a674927f7886e35f1d5e0d658b167aaf26; installer ZIP 6ef19dd7b31f1f19527f64b7d5899476ec816d23ff2dfa89e936efb8403b1f66; full bundle ZIP 4927fa6de1f25437c8182e6dc2dae2542017d3ddc4bd28e4a75b0c2b67c4262c. Direct artifact links: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49761957915/artifacts/16980867919 and https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49761957915/artifacts/16981012567. No physical PC test yet. Do not promote to stable until controlled test passes.
- Change: normal Agent Tray Exit blocked during active/unknown/pending STOP; X still hides; no DB change.
