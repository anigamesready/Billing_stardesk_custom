# StarDesk Session STOP Repair — Index 063

Date: 2026-12-16
Working branch: `fix/agent-stop-foreground-063-20261216`
Agent base: **0.3.6**, sourced from `feature/agent-session-minimize-058-20261216`.
Production DB baseline observed from user-provided read-only audit:
`androiddb_v0_048_agent_pulse_request_batch` / `WOL_MULTI_PC_056`.

## Scope and protection rules

- Keep Agent 0.3.6 as the base; do not downgrade to 0.3.5 or silently adopt 0.3.7/0.3.8.
- Preserve Agent pairing identity, login, Coin wallets/lots, relay pairing, PC pairing, and existing session history.
- Do not change legacy port 8788, API port 8789, PostgreSQL service, or restart production services.
- Never clear or repurpose pending STOP commands.
- Do not mark STOP confirmed until the Agent has positive evidence that the StarDesk remote session is disconnected.
- Keep the Coin meter server-authoritative; UIA/OCR is only host-state evidence, not a billing source.
- Disconnect selection remains restricted to one exact row-level Disconnect control; never invoke Disconnect All.

## Findings from the 2026-12-16 user audit

- API and database health: online.
- Session Guard: user reports successful rejection of connections without a valid session on Agent 0.3.6.
- DB054 authorization-revocation helper/triggers: not installed at audit time.
- DB055 canonical trigger: not installed at audit time; the compatibility trigger `trg_coin_session_stop_after_end` was installed manually and verified.
- Connected sessions: 2.
- Pending STOP rows: 2; duplicate pending STOP agents: 0.
- Preserve both existing pending rows:
  - `8e683a40-6081-4163-b763-914be2d1d2ac`: sessionless `unreserved_connection`.
  - `063f7657-cfc2-42a6-8ac3-96c645bc3d41`: `db_unconfirmed`, session `8fac7530-30ee-447e-a1ab-226029ef2355`.
- No production DB migration was executed by this source-repair task.

## Root cause addressed in Agent 0.3.6

In `StarDeskUiCapture.TryDisconnectRemoteSession`, the old code restored StarDesk only when the window was minimized or hidden. A visible window behind another application could therefore remain in the background while the Agent enumerated UI Automation controls. The STOP path could fail to find/invoke the Disconnect button even though the StarDesk window existed.

## Changes in this branch

1. `win-agent/Agent.Tray/StarDeskUiCapture.cs`
   - On a durable DB-authorized STOP, select the main StarDesk window (fallback: largest StarDesk window).
   - Always call `RestoreWindowForSessionEnd` before enumerating controls, regardless of whether the window was minimized.
   - Re-enumerate StarDesk windows after restore to avoid stale HWND/UIA state.
   - Fail closed if the window cannot be restored or disappears.
   - Retain exact row-level Disconnect labels and ambiguity rejection.

2. `backend/android-db/migrations/055_session_safety_restore.sql`
   - Drop the previously installed compatibility trigger `trg_coin_session_stop_after_end` before installing the canonical DB055 trigger, preventing duplicate trigger execution during migration.

3. `tests/session-safety-agent-current-contract.test.mjs`
   - Add regression assertions that STOP restores the target window before UIA control enumeration.
   - Add assertion that DB055 replaces the manually installed compatibility trigger.

## Validation still required

- First CI attempt: the new regression test failed because its test file did not define the shared `body()` helper; the Agent code tests otherwise passed. Added the helper in commit `90e986a`. Both workflows should be rerun on that commit before accepting the build.
- Verify installer and published artifact identify as Agent 0.3.6.
- On the live DB, complete DB055 preflight and DB054 preflight separately before applying either migration.
- Confirm the STOP rows are returned to the correct Agent, StarDesk is brought forward, the exact Disconnect button is invoked, two positive UIA IDLE samples are observed, and only then does DB confirmation settle the session.
- Test a Coin-exhaustion scenario only with a controlled test rental; do not terminate an unrelated live rental.
- Confirm valid authorized sessions still work and no-session attempts remain rejected.

## Current status

Source changes are committed on this repair branch. This is **not yet a production-complete fix** until CI/build passes, the resulting Agent package is checked, DB054/DB055 are safely migrated, and a real controlled STOP test confirms the full end-to-end path.


## Build verification update

