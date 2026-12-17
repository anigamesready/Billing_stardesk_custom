# STAR DESK CUSTOM — AGENT OPERATIONS INDEX

Last updated: 2026-12-18 (Asia/Jakarta)

This Agent-specific index supplements the full system checkpoint:
[Full StarDesk operations index](https://github.com/anigamesready/Billing_stardesk_custom/blob/docs/session-recovery-index-060-20261216/docs/OPERATIONS/INDEX.md).

## 1. Installed / approved Agent baseline

| Item | Value |
|---|---|
| Installed build reported by user | Agent Desktop 0.3.6 |
| Source branch | feature/agent-session-minimize-058-20261216 |
| Source SHA | 47e4f2268daa7c7d7afcc799731e2ba1bb54d888 |
| CI | Run 49681424258 — success, 56 passed, 0 failed |
| Rollback | Same 0.3.6 installer; Agent 0.3.5 parent source 2b88c1d09fc83da2df1535d2e8f91f29b2a55d82 |
| Deployment state | User says installed and working; no new deployment is made by this task |

Do not replace this checkpoint with main or a preview candidate. Keep DPAPI Agent identity, pairing token and Relay binding.

## 2. Current candidate under work

| Item | Value |
|---|---|
| Version | Agent Desktop 0.3.9 |
| Status | BUILT_CI_PASS — physical GTX1050 Ti test pending; not production-approved |
| Branch | feature/agent-desktop-039-sync-3min-20261218 |
| Source base | Agent 0.3.8 candidate branch feature/agent-desktop-038-floating-coin-20261217 |
| 0.3.9 code/test candidate SHA | d84a53572f18e40b03500aeed8eb4c47fc151fac |
| Feature source parent | feature/agent-floating-session-panel-062-20261216 at 4c457fc79c14b21a2536c843ece98105aeb22853 |
| Installed baseline ancestor | 47e4f2268daa7c7d7afcc799731e2ba1bb54d888 |
| Scope | Windows Agent Service/Tray, installer metadata, tests and documentation only |
| PR | [#39 draft — Agent Desktop 0.3.9](https://github.com/anigamesready/Billing_stardesk_custom/pull/39) |
| CI | [Run #50117358145 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50117358145) |
| Installer | EXE 75,510,673 bytes; SHA-256 `cd606b87fb8ffa047233f6d7fca95ff56c25f524d4ce16edd490d1120617df26` |

Release record: [Agent Desktop 0.3.9](RELEASE-AGENT-0.3.9-2026-12-18.md). [Draft PR #39](https://github.com/anigamesready/Billing_stardesk_custom/pull/39). Previous 0.3.8 build remains available as the rollback/test reference; do not overwrite it.

## 3. Agent 0.3.9 sync behavior and inherited 0.3.8 features

- Floating panel starts only after positive DB authorization for the current rental session. The approved Agent 0.3.6 lifecycle is preserved: StarDesk minimizes once per rental GUID and the Agent dashboard hides to system tray; the independent topmost Coin panel remains visible. Manual restore is not fought with repeated minimize calls.
- Coin number is taken from the existing server-returned session_meter and existing 15-second Agent pulse. Tray reads only the Service's local named-pipe cache; no additional DB/API polling is introduced.
- Credential auto-sync runs every 3 minutes. Agent startup and each clean session end trigger an immediate sync after UIA positively confirms IDLE, DB confirms `db_clean`, and Remote Support > Start Session is verified.
- ACTIVE/UNKNOWN, hidden StarDesk, missing Start Session proof, OCR-only status, or partial Device ID/Verification Code/Invite URL blocks Copy & Share and all writes. Retry is scheduled after 1 minute.
- Same three-field fingerprint does not produce another DB write; the existing pairing RPC and AES-256-GCM encryption remain unchanged.
- Panel has draggable full mode, Coin-only compact mode, restore control, per-monitor normalized saved position and work-area adaptive sizing. Countdown compact mode keeps a cancel control visible.
- STOP restores the same StarDesk window as HWND_TOPMOST, identifies exactly one row-level Disconnect button, verifies host IDLE/process termination, then requires DB cleanup confirmation. No global Disconnect All action is permitted.
- SHUTDOWN follows the same clean STOP path and only then schedules Windows shutdown for 10 seconds. Windows process exit code is checked; failed cancellation does not clear the countdown UI.
- StarDesk X guard is scoped to the identified StarDesk close-button bounds; physical test is still mandatory.
- User ID is not part of the current DB session-context payload. The panel therefore displays "User ID belum tersedia dari data sesi Agent". The session UUID is not substituted.
- The floating panel is visible in the remote desktop. The renter can press STOP or SHUTDOWN. Shutdown powers off the host PC after its 10-second countdown unless cancelled; decide whether that privilege is acceptable before live use.

## 4. No-touch scope

This Agent-only candidate does not modify:
- PostgreSQL schema, data, migration files, coin lots, wallet, ledger or rental rows.
- API route/RPC contracts, Worker, Cloudflare secrets, Relay or Termux services.
- Remote APK, Admin APK or Partner application.

The local Agent still uses existing RPCs to read the authoritative session context, send the session event and confirm durable STOP.

## 5. Required validation before any installation

1. Source-contract tests, Windows x64 Service/Tray publish, Inno Setup EXE, portable ZIP, SHA-256 and artifact upload completed in CI run 50117358145.
2. Physical test remains required: install on a dedicated/test PC, verify identity/pairing preservation and click-through of startup/3-minute/session-end sync, failure retry, ACTIVE/UNKNOWN blocking, plus every inherited 0.3.8 feature.
4. Install only on a dedicated test PC; verify update preserves Agent identity and DPAPI credentials without re-pairing.
5. Test multiple monitors, Windows taskbar positions, reduced display resolution, DPI scaling and compact-mode drag/restore.
6. Test StarDesk 1.6.x close-X minimize guard and ensure unrelated mouse input never gets swallowed.
7. Test one authorized rental STOP, ambiguous/multiple Disconnect controls, DB/network loss, retry, clean session reuse, Shutdown countdown and BATALKAN.
8. Verify only the target session on this PC disconnects and the DB reports clean; do not test on a PC currently rented by a customer.

CI_PASS does not mean LIVE_VERIFIED. Physical Windows evidence is mandatory before production release. The 0.3.8 artifact remains the rollback reference and does not contain the 3-minute/immediate sync fix. Installer artifact `17145443812` and combined bundle `17145532013` expire 2027-01-16. PR #39 remains draft; no live rental PC has been updated.

## 6. Rollback checkpoint

Return to the previously installed Agent Desktop 0.3.6 source at SHA 47e4f2268daa7c7d7afcc799731e2ba1bb54d888 and its recorded installer. Do not delete or reset ProgramData/LocalAppData Agent identity state during rollback. Do not alter DB state to accommodate an Agent rollback.
