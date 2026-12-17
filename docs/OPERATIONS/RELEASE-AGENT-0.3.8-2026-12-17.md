# Agent Desktop 0.3.8 — Floating Coin Panel, Verified STOP and Shutdown

- **Status:** BUILT_CI_PASS — Windows x64 installer generated and verified; physical PC verification pending. Not production-approved.
- **Date:** 2026-12-17 (Asia/Jakarta)
- **Repository:** anigamesready/Billing_stardesk_custom
- **Working branch:** feature/agent-desktop-038-floating-coin-20261217
- **Baseline installed version:** Agent Desktop 0.3.6
- **Baseline branch:** feature/agent-session-minimize-058-20261216
- **Baseline full SHA:** 47e4f2268daa7c7d7afcc799731e2ba1bb54d888
- **Final Agent code/test build SHA:** 07d754e568e80ee2ea5381a40486aec000302f12
- **PR:** [#38 draft — Agent Desktop 0.3.8](https://github.com/anigamesready/Billing_stardesk_custom/pull/38)
- **Rollback:** Agent 0.3.6, baseline SHA above; known setup EXE SHA256 041964491121fe786dc9e2915a819fec1990fdaab9098713c2734977f900cd8c.

## Scope

Agent-only Windows Service + Tray + installer + tests/documentation. No database migration, SQL, API route, RPC payload, Worker, Cloudflare secret, Relay, Android Admin, Remote APK or Termux change.

## Implementation summary

1. Draggable floating panel appears only after the Service reports a fresh DB session context and the Tray confirms an authorized active rental session. The approved 0.3.6 behavior is preserved: StarDesk is minimized only once per authorized rental GUID and the Agent dashboard hides to its system tray; the independent topmost Coin panel remains visible. A manual StarDesk restore is not fought with another minimize during that same session.
2. Coin value comes from the authoritative numeric session_meter returned by the existing Agent pulse. Service caches it and the Tray reads the cache through the existing local named pipe; local panel refresh does not add HTTP/API/DB traffic.
3. Full panel shows Coin, a User ID field, status, sync age, STOP and SHUTDOWN. Compact mode shows only the Coin meter and restore affordance. During Shutdown countdown, compact mode retains a BATALKAN control.
4. Panel position is stored per monitor with normalized coordinates. It clamps to Screen.WorkingArea and switches to compact mode when the full panel cannot fit; compact controls resize to the available dimensions.
5. STOP restores the existing StarDesk window as HWND_TOPMOST, invokes only one uniquely identified row-level Disconnect control (never Disconnect All), and requires positive host IDLE/process-stop evidence followed by DB confirmation before local state is cleared.
6. SHUTDOWN uses the exact same STOP/host/DB cleanup path. Only after DB reports clean does the Agent request Windows /s /t 10. The Agent checks shutdown.exe exit code. BATALKAN clears the countdown only when shutdown.exe /a returns exit code 0; a failed abort leaves the countdown and retry control visible.
7. The StarDesk titlebar X guard is narrowly scoped to the identified StarDesk close-button rectangle while StarDesk is foreground. It minimizes the existing StarDesk window to the taskbar and consumes the paired mouse-up at that same rectangle.
8. Service, Tray, installer, README and workflow version metadata are aligned to 0.3.8. The floating panel contract suite is added to the CI path filters and node test command.

## User ID limitation

The existing androiddb_v0_agent_session_context response contains session UUID, projected end, host state and durable STOP state, but not the renter's display-safe User ID/account code. Agent pipe returns user_id=null. The panel explicitly displays that the User ID is not yet available; it does not mislabel the session UUID as User ID. No DB/API contract change is included because this task is Agent-only.

## User-facing and operational risk

The panel overlays the StarDesk desktop while it is being remotely controlled. Accordingly, the remote renter can see and press STOP or SHUTDOWN. This matches the requested user interaction but means a renter can intentionally end their own rental or request shutdown of the host PC. Shutdown is delayed by 10 seconds and exposes BATALKAN; the operator should decide whether renters are allowed to power off the host instead of only ending a session.

## Files changed

- win-agent/Agent.Service/AgentWorker.cs — existing 15-second pulse meter cache and local pipe data path retained; existing API/RPC only.
- win-agent/Agent.Tray/AgentTrayForm.cs — verified STOP/Shutdown command handling.
- win-agent/Agent.Tray/FloatingCoinPanelForm.cs — movable meter panel, compact/restore, work-area adaptive layout and countdown cancel affordance.
- win-agent/Agent.Tray/StarDeskCloseButtonGuard.cs — close-button mouse-up pairing.
- win-agent/Agent.Tray/StarDeskUiCapture.cs — existing HWND_TOPMOST + exact UIA Disconnect/Start Session path retained.
- win-agent/Agent.Service/Agent.Service.csproj
- win-agent/Agent.Tray/Agent.Tray.csproj
- win-agent/installer/AniGamesReady-StarDesk-Agent.iss
- win-agent/README.txt
- .github/workflows/build-windows-agent-desktop.yml
- tests/agent-floating-session-panel-062-contract.test.mjs
- skills/ani-games-stardesk-maintenance/SKILL.md
- skills/ani-games-stardesk-maintenance/INCIDENTS.md

## Validation

- Repository base and candidate diffs inspected.
- Static source changes committed on the dedicated branch.
- **CI:** [Run #49962083154 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49962083154). Source-contract tests, Service publish, Tray publish, Inno Setup compile, package-size check, ZIP, SHA-256 generation and both artifact uploads all passed on SHA 07d754e568e80ee2ea5381a40486aec000302f12.
- **Installer EXE:** Ani-Games-Ready-StarDesk-Agent-Setup-0.3.8-win-x64.exe — 75,522,070 bytes; SHA-256 `6fb1f4057edb8cf23e2615a07dd87256f3fb1658b7dc8c41efde5d27ebdd5791`. Extracted from the final GitHub artifact and independently checked; source artifact ZIP passed `unzip -t`.
- **GitHub artifacts:** standalone installer artifact ID `17075450246` (available until 2027-01-16); combined installer + portable bundle artifact ID `17074721811` (available until 2027-01-16). See the [successful workflow run](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49962083154).
- **Physical PC validation:** pending; no PC installation or customer-session test has been performed.
- Physical tests on StarDesk 1.6.x, multi-monitor/DPI, remote input/capture, target-only Disconnect, DB offline/retry, shutdown and cancel: pending.
- Live Redmi DB/API and user Agent were not queried or changed.

Do not label this LIVE_VERIFIED or RELEASE_APPROVED until CI and physical Windows PC evidence are available. Preserve DPAPI identity and pairing when upgrading. Do not test on a PC currently being rented.
