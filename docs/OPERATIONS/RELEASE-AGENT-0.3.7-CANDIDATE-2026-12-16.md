# Candidate checkpoint — Windows Agent Desktop 0.3.7

Tanggal: 16 Desember 2026 (Asia/Jakarta)  
Status: **CI_PASS / SAFE_TEST / DRAFT / NOT_INSTALLED**. Agent 0.3.6 tetap versi stabil yang terpasang menurut pengguna.

## Source provenance
- Repo: https://github.com/anigamesready/Billing_stardesk_custom
- Candidate branch: fix/agent-tray-exit-guard-061-20261216
- Build source SHA: **af1eeabb7b48007940f4dc85d9c42332052e31e4**
- Base installed Agent 0.3.6: feature/agent-session-minimize-058-20261216 @ **47e4f2268daa7c7d7afcc799731e2ba1bb54d888**
- Feature PR: https://github.com/anigamesready/Billing_stardesk_custom/pull/36
- PR #36: DRAFT, open, not merged. Target branch is the installed 0.3.6 source branch, not main.
- CI run: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49761957915
- Run ID: **49761957915**, run number 215. Run completed successfully at 2026-12-16T09:19:08Z. Source contract tests: **59 passed, 0 failed**. Windows Service + Tray publish: success. Inno Setup compile/package: success. Both artifacts uploaded.

## Change summary
- Version updated to 0.3.7 in Service, Tray, csproj metadata, installer, README and workflow.
- Normal Agent Desktop menu action "Keluar Agent Desktop" is blocked while local state reports a connected/authorized session, monitor-lost recovery, active STOP operation, or pending durable STOP id.
- When blocked, dashboard window is hidden to Agent's tray and the tray icon displays a warning. X continues to hide normally. Idle state with no active session/STOP can still use explicit Exit.
- Pending STOP command ID is retained until database responds confirmed=true. If UIA cannot prove disconnect, the guard remains active.
- New contract tests verify the Exit guard, retained STOP ID and that X does not stop the local monitor timers.
- No DB/API migration, API route, login, pairing, Coin wallet/ledger, Worker/Relay secret or live DB modification.

## Source files changed
- win-agent/Agent.Tray/AgentTrayForm.cs
- win-agent/Agent.Service/AgentWorker.cs
- win-agent/Agent.Service/Agent.Service.csproj
- win-agent/Agent.Tray/Agent.Tray.csproj
- win-agent/installer/AniGamesReady-StarDesk-Agent.iss
- win-agent/README.txt
- .github/workflows/build-windows-agent-desktop.yml
- tests/windows-agent-desktop-contract.test.mjs
- tests/agent-session-minimize-058-contract.test.mjs
- tests/session-safety-agent-current-contract.test.mjs
- tests/agent-session-exit-guard-061-contract.test.mjs

## Intended risk reduction
- Prevents routine menu exit from shutting down the Tray that executes UIA Disconnect while billing session is active or STOP is pending.
- Does not prevent Task Manager kill, Windows Service stop, reboot/power loss or local administrator tampering.
- Does not change DB055 meter policy or cure charging during long PC-offline intervals. That needs separate lease + billing-cutoff + host-lock-reconciliation design.
- Does not modify StarDesk vendor app's native X button.

## Test status and artifact details
- CI workflow run is the source of truth for tests/build; final result, test count and artifact SHA256 must be appended here before considering SAFE_TEST.
Artifacts and verified SHA256:
- Installer EXE direct file: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49761957915/artifacts/16980867919 (downloaded locally; file SHA256 **75526454cc9932307b736d8562c9d4a674927f7886e35f1d5e0d658b167aaf26**).
- Installer-only artifact ZIP: artifact ID **16980867919**, GitHub digest / ZIP SHA256 **6ef19dd7b31f1f19527f64b7d5899476ec816d23ff2dfa89e936efb8403b1f66**.
- Full Agent Desktop artifact ZIP: artifact ID **16981012567**, GitHub digest / ZIP SHA256 **4927fa6de1f25437c8182e6dc2dae2542017d3ddc4bd28e4a75b0c2b67c4262c**.
- Portable Agent Desktop ZIP inside full package SHA256: **41b136d1dabf9e5dc15b0e665115e8dd281e995110d772e280bbdda6d79be4bd**.
- Artifact size: installer artifact 74,983,128 bytes; full package 256,579,088 bytes. Retention through 2027-01-15.
- Verified local files: /mnt/data/Ani-Games-Ready-StarDesk-Agent-Setup-0.3.7-win-x64.exe, /mnt/data/Agent-0.3.7-installer.zip, /mnt/data/Agent-0.3.7-full.zip.
- No physical PC test has been performed for this candidate.
- 0.3.6 remains the currently user-confirmed installed operational version. Do not instruct production install of 0.3.7 while CI/test/PC validation is incomplete.

## Rollback/base
- Keep Agent 0.3.6 as operational fallback, with source SHA **47e4f2268daa7c7d7afcc799731e2ba1bb54d888**.
- Preserve DPAPI token, Agent ID, pairing code, Relay binding and configuration on any upgrade/rollback.