- Windows x64 Agent build run: `49848672781` — **success**.
- Agent source contracts: success.
- Service publish: success.
- Tray publish: success.
- Installer compilation/package verification: success.
- Artifact upload: success.
- Installer artifact: `Ani-Games-Ready-StarDesk-Agent-Installer-0.3.6-win-x64`, artifact ID `17023414569`.
- Artifact ZIP SHA-256: `36c0d84943c6bca4ed22ef7980b9e1733486d5bd8cedcb23b39252d2824225fa`.
- Extracted setup EXE SHA-256: `4f8580fd48988d6bc18525cbc0b4b10acc82ab7ec5072c5d2ddc851d286aedfb`.
- Session safety contract + PostgreSQL smoke test workflow run: `49848673022` — **both jobs success**.
- The PR remains a draft proposal based on Agent 0.3.6; it has not been merged into the base branch.

## Production rollout remains pending

The 0.3.6 installer is built and ready for controlled installation. Production DB054 and DB055 have **not** been applied by this source task. Based on the user-provided live audit, DB054 authorization-revocation helper/triggers are absent, while the temporary compatibility STOP trigger exists and must be replaced by the DB055 canonical trigger. Apply only after a fresh verified backup, version/role/object preflight, pending STOP row review and controlled rollout planning. Preserve both pending STOP records. The two currently connected sessions observed in the audit must not be interrupted as a test.

Do not declare production STOP fixed until the upgraded Agent on the target PC receives the correct durable STOP, restores StarDesk to the foreground, invokes the exact row Disconnect control, obtains two positive UIA IDLE samples (or positive process-exit evidence), and then receives DB `confirmed=true`. A separate controlled Coin-exhaustion test must verify the entire chain.


## Installer metadata correction

After reviewing the installer scripts, found stale display text `0.2.13` in the post-install shortcut description and completion message. Updated both to `0.3.6` and extended the Agent contract test to prevent the stale label returning. The previous installer artifact was not delivered as final; a fresh 0.3.6 build is required and will supersede it.


## Termux database updater compatibility

- Both DB054 and DB055 Termux updaters now connect to PostgreSQL through `127.0.0.1:5432`, matching the live Termux environment observed in the user's earlier checks.
- Both updaters now try the local Termux user, then the known PostgreSQL superuser `u0_a149`, then `postgres`.
- DB055 updater is pinned to migration commit `2732369230938b27824756c50181fb21fa8c0081` and its exact Git blob `c008504e7e28113d0da288da68b0e91692afca31`, which contains the compatibility-trigger replacement.
- DB054 updater still uses its immutable migration/source checksum; only the PostgreSQL connection host and superuser discovery were adapted.
- No live DB migration was executed. Keep the audit-first, backup-verified, interactive APPLY safeguards. DB055 should be audited/applied before DB054 so the canonical one-pending-STOP index and STOP trigger are present for the authorization-revocation helper.
- Added static contract coverage for both updater host/user settings and the DB054 revocation triggers; added shell syntax checks for both scripts to the CI workflow.


## Final CI and installer handoff — 2026-12-17

- Final PR head checked: `cca490d1f1a58635f92a56ac6882bdfd2a5e50ef`.
- DB session-safety workflow run `49864721178`: both the source contract/shell syntax job and PostgreSQL DB040/042/048/055 smoke job completed successfully.
- Agent 0.3.6 Windows x64 workflow run `49864735611`: source contracts, Service publish, Tray publish, Inno Setup compile/package verification, and artifact uploads all completed successfully.
- Installer artifact ID: `17032770329`; artifact ZIP SHA-256: `82aa5375f6bf89e95be11d9ed07a403e601fae41842c7b7976b06ccb12a543e6`.
- Verified ZIP contents: one setup executable, `Ani-Games-Ready-StarDesk-Agent-Setup-0.3.6-win-x64.exe`.
- Extracted installer executable SHA-256: `c5eb76f4128582f32b7bbef0598938fbf81ca76ec299925e734ac62303218400`.
- DB055 now includes a preflight conflict guard: it aborts if any pending STOP on an Agent is bound to a different or null session while that Agent has another connected rental. DB054 helper likewise refuses a pending STOP/session conflict.
- Both database updaters use TCP host `127.0.0.1:5432`, try `u0_a149`, use verified immutable migration checksums, and default to audit. No production DB mutation has been made by this repair branch.
- The source PR remains open/draft and is based on Agent 0.3.6. The installer is ready for controlled test installation; production rollout and live Coin-exhaustion/STOP confirmation remain pending.
