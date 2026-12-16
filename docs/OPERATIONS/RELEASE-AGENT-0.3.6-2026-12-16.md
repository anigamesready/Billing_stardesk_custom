# Checkpoint release — Windows Agent Desktop 0.3.6

Tanggal: 16 Desember 2026 (Asia/Jakarta)  
Status: **USER_INSTALLED** — pengguna mengonfirmasi sudah memasang dan hasilnya bekerja baik.

## Provenance

- Repo: https://github.com/anigamesready/Billing_stardesk_custom
- Branch source: feature/agent-session-minimize-058-20261216
- Full source commit: **47e4f2268daa7c7d7afcc799731e2ba1bb54d888**
- Previous Agent 0.3.5 baseline: **2b88c1d09fc83da2df1535d2e8f91f29b2a55d82**
- Feature PR #35: https://github.com/anigamesready/Billing_stardesk_custom/pull/35
- PR #35 remains DRAFT / OPEN / NOT MERGED.
- Workflow: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49681424258
- Run ID: 49681424258; conclusion success; tests 56 passed, 0 failed.
- Windows Service, Agent Tray and Inno Setup installer successfully compiled and uploaded.
- User confirmed installation and good operation on 16 Dec 2026; PC model, Windows version and exact scenario-by-scenario tests were not recorded.

## Artifact integrity

| Artifact | SHA256 | What is hashed |
|---|---|---|
| Installer EXE | 041964491121fe786dc9e2915a819fec1990fdaab9098713c2734977f900cd8c | Standalone setup EXE extracted from build artifact |
| Installer-only ZIP | aac2edc22de690354c1789abfa9d9bb6c0bc04c70a03e328605f94a4d08bb3d5 | ZIP file |
| Full Agent package ZIP | 465a2cb901bf9ca225d8e0f4cc9f7b30343f0e97dce06cc627b949e82d2c45e7 | Full package ZIP |
| GitHub full-package artifact ID | 16946746426 | GitHub artifact metadata |
| GitHub installer artifact ID | 16945879734 | GitHub artifact metadata |

Artifacts:
- Full artifact name: Ani-Games-Ready-Agent-Desktop-0.3.6-win-x64.
- Standalone installer artifact name: Ani-Games-Ready-StarDesk-Agent-Installer-0.3.6-win-x64.
- Workflow page: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49681424258
- GitHub artifact retention reported as 30 days.

## Change summary

- Version updated to 0.3.6 in Service, Tray, installer and workflow.
- StarDesk auto-minimize once after DB authorization and valid session UUID.
- Last minimized session ID persists across Tray restart so manual restore is not fought.
- Agent dashboard can hide into Agent system tray.
- Session context and STOP cache flow over local named pipe; no remote polling every second.
- Existing 15-second server pulse retained.
- STOP requires positive UIA IDLE evidence twice or process absence confirmed twice; OCR is not STOP proof.
- UNKNOWN/HWND missing does not mean IDLE.
- No DB migration/API route/login/pairing/wallet/Coin ledger/Worker secret/Relay secret was changed by Agent 0.3.6.

## Limits and known gaps

- StarDesk vendor application's own X button is not intercepted or changed. Agent does not inject DLL/hook into the vendor app.
- CI success and user install report do not equal full physical QA on all PCs.
- Agent Tray explicit Exit command can close the UI executor while leaving Windows Service active. Source warns that STOP then requires Tray restart. A new Agent-only fix is planned to block normal Exit while session/STOP is active.
- Current live DB marker was not queried in this release task. Migration 055/056 present in source does not prove they are installed in production.

## Rollback checkpoint

- Previous Agent: 0.3.5
- Previous source SHA: 2b88c1d09fc83da2df1535d2e8f91f29b2a55d82
- Preserve previous installer/package as rollback. Keep Agent pairing identity, DPAPI credentials and config during updates; never delete/re-pair as a routine workaround.

## Baseline decision

The user explicitly said Agent 0.3.6 is installed, works well and must be preserved. Treat source SHA 47e4f2268daa7c7d7afcc799731e2ba1bb54d888 as the approved operational checkpoint until a newer version is installed and confirmed by the user.
