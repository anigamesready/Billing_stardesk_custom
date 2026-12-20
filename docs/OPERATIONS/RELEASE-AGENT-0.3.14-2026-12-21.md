# Agent Desktop 0.3.14 — Auto Sleep/Hibernate verification

Date: 2026-12-21 (Asia/Jakarta)

## Provenance

- Base source: Agent Desktop 0.3.13 candidate branch fix/agent-start-session-discovery-0313-20261221, original base SHA 3df9c25a57bda8d079a92eba4673694e22d143e9.
- Patch branch: fix/agent-auto-power-051-verify-0314-20261221.
- Merge PR: #50, merged into fix/agent-start-session-discovery-0313-20261221.
- Merge commit: 46c95ea66f543e47cb15a9cd3b93b4a4efa9d462.
- Agent version: 0.3.14.
- CI: [run #50687296645 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50687296645).
- Previous failed CI run #50687136378 was caused by three older contract tests still asserting version 0.3.13. The assertions were updated to 0.3.14; this did not weaken the runtime tests.

## Audit findings

1. Admin's existing Auto Sleep/Hibernate menu queues a power_policy Agent command; it is not merely a local UI setting.
2. Windows Agent's configured idle Sleep/Hibernate timers are independent from its power_guard thread. When power_guard is true, the Agent thread calls SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED), which keeps Windows awake even when powercfg timer values are already set.
3. Agent deliberately treats missing/unknown power_guard as fail-closed (keep awake). DB051 sets power_guard for Coin sessions in requested/connected status and for any Remote Play session in starting/active status with settled_at NULL.
4. DB051's Remote Play guard is organization-wide. The source audit did not find a proven mapping from Remote Play's public device ID to the Agent's rental PC ID. This conservative scope is retained; an active Remote Play session can keep all PCs awake.
5. Migration 050 preflight did not accept the current DB056 source marker WOL_MULTI_PC_056, and the current branch had no Termux updater safely targeting DB056/057 for migrations 050/051. The live phone's actual migration state was not queried, so whether this is already applied live remains unknown.

## Changes

### Windows Agent

- Bumped Agent Service, Tray, installer and build metadata to 0.3.14.
- Auto Sleep/Hibernate command still configures both AC and DC Sleep and Hibernate timeouts.
- Added readback of active power scheme, standby timeout, hibernate timeout and power requests after applying settings.
- Admin-visible command ACK now reports timer targets/readback and explicitly distinguishes:
  - RELEASED — server permits configured idle Sleep/Hibernate.
  - ACTIVE — server guard still blocks Sleep/Hibernate due to active/uncertain Coin or Remote Play session state.
  - UNKNOWN — Agent did not receive power_guard, so it stays awake for safety.
- Preserved the fail-closed guard. No attempt was made to bypass SetThreadExecutionState during a rental or unknown server state.

### Database migration and updater

- Migration 050 now accepts WOL_MULTI_PC_056 while preserving the schema marker and source marker.
- Added backend/android-db/termux/upgrade-stardesk-agent-auto-power-051.sh:
  - Checks the exact DB056/057 install metadata, expected role identities, required tables and RPC signatures.
  - Reports active Coin and unsettled Remote Play sessions.
  - Downloads migrations 050 and 051 from an immutable commit and verifies Git blob SHA-1 values.
  - Requires a custom-format PostgreSQL backup and pg_restore --list validation before application.
  - Requires typed APPLY-AGENT-POWER-051 confirmation.
  - Applies 050 then 051 under stardesk_v0_owner and postflights metadata, guard/pulse function wiring and RPC grants.
  - Does not restart PostgreSQL or the API service.
- The updater has not been run on the live phone. Run --audit first and review the output before any apply.

## Scope preserved

- No Admin APK, Remote APK or Partner APK changes.
- No rental rows, wallet, Coin lots, ledger, settlement, tariff or billing arithmetic changes.
- No API endpoint/RPC signature, Cloudflare Worker/secret, port, Relay/WOL, Agent pairing identity or DPAPI storage change.
- Existing STOP, shutdown, session authorization, heartbeat and UI discovery logic is retained.

## Validation evidence

- Agent source-contract suite: 106 passed, 0 failed.
- Windows x64 Service publish: PASS.
- Windows x64 Tray publish: PASS.
- Inno Setup installer compile and package verification: PASS.
- Artifact upload: PASS.
- CI source commit: a21b005e878b05d17eb4b91a3a809a86730e4180; merged working commit 46c95ea66f543e47cb15a9cd3b93b4a4efa9d462.
- Installer: Ani-Games-Ready-StarDesk-Agent-Setup-0.3.14-win-x64.exe, 75,525,577 bytes.
- Executable SHA-256: ac1d198f580cb27622a4091e1ebe9801a4107a5d918021d4098968d5bf9d7f71.
- Installer-only ZIP artifact ID: 17390442762; outer ZIP SHA-256: 034b1ca56dc987ea34e90964424669fb8ae07cfc20d6ee55b4a4b9f40a315382.
- Combined Agent Service/Tray/installer artifact ID: 17390951352; expires 2027-01-19.

## Deployment state and outstanding validation

- Code merged into the active working branch; not merged to default branch main.
- Admin APK menu remains unchanged.
- Live Termux DB migration 050/051: NOT_APPLIED / UNKNOWN live state.
- Agent Desktop 0.3.14 installation on customer PC: NOT_DEPLOYED.
- Runtime powercfg output and the actual power_guard value from the phone: NOT_OBSERVED.
- Physical idle Sleep → Wake → Hibernate test: PENDING.
- AC and DC test, power requests blocker review, and confirmation that a clean Coin logout releases the guard: PENDING.
- User-uploaded StarDesk 1.6.0 EXE and 1.6.1 APK were listed in the Project file surface but their raw uploaded backing files were unavailable for materialization in this run. No claim is made that those exact binary uploads were inspected.

## Rollback

- Keep the pre-existing Agent 0.3.13 candidate artifact as the immediate source rollback reference.
- Preserve the installed Agent 0.3.6 baseline and all ProgramData/DPAPI pairing identity.
- The DB updater makes a restorable custom-format backup before applying migrations. Do not roll back by deleting or editing rental/Coin data.
- If physical test fails, stop rollout and return to the last accepted Agent installer without resetting pairing. Do not weaken power_guard to force sleep.

## Next actions

1. Run the Termux updater in --audit mode and review the DB056/057 marker, active Coin/Remote Play rows, service state and RPC wiring.
2. If audit and backup prerequisites are correct, perform the explicit DB050 → DB051 apply with the typed confirmation; then verify health and Agent heartbeat.
3. Install 0.3.14 on a dedicated idle test PC, not on a machine currently rented.
4. Set Sleep/Hibernate in Admin, read the ACK, and confirm RELEASED versus ACTIVE/UNKNOWN.
5. Run physical Sleep → Wake → Hibernate testing and capture powercfg /requests before declaring LIVE_VERIFIED.
