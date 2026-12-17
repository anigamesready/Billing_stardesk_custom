# Agent Desktop 0.3.10 — Lightweight Windows Monitor, DB-Backed Coin Display and Floating Panel Repair

- **Status:** BUILT_CI_PASS — Windows x64 installer generated and verified; physical PC CPU/RAM and gameplay tests pending. Not production-approved.
- **Date:** 2026-12-18 (Asia/Jakarta)
- **Repository:** anigamesready/Billing_stardesk_custom
- **Working branch:** fix/agent-desktop-0310-lightweight-ui-20261218
- **Base source:** Agent Desktop 0.3.9, code/test SHA `c361c9f758a830d3e74cc282ff5caa6e157d2c27`
- **Built code/test snapshot:** `b55bd30fcfaa60647a31d72f50508f0a1b6ac442`
- **PR:** [#40 draft — Agent Desktop 0.3.10](https://github.com/anigamesready/Billing_stardesk_custom/pull/40)
- **CI:** [Run #50155930996 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50155930996) on source/test SHA `b55bd30fcfaa60647a31d72f50508f0a1b6ac442`. Source contracts, Windows x64 Service and Tray publish, Inno Setup compile, package verification, ZIP, SHA-256 and both artifact uploads all passed.

## User report

The user observed Windows becoming extremely slow/uncomfortable for gaming after installing Agent Desktop 0.3.9. The screenshot did not contain Task Manager, CPU, RAM, disk I/O, GPU or process timing measurements, so the exact runtime percentage/cause cannot be proven from the image alone.

## Confirmed source-level contributors in Agent 0.3.9

1. **Global WinEvent hook:** `SetWinEventHook` used processId=0/threadId=0 and received window events from every game, launcher, overlay and Windows process. The callback then attempted process lookup for unrelated events before filtering them.
2. **All-process discovery:** passive StarDesk probe called `Process.GetProcesses()` and walked every running process just to locate the exact StarDesk host process.
3. **Duplicate UI Automation scan:** a normal StarDesk probe traversed the descendant tree up to 6000 elements to build a snapshot, then performed a second independent descendant-tree scan to find Disconnect controls.
4. **OCR in passive watchdog:** the recurring passive status probe allowed OCR/Tesseract fallback. OCR includes window capture and image processing and is not appropriate on every routine monitoring pass.
5. **Aggressive polling:** Tray local timers were 1–2 seconds for several independent tasks (watchdog, monitor pipe, sync scheduler, X-button bounds, panel cache, status). Most did not need that cadence because the Service already holds a 15-second authoritative DB pulse/cache.
6. **Repeated local disk path work:** the watchdog repeatedly inspected StarDesk executable metadata and rewrote the remembered executable-path file even when unchanged.
7. **Panel redraw/GDI work:** the Coin label was assigned identical text on every refresh; compact layout could allocate new Font objects while countdown updated. Fixed overlapping action button bounds also made STOP/SHUTDOWN/BATALKAN appear clipped or layered.

## Agent 0.3.10 implementation

- **Process-scoped WinEvent:** hooks are installed only for each exact StarDesk.exe PID discovered; hooks for exited PIDs are removed. Game/launcher/overlay events are no longer sent to Agent callback.
- **Exact process lookup:** use `Process.GetProcessesByName("StarDesk")` instead of walking all processes.
- **One UIA snapshot:** the external Disconnect indicator reuses the already-read node list; no second full descendant traversal occurs inside the same probe.
- **Passive OCR off:** routine watchdog reads UIA only. OCR remains available to explicit credential capture/sync flows. UNKNOWN is still UNKNOWN; OCR being off cannot turn UNKNOWN into IDLE.
- **Coalesced probing:** fallback session watchdog is 5 seconds; non-destruction StarDesk UI events are debounced/coalesced to at most one probe per 3 seconds. Main-window destruction is still handled with priority. The watchdog remains as fallback when events are missed.
- **Lower-cost Tray scheduling:** status 5s; monitor local named-pipe heartbeat 10s; local auto-sync scheduler 10s (actual sync cadence remains 3 minutes, with immediate startup/session-end triggers); standby watchdog 5s; panel cache refresh 5s; close-X UIA revalidation 15s.
- **Service pulse unchanged:** DB-authoritative Coin pulse remains on its existing 15-second cadence and its near-zero 250ms safety path is untouched. The UI-monitor 10-second heartbeat remains below the Service monitor lease/timeout. No billing, zero-balance, STOP or FIFO timing is changed.
- **Idempotent executable memory:** process path inspection is throttled to at most once per minute and the file is written only when the executable path actually changes.
- **Coin display:** the latest server-pulse balance is rendered with `#,##0.##` (maximum two decimals, no padded trailing zero). The display does not decrement, settle, project charges or perform Coin arithmetic locally. It is a concise display of the latest DB value.
- **Floating actions:** separate mutually-exclusive normal action row (STOP + SHUTDOWN) and cancel action row (BATALKAN); compact mode has its own cancel control. Layout respects screen WorkingArea and does not place all three actions over the same coordinates.
- **Redraw/GDI:** unchanged label text is not reassigned; compact fonts are cached and disposed with the panel instead of being created during each layout/countdown update.
- **Shutdown/STOP preservation:** existing positive Disconnect evidence, repeated UIA IDLE, durable DB `db_clean`, ten-second Shutdown, Windows abort confirmation and retry behavior remain intact.

## Preserved features

This is an additive optimization based on the exact Agent 0.3.9 source. Pairing/DPAPI identity, one-time-per-session StarDesk minimize, manual restore, Agent system-tray lifecycle, floating Coin panel, compact/restore, Coin DB cache, STOP, SHUTDOWN/cancel, close-X guard, session guard, three-minute credential auto-sync, pairing recovery, WoL Relay, heartbeat, sleep guard and all existing RPC contracts remain present.

## No-touch scope

No SQL migration, database table/row, Coin lots/wallet/ledger, API route/RPC schema, Cloudflare Worker/secret, Relay, Termux service, API port 8789, Admin APK, Remote APK or Partner APK was modified. Coin arithmetic and settlement remain server/database-owned.

## Validation

- Source-contract suite: PASS in workflow #50155930996.
- Windows x64 Service publish: PASS.
- Windows x64 Tray publish: PASS.
- **Installer EXE:** `Ani-Games-Ready-StarDesk-Agent-Setup-0.3.10-win-x64.exe`, 75,513,489 bytes; SHA-256 `d87222563ce85b67b7ad674825eeb5dfaf4f1985ebeae90852cae35ad438c1fb`. Extracted from artifact `17163363506`; standalone EXE compared byte-for-byte with EXE in combined bundle.
- **Portable ZIP:** `Ani-Games-Ready-Agent-Desktop-0.3.10-win-x64.zip`, 181,908,456 bytes; SHA-256 `77c66a3cf2ab40bf6305f2b53bafd5ea8e83483ab7ce3bcf22a3b6df966fa16e`.
- **GitHub artifacts:** standalone installer `17163363506`; combined installer/portable bundle `17163297348` (both expire 2027-01-16). Both ZIPs passed integrity testing; EXE checksum was independently recomputed and matches the bundle checksum file.
- Physical Windows CPU/RAM comparison: pending.
- Physical GTX1050 Ti gameplay, monitor, STOP/Shutdown, multi-monitor/DPI and sync tests: pending.

Do not label this release LIVE_VERIFIED or production-approved until installer CI and physical PC tests both pass. The 0.3.9 installer remains the rollback baseline. Do not install on a PC currently being rented.
