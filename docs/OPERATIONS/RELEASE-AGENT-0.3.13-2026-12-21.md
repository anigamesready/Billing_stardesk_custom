# Agent Desktop 0.3.13 — exact Start Session discovery

Date: 2026-12-21 (Asia/Jakarta)

## Provenance

- Base: Agent Desktop 0.3.12 candidate PR #46, source SHA `f7064eea2f7f57db52f5fb179ef4f8d557edaf0e`.
- Branch: `fix/agent-start-session-discovery-0313-20261221`.
- Version: `0.3.13`.
- Rollback reference: installed Agent Desktop 0.3.6 source SHA `47e4f2268daa7c7d7afcc799731e2ba1bb54d888`.
- Primary review PR: [#48 draft](https://github.com/anigamesready/Billing_stardesk_custom/pull/48), not merged.
- Built source commit: `df9c109d288e1104fbc56774ea464ef6fb0d8a3b`.
- Windows CI: [run #50665984388 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50665984388); all 101 source-contract tests passed, Windows x64 Service and Tray publish passed, Inno Setup installer and package verification passed, both artifacts uploaded.

## Scope

Only StarDesk UI discovery and the page-specific credential capture gate are changed.

1. Startup path continues to open/restore the StarDesk main window; UIA discovery can now expand the `Remote Support` parent and select the `Start Session` child using supported UIA patterns.
2. The `Start Session` child is navigated/selected, but capture authorization requires the actual visible page body signature: the Remote Support device/verification panel plus `Control Partner's Device` and `Partner's Device ID`; selected-row state alone is not enough.
3. When the initial visible page is UIA UNKNOWN, Agent may perform navigation-only discovery after the local Service cache is fresh and explicitly proves host `idle`, empty `active_coin_session_id`, and no durable STOP. No HTTP/DB poll is added by this check.
4. On post-session-end restore, the fresh cache is rechecked before allowing navigation from UNKNOWN.
5. Copy & Share remains prohibited unless the window is visible, the exact Start Session page is verified, UIA reports positive IDLE, and the official copy payload parses Device ID + Verification Code + Invite URL. UNKNOWN/ACTIVE/STOP pending never copies or synchronizes.

## Preserved no-touch scope

- No DB schema, migrations, settlement, Coin arithmetic, rental rows, API/RPC, Worker, Cloudflare, Termux services, Admin APK, Remote APK, Partner APK or WoL Relay changes.
- No changes intended to pairing token, DPAPI identity, ProgramData/LocalAppData identity, agent enrollment, manual STOP/SHUTDOWN, fullscreen safeguards, one-time Auto-Minimize, Coin panel, heartbeat cadence or normal meter pulse.
- PR #46 remains the parent candidate; no merge/deployment is implied by this branch.

## Validation gates

- Source-contract regression tests: **101 passed / 0 failed**.
- Windows x64 Service and Agent Tray publish: **SUCCESS**.
- Inno Setup installer compile and package integrity: **SUCCESS**.
- Installer EXE: `Ani-Games-Ready-StarDesk-Agent-Setup-0.3.13-win-x64.exe`, 75,523,884 bytes; SHA-256 `0e6a86cb74ca2a7d95cbbdec7c15a69ba6336ee0f04c6ce5bbd2a1bb665fa266`.
- Portable ZIP: `Ani-Games-Ready-Agent-Desktop-0.3.13-win-x64.zip`, 181,918,809 bytes; SHA-256 `bc588ff7c9e9a6a8582e43b0d3e1e08fe26737da2ce2190108f81c77103937b6`.
- Installer-only artifact ID `17382461485`; outer artifact SHA-256 `2b9292ce1ad19c2bffaacf9f8ada4d8149d201f8c0f8f3174b29da7dda1157c9`.
- Combined artifact ID `17382610744`; outer artifact SHA-256 `1bb290355f27787fcae2b1aa4c06f459cf985ad0cc4b1405f28b81bb6e71c592`.
- Artifact retention: until **2027-01-19**.
- Physical StarDesk 2.0 UI test on a dedicated idle PC: pending. Confirm startup-open, automatic nested Start Session navigation, page rediscovery after session end, fresh three-field copy, no copy during ACTIVE/UNKNOWN, STOP/SHUTDOWN and fullscreen/gameplay preservation.
- CI PASS does not imply physical acceptance or production approval.
